//! Handing the picture over from one mpv core to another, with no stop.
//!
//! For one of Auto's moves the new stream is opened in a second core (the
//! *standby*), paused and muted behind the picture, a little ahead of it. When
//! the picture gets there the standby is let go, the video backend draws it
//! from the next frame on, and the old core is wound down. A port of the Apple
//! app's `MPVEngine.handOver` / `change` / `adopt` and `MPVStandby`; what
//! differs here, and why, is in AUTO-HANDOVER-PLAN.md.
//!
//! A step down whose old stream runs out first has the picture held on its last
//! frame until the standby can play ([`DRY_LIMIT`]); one whose place is missed
//! is sent on to a later one. Whatever is not made is answered with why, and the
//! page then reloads its one player onto the same stream (`loadReadied`).
//!
//! The decisions are pure functions at the top, tested without mpv.

use super::{
    add_subtitles, emit_status, http_auth_header, observe_all, sync_idle_soon, PlayRequest, Player,
    SessionHandle, SupervisorParts,
};
use crate::mpv;
use crate::surface::{Surface, SurfaceShared};
use libmpv2::Mpv;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager, Runtime};
use tokio::sync::{mpsc, oneshot};

// ------------------------------------------------------------- the decisions

/// How long before the place the standby is told to play, to begin with; each
/// swap then corrects it by how far apart the two were found. Less than
/// nothing: a paused core shows its next frame 1–2 ms after it is let go, so
/// it is let go just after the picture has reached the place.
pub(super) const START_LEAD: f64 = -0.03;

/// Seconds a stream must hold past the place to be started there. A step down
/// is leaving a stream the line doesn't carry, so a few; a climb is not made
/// unless it can be seen to keep up.
const EAGER_AHEAD: f64 = 3.0;
const CLIMB_AHEAD: f64 = 8.0;
/// And for a step down whose place has been missed, or whose picture stands
/// still: every second waited then is a second seen.
const LATE_AHEAD: f64 = 1.5;
/// A step down's old stream with less than this left is stopped where it is.
const HOLD_AT: f64 = 0.4;
/// How long the picture may stand still before the move is given up.
const DRY_LIMIT: Duration = Duration::from_secs(8);
/// A backstop: the page's own limits are shorter, and it cancels.
const LIMIT: Duration = Duration::from_secs(45);
/// Position running this far ahead of the clock is a jump, as is going this
/// far back (`SEEK_JUMP` in handover.ts).
const JUMP_AHEAD: f64 = 5.0;
const JUMP_BACK: f64 = 1.0;
/// What the old core may still read once the line is wanted for the new one.
/// It keeps what it already holds.
const STARVED: &str = "64KiB";

fn margin(eager: bool, late: bool) -> f64 {
    match (eager, late) {
        (false, _) => CLIMB_AHEAD,
        (true, false) => EAGER_AHEAD,
        (true, true) => LATE_AHEAD,
    }
}

/// What the standby has, at one look.
#[derive(Clone, Copy, Debug)]
struct Reach {
    /// It has a frame up at `parked_at`.
    settled: bool,
    /// How far its cache goes.
    reaches: f64,
    /// It has read all it is going to for now.
    all: bool,
    /// How far it can be sent without going back to the network.
    seek_end: f64,
    parked_at: f64,
    floor: f64,
    margin: f64,
}

impl Reach {
    /// Whether the swap could be made at `place`, from what it holds.
    fn holds(&self, place: f64) -> bool {
        self.settled
            && place >= self.floor
            && (self.reaches >= place + self.margin || (self.all && self.reaches > place + 0.5))
            // A seek past the last keyframe read fetches segments again.
            && ((place - self.parked_at).abs() < 0.25 || place <= self.seek_end)
    }
}

/// Where the swap would be made now: where the picture stands, if it has been
/// stopped; a little ahead of it, if it has passed the place; else the place.
/// Never before `floor`, where the server's encode begins.
fn place(now: f64, parked_at: f64, floor: f64, catch_up: f64, held: bool) -> f64 {
    if held {
        now.max(floor)
    } else if now > parked_at + 0.25 {
        (now + catch_up).max(floor)
    } else {
        parked_at
    }
}

/// Where the standby is, if that is past the place it was sent to. An HLS
/// stream is opened at the first keyframe *after* the place (seen 2026-12-24:
/// 2 to 7 s on, on every one of Jellyfin's), and swapped to as the picture
/// reached the place it skipped that much of the film. A reach back has it
/// opened on the place; this is for when there was no keyframe to be had
/// between the start of the encode and there.
fn landed_past(parked_at: f64, at: f64) -> Option<f64> {
    (at > parked_at + 0.25).then_some(at)
}

fn next_catch_up(catch_up: f64) -> f64 {
    (catch_up * 1.5).min(4.0)
}

/// How long to sleep with `left` seconds to go: fine steps only at the end.
fn nap(left: f64, start_lead: f64) -> Duration {
    let to_go = left - start_lead;
    if to_go > 0.3 {
        Duration::from_millis(50)
    } else {
        Duration::from_secs_f64((to_go * 0.6).clamp(0.001, 0.020))
    }
}

/// `apart` is old less new at the swap: behind the old picture, the standby
/// should have been let go sooner.
fn learn_start_lead(start_lead: f64, apart: f64) -> f64 {
    (start_lead + apart * 0.7).clamp(-0.15, 0.5)
}

/// The end of the stretch of cache `pos` is in, from `demuxer-cache-state`.
/// Each stretch ends at the last keyframe read, short of the last packet.
fn seekable_end(cache_state: &Value, pos: f64) -> Option<f64> {
    cache_state["seekable-ranges"].as_array()?.iter().find_map(|r| {
        let (start, end) = (r["start"].as_f64()?, r["end"].as_f64()?);
        (end >= start && start - 0.5 <= pos && pos <= end + 0.5).then_some(end)
    })
}

/// Whether the picture jumped between two looks `elapsed` seconds apart.
fn jumped(last: f64, now: f64, elapsed: f64, speed: f64) -> bool {
    now > last + elapsed * speed + JUMP_AHEAD || now < last - JUMP_BACK
}

/// A subtitle track, as far as two streams of one film can be compared.
#[derive(Clone, Debug, PartialEq)]
struct Sub {
    external: Option<String>,
    lang: String,
    title: String,
}

impl Sub {
    fn of(track: &Value) -> Sub {
        let text = |k: &str| track[k].as_str().unwrap_or("").to_string();
        Sub {
            external: track["external-filename"].as_str().map(str::to_string),
            lang: text("lang"),
            title: text("title"),
        }
    }
    fn named_like(&self, lang: &str, title: &str) -> bool {
        !(self.lang.is_empty() && self.title.is_empty()) && self.lang == lang && self.title == title
    }
}

fn subs_in(track_list: &Value) -> impl Iterator<Item = &Value> {
    track_list.as_array().into_iter().flatten().filter(|t| t["type"] == "sub")
}

/// The subtitle shown, from mpv's `track-list` (not a secondary one).
fn selected_sub(track_list: &Value) -> Option<Sub> {
    subs_in(track_list)
        .find(|t| t["selected"] == true && t["main-selection"].as_i64().unwrap_or(0) == 0)
        .map(Sub::of)
}

/// The id of the track that is `want` in another stream: the same file, else
/// the same language and title.
fn matching_sub(track_list: &Value, want: &Sub) -> Option<i64> {
    let same_file = |t: &&Value| want.external.is_some() && Sub::of(t).external == want.external;
    let same_name = |t: &&Value| {
        let t = Sub::of(t);
        want.named_like(&t.lang, &t.title)
    };
    subs_in(track_list)
        .find(same_file)
        .or_else(|| subs_in(track_list).find(same_name))
        .and_then(|t| t["id"].as_i64())
}

/// What to show in the new stream, given what the old one shows: the `sid` to
/// set, if any, and the `sub-add` commands with the one to select marked.
/// Without a match mpv's (or the settings') own choice stands.
fn choose_subs(want: Option<&Sub>, track_list: &Value, mut adds: Vec<Value>) -> (Option<Value>, Vec<Value>) {
    let mark = |adds: &mut Vec<Value>, pick: Option<usize>| {
        for (i, cmd) in adds.iter_mut().enumerate() {
            cmd[2] = json!(if Some(i) == pick { "select" } else { "auto" });
        }
    };
    let Some(want) = want else {
        mark(&mut adds, None);
        return (Some(json!("no")), adds);
    };
    if let Some(id) = matching_sub(track_list, want) {
        mark(&mut adds, None);
        return (Some(json!(id)), adds);
    }
    let text = |cmd: &Value, i: usize| cmd[i].as_str().unwrap_or("").to_string();
    let pick = adds
        .iter()
        .position(|c| want.external.as_deref().is_some_and(|f| c[1] == f))
        .or_else(|| adds.iter().position(|c| want.named_like(&text(c, 4), &text(c, 3))));
    if pick.is_some() {
        mark(&mut adds, pick);
    }
    (None, adds)
}

// ---------------------------------------------------------- what is asked for

#[derive(Deserialize)]
pub struct HandOverRequest {
    /// The new stream, as `player_play` takes it. `start_seconds` and `volume`
    /// are not read: `target` and the core playing say those.
    pub play: PlayRequest,
    /// Seconds: where the standby is opened.
    pub target: f64,
    /// Where the server's encode runs from: the standby is never sent to
    /// before it, which would start the encode over.
    #[serde(default)]
    pub floor: f64,
    /// A step down, which can't wait; a climb can, and may not be made.
    #[serde(default)]
    pub eager: bool,
}

/// What came of it. `made`: the new stream is playing. `failed`: it was tried,
/// and the old stream plays on. `unavailable`: it was not tried.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct HandOver {
    pub outcome: &'static str,
    /// Where the swap was made, in seconds.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub at: Option<f64>,
    /// How long the standby took to be ready.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub lined_up_ms: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub why: Option<&'static str>,
}

impl HandOver {
    fn not(outcome: &'static str, why: &'static str) -> Self {
        crate::debug_log_line(&format!("hand-over: {outcome} ({why})"));
        HandOver { outcome, at: None, lined_up_ms: None, why: Some(why) }
    }
}

/// The part of [`Surface`] a hand-over uses, so that the rest of it can be run
/// against real cores in a test with no window.
pub(super) trait Stage: Send + Sync {
    /// Why no second core can be taken now, if it can't.
    fn refuses(&self) -> Option<&'static str>;
    fn attach(&self, mpv: Arc<Mpv>) -> Result<(), String>;
    fn attach_standby(&self, mpv: Arc<Mpv>) -> Result<(), String>;
    fn promote_standby(&self, mpv: Arc<Mpv>) -> bool;
    fn retire_old(&self);
    fn drop_standby(&self);
    fn adopt_session(&self) -> u64;
    fn hide_if(&self, id: u64);
}

impl Stage for Surface {
    fn refuses(&self) -> Option<&'static str> {
        self.is_pip().then_some("pip")
    }
    // Each of these is the inherent method of the same name.
    fn attach(&self, mpv: Arc<Mpv>) -> Result<(), String> {
        Surface::attach(self, mpv)
    }
    fn attach_standby(&self, mpv: Arc<Mpv>) -> Result<(), String> {
        Surface::attach_standby(self, mpv)
    }
    fn promote_standby(&self, mpv: Arc<Mpv>) -> bool {
        Surface::promote_standby(self, mpv)
    }
    fn retire_old(&self) {
        Surface::retire_old(self)
    }
    fn drop_standby(&self) {
        Surface::drop_standby(self)
    }
    fn adopt_session(&self) -> u64 {
        Surface::adopt_session(self)
    }
    fn hide_if(&self, id: u64) {
        Surface::hide_if(self, id)
    }
}

// --------------------------------------------------------------- the standby

/// What the viewer has set on the core playing, which one taking over from it
/// has to have too. Mute is not here: the standby is silent until the swap.
const CARRIED_OVER: [&str; 14] = [
    "speed",
    "volume",
    "audio-delay",
    "sub-delay",
    "sub-visibility",
    "sub-scale",
    "sub-pos",
    "panscan",
    "video-zoom",
    "video-aspect-override",
    "brightness",
    "contrast",
    "saturation",
    "gamma",
];

fn carry_over(from: &mpv::Session, to: &mpv::Session) {
    for name in CARRIED_OVER {
        let Some(want) = from.get_string(name) else { continue };
        if to.get_string(name).as_deref() == Some(want.as_str()) {
            continue;
        }
        if let Err(e) = to.command(json!(["set_property", name, want])) {
            crate::debug_log_line(&format!("hand-over: {name} not carried over: {e}"));
        }
    }
}

/// Properties whose first values the standby reports are about its being
/// paused, muted and out of sight, or copies of what the status already has.
fn kept_from_backlog(msg: &Value) -> bool {
    match msg["event"].as_str() {
        Some("end-file") => true,
        Some("property-change") => !matches!(
            msg["name"].as_str(),
            Some("pause" | "mute" | "volume" | "speed" | "sub-delay" | "audio-delay" | "mouse-pos") | None
        ),
        _ => false,
    }
}

/// Keep `msg` for the supervisor, in place of an earlier value of the same
/// property: only the last one is true any more.
fn keep(backlog: &mut Vec<Value>, msg: Value) {
    if !kept_from_backlog(&msg) {
        return;
    }
    backlog.retain(|m| m["event"] != msg["event"] || m["name"] != msg["name"]);
    backlog.push(msg);
}

type Events = mpsc::UnboundedReceiver<Value>;

/// The second core, and the task that reads its events until it takes over.
struct Standby {
    session: Arc<mpv::Session>,
    /// How many times it has put a frame up, after opening or a seek.
    restarts: Arc<AtomicU64>,
    /// Its stream failed or ended.
    failed: Arc<AtomicBool>,
    /// The subtitle the old stream was showing when this one was matched.
    showing: Arc<StdMutex<Option<Sub>>>,
    subs_cancelled: Arc<AtomicBool>,
    /// Sent to have the watcher give the events back.
    finish: oneshot::Sender<()>,
    watcher: tokio::task::JoinHandle<(Events, Vec<Value>)>,
}

impl Standby {
    fn watch(session: Arc<mpv::Session>, mut rx: Events, old: Arc<mpv::Session>, subtitles: Vec<Value>) -> Self {
        let restarts = Arc::new(AtomicU64::new(0));
        let failed = Arc::new(AtomicBool::new(false));
        let showing = Arc::new(StdMutex::new(None));
        let subs_cancelled = Arc::new(AtomicBool::new(false));
        let (finish, mut finished) = oneshot::channel();
        let watcher = {
            let (session, restarts, failed) = (session.clone(), restarts.clone(), failed.clone());
            let (showing, subs_cancelled) = (showing.clone(), subs_cancelled.clone());
            tokio::spawn(async move {
                let mut backlog = Vec::new();
                loop {
                    let msg = tokio::select! {
                        // Given back, or the hand-over has been given up.
                        _ = &mut finished => break,
                        msg = rx.recv() => msg,
                    };
                    let Some(msg) = msg else {
                        failed.store(true, Ordering::SeqCst);
                        break;
                    };
                    match msg["event"].as_str() {
                        Some("playback-restart") => {
                            restarts.fetch_add(1, Ordering::SeqCst);
                        }
                        Some("file-loaded") => {
                            let want = selected_sub(&old.get_node("track-list"));
                            match_subs(&session, want.as_ref(), &subtitles, &subs_cancelled);
                            *showing.lock().unwrap() = want;
                        }
                        Some("end-file") => {
                            subs_cancelled.store(true, Ordering::SeqCst);
                            crate::debug_log_line(&format!(
                                "hand-over: the new stream ended while lining up reason={:?} error={:?}",
                                msg["reason"].as_str(),
                                msg["file_error"].as_str(),
                            ));
                            failed.store(true, Ordering::SeqCst);
                        }
                        _ => {}
                    }
                    keep(&mut backlog, msg);
                }
                (rx, backlog)
            })
        };
        Standby { session, restarts, failed, showing, subs_cancelled, finish, watcher }
    }

    fn failed(&self) -> bool {
        self.failed.load(Ordering::SeqCst)
    }

    /// The subtitle was changed while this one lined up: change it here too.
    fn follow_subs(&self, old: &mpv::Session) {
        let want = selected_sub(&old.get_node("track-list"));
        let mut showing = self.showing.lock().unwrap();
        if *showing == want {
            return;
        }
        if let (Some(sid), _) = choose_subs(want.as_ref(), &self.session.get_node("track-list"), Vec::new()) {
            let _ = self.session.command(json!(["set_property", "sid", sid]));
        }
        *showing = want;
    }
}

/// Show in `session`, whose file has just loaded, what the old stream shows,
/// and add the subtitle files the server has beside the stream.
fn match_subs(session: &Arc<mpv::Session>, want: Option<&Sub>, subtitles: &[Value], cancelled: &Arc<AtomicBool>) {
    let tracks = session.get_node("track-list");
    let slang = crate::config::load()["sub_lang"].as_str().unwrap_or("").to_string();
    let adds = crate::download_extras::sub_add_commands(subtitles, &slang, selected_sub(&tracks).is_some());
    let (sid, adds) = choose_subs(want, &tracks, adds);
    if let Some(sid) = sid {
        let _ = session.command(json!(["set_property", "sid", sid]));
    }
    add_subtitles(session.clone(), adds, cancelled.clone());
}

/// Stop a core's file and, once its video output has closed, have its render
/// context freed (`free`). In this order: freeing the context of a core that
/// still plays holds the drawing thread up for a quarter of a second. Then the
/// core itself is asked to go.
async fn wind_down(session: &mpv::Session, free: impl FnOnce()) {
    let _ = session.command(json!(["stop"]));
    let began = Instant::now();
    // Not `idle-active`, which mpv answers as soon as it has been told to stop.
    while (session.get_flag("vo-configured") || session.get_string("path").is_some())
        && began.elapsed() < Duration::from_secs(1)
    {
        tokio::time::sleep(Duration::from_millis(5)).await;
    }
    free();
    let _ = session.command(json!(["quit"]));
}

// -------------------------------------------------------------- the hand-over

/// Says a hand-over is running, for as long as it is kept.
struct Running<'a> {
    slot: &'a StdMutex<Option<Arc<AtomicBool>>>,
    cancel: Arc<AtomicBool>,
}

impl<'a> Running<'a> {
    fn claim(slot: &'a StdMutex<Option<Arc<AtomicBool>>>) -> Option<Self> {
        let mut now = slot.lock().unwrap();
        if now.is_some() {
            return None;
        }
        let cancel = Arc::new(AtomicBool::new(false));
        *now = Some(cancel.clone());
        Some(Running { slot, cancel })
    }
}

impl Drop for Running<'_> {
    fn drop(&mut self) {
        *self.slot.lock().unwrap() = None;
    }
}

/// One hand-over under way.
struct Move<'a, R: Runtime> {
    player: &'a Player,
    app: &'a AppHandle<R>,
    stage: &'a Arc<dyn Stage>,
    req: &'a HandOverRequest,
    cancel: Arc<AtomicBool>,
    old: SessionHandle,
    standby: Standby,
    began: Instant,
    lined_up_ms: Option<u64>,
    /// `Hold`: the old core has been paused by this move.
    held: bool,
    /// The viewer pressed Pause while it was held.
    viewer_paused: bool,
    /// The video backend didn't answer the swap: it may or may not have made it.
    unsure: bool,
}

/// What the swap leaves to be done.
struct Swapped {
    at: f64,
    surface_session: u64,
    epoch: u64,
    new: SessionHandle,
    stopped: super::Status,
}

impl<R: Runtime> Move<'_, R> {
    fn cancelled(&self) -> bool {
        self.cancel.load(Ordering::SeqCst) || self.player.waiting.load(Ordering::SeqCst) > 0
    }

    /// Why the move can't go on, if it can't.
    fn stopped(&self) -> Option<&'static str> {
        if self.cancelled() {
            Some("cancelled")
        } else if self.old.exited_flag.load(Ordering::SeqCst) {
            Some("gone")
        } else if self.standby.failed() {
            Some("stream")
        } else {
            None
        }
    }

    /// Whether the viewer has paused: by the core's own word, except that one
    /// held by this move is paused already, and a press of Pause lets it go.
    fn paused_by_viewer(&mut self) -> bool {
        let paused = self.old.session.get_flag("pause");
        self.viewer_paused = paused != self.held;
        self.viewer_paused
    }

    /// Line the standby up and swap to it. An error says why it wasn't made.
    async fn run(&mut self) -> Result<Swapped, &'static str> {
        let eager = self.req.eager;
        let floor = self.req.floor.max(0.0);
        let mut parked_at = self.req.target.max(floor);
        let mut settled_after = 1;
        // The last of those whose landing has been looked at, and whether it
        // was past the place asked for.
        let mut looked_at = 0;
        let mut past = false;
        let mut missed = false;
        let mut catch_up = 1.0;
        let mut held_at: Option<Instant> = None;
        let mut last: Option<(f64, Instant)> = None;

        loop {
            if let Some(why) = self.stopped() {
                return Err(why);
            }
            if self.began.elapsed() > LIMIT {
                return Err("timeout");
            }
            if self.paused_by_viewer() {
                return Err("paused");
            }
            let old = &self.old.session;
            // Between files or shutting down; either is known in a moment.
            let Some(now) = old.get_f64("time-pos") else {
                tokio::time::sleep(Duration::from_millis(50)).await;
                continue;
            };
            let speed = old.get_f64("speed").unwrap_or(1.0).max(0.1);
            let looked = Instant::now();
            if last.is_some_and(|(pos, at)| jumped(pos, now, (looked - at).as_secs_f64(), speed)) {
                return Err("jumped");
            }
            last = Some((now, looked));

            if eager
                && !self.held
                && (old.get_flag("paused-for-cache")
                    || old.get_f64("demuxer-cache-duration").is_some_and(|s| s < HOLD_AT))
            {
                // Left to run dry, it would start again on every few frames
                // that trickle in, on a line the new stream is waiting for.
                self.old.hold.begin();
                let _ = old.command(json!(["set_property", "pause", true]));
                self.held = true;
                held_at = Some(looked);
                crate::debug_log_line(&format!("hand-over: the old stream has run out at {now:.2}; held there"));
            }

            let new = &self.standby.session;
            let settled = self.standby.restarts.load(Ordering::SeqCst) >= settled_after && !new.get_flag("seeking");
            if settled && looked_at < settled_after {
                if let Some(at) = new.get_f64("time-pos") {
                    looked_at = settled_after;
                    if let Some(at) = landed_past(parked_at, at) {
                        crate::debug_log_line(&format!(
                            "hand-over: the new stream opened at {at:.2}, not {parked_at:.2}; the swap waits for the picture there"
                        ));
                        parked_at = at;
                        past = true;
                    }
                }
            }
            let reach = Reach {
                settled: settled && looked_at == settled_after,
                reaches: new.get_f64("demuxer-cache-time").unwrap_or(0.0),
                all: new.get_flag("demuxer-cache-idle"),
                seek_end: new
                    .get_f64("time-pos")
                    .and_then(|at| seekable_end(&new.get_node("demuxer-cache-state"), at))
                    .unwrap_or(parked_at),
                parked_at,
                floor,
                margin: margin(eager, missed || self.held),
            };
            // A standing picture is swapped where it stands, unless the new
            // stream has shown it can't be had there.
            let place = if self.held && past && parked_at > now {
                parked_at
            } else {
                place(now, parked_at, floor, catch_up, self.held)
            };
            if !reach.holds(place) {
                if held_at.is_some_and(|at| at.elapsed() > DRY_LIMIT) {
                    return Err("dry");
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
                continue;
            }
            if self.lined_up_ms.is_none() {
                let ms = self.began.elapsed().as_millis() as u64;
                self.lined_up_ms = Some(ms);
                crate::debug_log_line(&format!(
                    "hand-over: lined up at {place:.2} in {ms} ms, holding to {:.1}, the picture at {now:.2}",
                    reach.reaches
                ));
                let _ = self.app.emit("player-handover", json!({ "phase": "lined-up", "at": place }));
            }
            if (place - parked_at).abs() > if self.held { 0.25 } else { 0.001 } {
                if !self.held {
                    missed = true;
                    catch_up = next_catch_up(catch_up);
                }
                crate::debug_log_line(&format!(
                    "hand-over: the picture is at {now:.2}, {}; moving the new stream to {place:.2} of the {:.1} it has",
                    if self.held { "standing" } else { "past the place" },
                    reach.reaches
                ));
                parked_at = place;
                past = false;
                settled_after = self.standby.restarts.load(Ordering::SeqCst) + 1;
                // From what it holds: sent back past the start of that, it
                // would fetch it all again.
                let _ = new.command(json!(["set_property", "hr-seek-demuxer-offset", 0]));
                let _ = new.command(json!(["seek", place, "absolute+exact"]));
                continue;
            }
            if self.held {
                return self.change().await;
            }
            let left = (parked_at - now) / speed;
            let lead = *self.player.start_lead.lock().unwrap();
            if left <= lead {
                return self.change().await;
            }
            tokio::time::sleep(nap(left, lead)).await;
        }
    }

    /// Let the standby go and, once it is moving, give it the picture, the
    /// sound and the session.
    async fn change(&mut self) -> Result<Swapped, &'static str> {
        let player = self.player;
        let new = self.standby.session.clone();
        let old = self.old.session.clone();
        let _ = new.command(json!(["set_property", "hr-seek-demuxer-offset", 0]));
        // Again: it may have been a while since the standby was opened.
        carry_over(&old, &new);
        self.standby.follow_subs(&old);

        let began = Instant::now();
        let from = new.get_f64("time-pos").unwrap_or(0.0);
        let _ = new.command(json!(["set_property", "pause", false]));
        // Shown once it is moving, so the picture never stands on a frame.
        while began.elapsed() < Duration::from_millis(600)
            && !new.get_f64("time-pos").is_some_and(|t| t > from + 0.001)
        {
            tokio::time::sleep(Duration::from_millis(1)).await;
        }
        let took = began.elapsed().as_millis();

        // Held to the end of the swap: a command sent meanwhile goes to the
        // core that has the picture by then.
        let mut slot = player.session.lock().await;
        if let Some(why) = self.stopped() {
            return Err(why);
        }
        if self.paused_by_viewer() {
            return Err("paused");
        }
        let mute = old.get_flag("mute");
        let old_clock = old.get_f64("time-pos").unwrap_or(from);
        let new_clock = new.get_f64("time-pos").unwrap_or(from);

        // Nothing is awaited from here until the sound is the new one's.
        let asked = Instant::now();
        if !self.stage.promote_standby(new.handle()) {
            self.unsure = asked.elapsed() > Duration::from_millis(400);
            return Err("swap");
        }
        if !self.old.fate.hand_over() {
            // The film ended in the same moment, and has been reported so.
            return Err("gone");
        }
        // Before the mute, so that the old supervisor, which reports the mute
        // of a session it is following, no longer follows this one.
        let epoch = player.epoch.fetch_add(1, Ordering::SeqCst) + 1;
        let _ = old.command(json!(["set_property", "mute", true]));
        let _ = new.command(json!(["set_property", "mute", mute]));

        let apart = old_clock - new_clock;
        let apart_ms = (apart * 1000.0).round();
        let next = {
            let mut lead = player.start_lead.lock().unwrap();
            // A picture standing still has nothing to teach.
            if !self.held {
                *lead = learn_start_lead(*lead, apart);
            }
            *lead
        };
        crate::debug_log_line(&format!(
            "hand-over: changed with the old stream at {old_clock:.3} and the new at {new_clock:.3} \
             ({apart_ms:.0} ms apart){}, started in {took} ms; next lead {:.0} ms",
            if self.held { ", standing" } else { "" },
            next * 1000.0
        ));

        let stopped = {
            let mut st = player.status.lock().unwrap();
            let stopped = super::Status { position: old_clock, ..st.clone() };
            *st = after_swap(&st, new_clock, &self.req.play);
            stopped
        };
        let handle = SessionHandle {
            session: new,
            stop: Default::default(),
            exited: Default::default(),
            exited_flag: Default::default(),
            fate: Default::default(),
            hold: Default::default(),
            ctx: self.req.play.ctx.clone(),
            url: self.req.play.url.clone(),
        };
        *slot = Some(handle.clone());
        let surface_session = self.stage.adopt_session();
        Ok(Swapped { at: new_clock, surface_session, epoch, new: handle, stopped })
    }

    /// Put everything back as it was: the old stream plays on.
    async fn undo(self, starved: Option<String>) {
        let old = &self.old;
        if let Some(limit) = starved {
            let _ = old.session.command(json!(["set_property", "demuxer-max-bytes", limit]));
        }
        if self.held {
            if self.viewer_paused {
                // Their press let the held picture go; what they meant was a
                // pause, and this one is told.
                old.hold.end();
                let _ = old.session.command(json!(["set_property", "pause", true]));
                self.player.status.lock().unwrap().paused = true;
                sync_idle_soon(self.app, &self.player.status);
                emit_status(self.app, &self.player.status);
            } else {
                let _ = old.session.command(json!(["set_property", "pause", false]));
                old.hold.end();
            }
        }
        self.standby.subs_cancelled.store(true, Ordering::SeqCst);
        if !self.unsure {
            wind_down(&self.standby.session, || self.stage.drop_standby()).await;
            return;
        }
        // Whose picture is up isn't known. Attaching afresh clears every
        // render context, and takes the video track off the core that had one.
        crate::debug_log_line("hand-over: no answer to the swap; attaching the old stream afresh");
        wind_down(&self.standby.session, || ()).await;
        let vid = old.session.get_string("vid");
        let (stage, handle) = (self.stage.clone(), old.session.handle());
        match tokio::task::spawn_blocking(move || stage.attach(handle)).await {
            Ok(Ok(())) => {
                if let Some(vid) = vid {
                    let _ = old.session.command(json!(["set_property", "vid", vid]));
                }
            }
            e => crate::debug_log_line(&format!("hand-over: the old stream could not be attached again: {e:?}")),
        }
    }
}

/// The status as the new stream takes over: what belongs to the title and the
/// viewer stays, what the old stream reported about itself goes.
fn after_swap(st: &super::Status, position: f64, play: &PlayRequest) -> super::Status {
    super::Status {
        active: true,
        position,
        duration: play.known_duration_seconds.unwrap_or(st.duration),
        paused: false,
        title: play.title.clone().unwrap_or_else(|| st.title.clone()),
        item_id: st.item_id.clone(),
        embedded: true,
        volume: st.volume,
        mute: st.mute,
        speed: st.speed,
        sub_delay: st.sub_delay,
        audio_delay: st.audio_delay,
        ..Default::default()
    }
}

impl Player {
    /// Whether `"auto_two_players": false` is not written into config.json.
    fn two_players_allowed() -> bool {
        crate::config::load()["auto_two_players"] != false
    }

    /// Give up the hand-over that is running, if there is one. It ends within
    /// moments, with the old stream playing on.
    pub fn cancel_hand_over(&self) {
        if let Some(cancel) = self.handover_cancel.lock().unwrap().as_ref() {
            cancel.store(true, Ordering::SeqCst);
        }
    }

    /// Open `req.play` in a second core behind the picture and swap to it as
    /// the picture reaches `req.target`. Settles when that has been done, or
    /// has come to nothing. `any_stream` skips the refusal of a file, for the
    /// `handover` test step.
    pub async fn hand_over(&self, app: AppHandle, req: HandOverRequest, any_stream: bool) -> HandOver {
        let surface = app.try_state::<SurfaceShared>().and_then(|s| s.0.clone());
        let Some(surface) = surface else { return HandOver::not("unavailable", "backend") };
        self.hand_over_on(&app, surface, crate::prefs::Prefs::load().args(), req, any_stream).await
    }

    /// Why what is playing can't be handed over to `req`, if it can't.
    fn refuses(old: &SessionHandle, stage: &dyn Stage, req: &HandOverRequest, any_stream: bool) -> Option<&'static str> {
        if !Self::two_players_allowed() {
            return Some("off");
        }
        if let Some(why) = stage.refuses() {
            return Some(why);
        }
        if old.ctx.as_ref().is_some_and(|c| c.live) {
            return Some("live");
        }
        if !any_stream && (old.url.starts_with('/') || old.ctx.as_ref().is_some_and(|c| c.is_local)) {
            return Some("local");
        }
        let item = |c: &Option<super::PlayContext>| c.as_ref().map(|c| c.item_id.clone());
        (item(&old.ctx) != item(&req.play.ctx)).then_some("another-title")
    }

    async fn hand_over_on<R: Runtime>(
        &self,
        app: &AppHandle<R>,
        stage: Arc<dyn Stage>,
        prefs: Vec<String>,
        req: HandOverRequest,
        any_stream: bool,
    ) -> HandOver {
        // Registered before the lock is taken, and `waiting` looked at after:
        // a start or stop asked for at any point is seen by one or the other.
        let Some(running) = Running::claim(&self.handover_cancel) else {
            return HandOver::not("unavailable", "busy");
        };
        let Ok(_transition) = self.transition.try_lock() else {
            return HandOver::not("unavailable", "busy");
        };
        if self.waiting.load(Ordering::SeqCst) > 0 {
            return HandOver::not("unavailable", "busy");
        }
        let old = self.session.lock().await.clone();
        let Some(old) = old.filter(|o| !o.exited_flag.load(Ordering::SeqCst)) else {
            return HandOver::not("unavailable", "nothing-playing");
        };
        if let Some(why) = Self::refuses(&old, stage.as_ref(), &req, any_stream) {
            return HandOver::not("unavailable", why);
        }

        let began = Instant::now();
        let target = req.target.max(req.floor).max(0.0);
        crate::debug_log_line(&format!(
            "hand-over: lining a second player up at {target:.2} (encode from {:.2}) for a {}",
            req.floor,
            if req.eager { "step down" } else { "climb" }
        ));
        let opts = mpv::Options {
            title: req.play.title.clone().unwrap_or_else(|| self.status().title),
            volume: old.session.get_f64("volume").unwrap_or(100.0),
            start: Some(target),
            reach_back: req.play.reach_back(),
            auth_header: http_auth_header(&req.play),
            user_agent: req.play.user_agent.clone(),
            prefs,
            paused: true,
            muted: true,
        };
        let (session, rx) = match mpv::Session::start(opts) {
            Ok((s, rx)) => (Arc::new(s), rx),
            Err(e) => {
                crate::debug_log_line(&format!("hand-over: {e}"));
                return HandOver::not("unavailable", "core");
            }
        };
        let battery = self.battery_profile.load(Ordering::SeqCst);
        if battery {
            let _ = session.command(json!(["apply-profile", crate::prefs::BATTERY_PROFILE]));
        }
        carry_over(&old.session, &session);

        let (on, handle) = (stage.clone(), session.handle());
        let attached = tokio::task::spawn_blocking(move || on.attach_standby(handle)).await;
        if !matches!(attached, Ok(Ok(()))) {
            crate::debug_log_line(&format!("hand-over: {attached:?}"));
            let _ = session.command(json!(["quit"]));
            return HandOver::not("unavailable", "surface");
        }
        observe_all(&session);
        let subtitles = crate::download_extras::stream_subtitles(&req.play.subtitles, crate::server::is_session_origin);
        let standby = Standby::watch(session.clone(), rx, old.session.clone(), subtitles);
        // The line is the new stream's. Not for a climb, which is made on a
        // line with room for both, and may yet not be made at all.
        let mut starved = None;
        if req.eager {
            starved = old.session.get_string("demuxer-max-bytes");
            let _ = old.session.command(json!(["set_property", "demuxer-max-bytes", STARVED]));
        }
        let mut mv = Move {
            player: self,
            app,
            stage: &stage,
            req: &req,
            cancel: running.cancel.clone(),
            old,
            standby,
            began,
            lined_up_ms: None,
            held: false,
            viewer_paused: false,
            unsure: false,
        };
        let outcome = match session.command(json!(["loadfile", &req.play.url])) {
            Ok(()) => mv.run().await,
            Err(e) => {
                crate::debug_log_line(&format!("hand-over: could not load the new stream: {e}"));
                Err("stream")
            }
        };
        let lined_up_ms = mv.lined_up_ms;
        let swapped = match outcome {
            Ok(s) => s,
            Err(why) => {
                let out = HandOver { lined_up_ms, ..HandOver::not("failed", why) };
                mv.undo(starved).await;
                return out;
            }
        };

        let Move { old, standby, .. } = mv;
        let _ = standby.finish.send(());
        let (rx, backlog) = match standby.watcher.await {
            Ok(events) => events,
            // It panicked. The picture is up; with its events gone the
            // supervisor sees a closed channel and ends the session cleanly.
            Err(_) => (mpsc::unbounded_channel().1, Vec::new()),
        };
        let at = swapped.at;
        self.spawn_supervisor(
            app,
            SupervisorParts {
                session: session.clone(),
                rx,
                backlog,
                ctx: req.play.ctx.clone(),
                my_epoch: swapped.epoch,
                surface: stage.clone(),
                surface_session: swapped.surface_session,
                lock_duration: req.play.known_duration_seconds.is_some(),
                local_subs: Vec::new(),
                stop: swapped.new.stop,
                exited: swapped.new.exited,
                exited_flag: swapped.new.exited_flag,
                fate: swapped.new.fate,
                hold: swapped.new.hold,
                subs_cancelled: standby.subs_cancelled,
                reached_back: false,
                took_over: Some((old.ctx.clone(), swapped.stopped)),
            },
        );
        let _ = app.emit("player-handover", json!({ "phase": "made", "at": at }));
        emit_status(app, &self.status);
        // The power may have changed while it lined up.
        self.battery_profile.store(battery, Ordering::SeqCst);
        self.sync_battery_profile(&session);

        wind_down(&old.session, || stage.retire_old()).await;
        if !old.exited_flag.load(Ordering::SeqCst)
            && tokio::time::timeout(Duration::from_secs(3), old.exited.notified()).await.is_err()
        {
            crate::debug_log_line("hand-over: the old core did not confirm shutdown within 3s");
        }
        HandOver { outcome: "made", at: Some(at), lined_up_ms, why: None }
    }
}

#[cfg(test)]
mod tests;
