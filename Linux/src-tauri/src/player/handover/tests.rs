use super::*;
use crate::player::{Fate, Hold, PlayContext, Status};
use crate::test_support::{capture_events, debug_log, sandbox, sign_in, wait_until, Body, FakeServer, Gate, Resp};

// ---------- The decisions ----------

fn reach() -> Reach {
    Reach { settled: true, reaches: 130.0, all: false, seek_end: 125.0, parked_at: 100.0, floor: 96.0, margin: 8.0 }
}

#[test]
fn a_climb_needs_more_in_hand_than_a_step_down_and_a_late_one_least() {
    assert_eq!(margin(false, false), 8.0);
    assert_eq!(margin(false, true), 8.0, "a climb is never hurried");
    assert_eq!(margin(true, false), 3.0);
    assert_eq!(margin(true, true), 1.5);
}

#[test]
fn a_place_is_held_once_the_frame_is_up_and_seconds_past_it_are_there() {
    let r = reach();
    assert!(r.holds(100.0));
    assert!(!Reach { settled: false, ..r }.holds(100.0), "no frame up yet");
    assert!(!Reach { reaches: 107.9, ..r }.holds(100.0), "under the margin");
    assert!(Reach { reaches: 108.0, ..r }.holds(100.0));
    // The end of the film, or a full cache: no more is coming.
    assert!(Reach { reaches: 100.6, all: true, ..r }.holds(100.0));
    assert!(!Reach { reaches: 100.5, all: true, ..r }.holds(100.0));
}

/// The seekable stretch ends at the last keyframe read, short of the last
/// packet: a move to between the two fetched two segments again.
#[test]
fn a_standby_is_only_moved_within_what_it_can_reach_without_a_fetch() {
    let r = Reach { seek_end: 104.0, ..reach() };
    assert!(r.holds(104.0));
    assert!(!r.holds(104.1));
    assert!(Reach { seek_end: 90.0, ..r }.holds(100.0), "where it already stands takes no seek");
}

#[test]
fn a_place_before_the_encode_begins_is_never_held() {
    assert!(!Reach { parked_at: 95.0, ..reach() }.holds(95.0));
    assert!(Reach { parked_at: 96.0, ..reach() }.holds(96.0));
}

#[test]
fn the_place_follows_the_picture_and_never_goes_before_the_floor() {
    assert_eq!(place(90.0, 100.0, 96.0, 1.0, false), 100.0, "still to come");
    assert_eq!(place(100.2, 100.0, 96.0, 1.0, false), 100.0, "only just there");
    assert_eq!(place(100.5, 100.0, 96.0, 1.5, false), 102.0, "missed: a little ahead");
    assert_eq!(place(98.0, 100.0, 96.0, 1.0, true), 98.0, "standing: where it stands");
    assert_eq!(place(91.0, 100.0, 96.0, 1.0, true), 96.0, "standing before the encode");
}

#[test]
fn a_stream_opened_past_the_place_is_swapped_to_where_it_opened() {
    assert_eq!(landed_past(130.35, 132.04), Some(132.04));
    assert_eq!(landed_past(139.08, 145.88), Some(145.88));
    // On the frame, or the one either side of it, is where it was sent.
    assert_eq!(landed_past(130.35, 130.35), None);
    assert_eq!(landed_past(130.35, 130.39), None);
    assert_eq!(landed_past(130.35, 130.31), None);
}

#[test]
fn each_miss_aims_further_ahead_up_to_four_seconds() {
    let mut c = 1.0;
    let mut all = Vec::new();
    for _ in 0..5 {
        c = next_catch_up(c);
        all.push(c);
    }
    assert_eq!(all, [1.5, 2.25, 3.375, 4.0, 4.0]);
}

#[test]
fn the_wait_is_coarse_until_the_place_is_near() {
    assert_eq!(nap(5.0, -0.03), Duration::from_millis(50));
    assert_eq!(nap(0.28, -0.03), Duration::from_millis(50));
    assert_eq!(nap(0.2, -0.03), Duration::from_millis(20));
    let near = nap(-0.02, -0.03).as_secs_f64();
    assert!((near - 0.006).abs() < 1e-6, "{near}");
    assert_eq!(nap(-0.03, -0.03), Duration::from_millis(1), "never a spin");
}

#[test]
fn the_start_lead_is_learnt_from_how_far_apart_the_two_were() {
    assert_eq!(START_LEAD, -0.03);
    assert_eq!(learn_start_lead(-0.03, 0.0), -0.03);
    assert!((learn_start_lead(-0.03, 0.1) - 0.04).abs() < 1e-9, "the new one behind: sooner");
    assert!((learn_start_lead(-0.03, -0.04) - -0.058).abs() < 1e-9, "ahead: later");
    assert_eq!(learn_start_lead(0.0, 5.0), 0.5);
    assert_eq!(learn_start_lead(0.0, -5.0), -0.15);
}

#[test]
fn the_seekable_end_is_that_of_the_stretch_the_position_is_in() {
    let state = json!({ "seekable-ranges": [
        { "start": 0.0, "end": 12.0 },
        { "start": 235.7, "end": 240.0 },
    ]});
    assert_eq!(seekable_end(&state, 235.7), Some(240.0));
    assert_eq!(seekable_end(&state, 238.0), Some(240.0));
    assert_eq!(seekable_end(&state, 235.3), Some(240.0), "half a second's grace");
    assert_eq!(seekable_end(&state, 300.0), None, "not in any stretch it holds");
    assert_eq!(seekable_end(&Value::Null, 10.0), None);
    assert_eq!(seekable_end(&json!({ "seekable-ranges": [{ "start": 5.0 }] }), 6.0), None);
}

#[test]
fn a_jump_is_told_from_playing_on() {
    assert!(!jumped(100.0, 100.05, 0.05, 1.0));
    assert!(!jumped(100.0, 104.9, 0.05, 1.0), "a short skip is caught up with");
    assert!(jumped(100.0, 110.0, 0.05, 1.0));
    assert!(!jumped(100.0, 99.5, 0.05, 1.0));
    assert!(jumped(100.0, 90.0, 0.05, 1.0));
    // A slow look is not a jump, and fast playback covers more ground.
    assert!(!jumped(100.0, 107.0, 7.0, 1.0));
    assert!(!jumped(100.0, 116.0, 7.0, 2.0));
}

fn sub(id: i64, lang: &str, title: &str, file: Option<&str>, selected: bool) -> Value {
    let mut t = json!({ "id": id, "type": "sub", "lang": lang, "title": title, "selected": selected });
    if let Some(f) = file {
        t["external-filename"] = json!(f);
    }
    t
}

#[test]
fn the_subtitle_shown_is_found_by_file_then_by_name() {
    let old = json!([
        { "id": 1, "type": "audio", "lang": "eng", "selected": true },
        sub(1, "eng", "English", None, false),
        sub(2, "fra", "Forced", Some("http://s/2.srt"), true),
    ]);
    let want = selected_sub(&old).unwrap();
    assert_eq!(want.lang, "fra");
    let by_file = json!([sub(1, "fra", "Forced", None, false), sub(7, "", "", Some("http://s/2.srt"), false)]);
    assert_eq!(matching_sub(&by_file, &want), Some(7));
    let by_name = json!([sub(1, "fra", "Full", None, false), sub(3, "fra", "Forced", None, false)]);
    assert_eq!(matching_sub(&by_name, &want), Some(3));
    assert_eq!(matching_sub(&json!([sub(1, "fra", "Full", None, false)]), &want), None);
    // A secondary subtitle is not the one shown, and a nameless one is like no other.
    let mut second = sub(4, "deu", "", None, true);
    second["main-selection"] = json!(1);
    assert_eq!(selected_sub(&json!([second])), None);
    let nameless = selected_sub(&json!([sub(1, "", "", None, true)])).unwrap();
    assert_eq!(matching_sub(&json!([sub(1, "", "", None, false)]), &nameless), None);
}

#[test]
fn the_new_stream_shows_the_subtitle_the_old_one_did() {
    let adds = || {
        vec![
            json!(["sub-add", "http://s/2.srt", "select", "English", "eng"]),
            json!(["sub-add", "http://s/3.srt", "auto", "French", "fra"]),
        ]
    };
    let flags = |a: &[Value]| a.iter().map(|c| c[2].as_str().unwrap().to_string()).collect::<Vec<_>>();
    // None shown: none here either, whatever Settings would pick.
    let (sid, a) = choose_subs(None, &json!([]), adds());
    assert_eq!((sid, flags(&a)), (Some(json!("no")), vec!["auto".into(), "auto".into()]));
    // One of the files the server sends beside the stream.
    let french = Sub { external: Some("http://s/3.srt".into()), lang: "fra".into(), title: "French".into() };
    let (sid, a) = choose_subs(Some(&french), &json!([]), adds());
    assert_eq!((sid, flags(&a)), (None, vec!["auto".into(), "select".into()]));
    let elsewhere = Sub { external: Some("http://s/old/3.srt".into()), ..french.clone() };
    assert_eq!(flags(&choose_subs(Some(&elsewhere), &json!([]), adds()).1), ["auto", "select"]);
    // One inside the stream.
    let (sid, a) = choose_subs(Some(&french), &json!([sub(4, "fra", "French", None, false)]), adds());
    assert_eq!((sid, flags(&a)), (Some(json!(4)), vec!["auto".into(), "auto".into()]));
    // Not there at all: the usual choice stands.
    let other = Sub { external: None, lang: "jpn".into(), title: String::new() };
    let (sid, a) = choose_subs(Some(&other), &json!([]), adds());
    assert_eq!((sid, flags(&a)), (None, vec!["select".into(), "auto".into()]));
}

#[test]
fn the_backlog_keeps_the_last_word_on_the_stream_and_nothing_on_the_viewers_settings() {
    let ev = |name: &str, data: Value| json!({ "event": "property-change", "name": name, "data": data });
    let mut b = Vec::new();
    for m in [
        ev("pause", json!(true)),
        ev("mute", json!(true)),
        ev("volume", json!(100)),
        ev("duration", json!(1.0)),
        ev("vo-configured", json!(false)),
        json!({ "event": "file-loaded" }),
        ev("duration", json!(2.0)),
        ev("vo-configured", json!(true)),
        json!({ "event": "end-file", "reason": "error" }),
    ] {
        keep(&mut b, m);
    }
    assert_eq!(
        b,
        [
            ev("duration", json!(2.0)),
            ev("vo-configured", json!(true)),
            json!({ "event": "end-file", "reason": "error" })
        ]
    );
}

#[test]
fn a_core_either_ends_or_is_handed_over() {
    let f = Fate::default();
    assert!(f.end());
    assert!(!f.hand_over(), "too late");
    let f = Fate::default();
    assert!(f.hand_over() && f.handed_over());
    assert!(!f.end(), "its end is nobody's business now");
}

#[test]
fn a_held_pause_is_told_to_nobody_and_the_viewers_own_is() {
    let ev = |on: bool| json!({ "event": "property-change", "name": "pause", "data": on });
    let h = Hold::default();
    assert!(!h.swallows(&ev(true), || true));
    h.begin();
    assert!(h.swallows(&ev(true), || true) && h.swallows(&ev(false), || false));
    assert!(!h.swallows(&json!({ "event": "property-change", "name": "mute", "data": true }), || true));
    h.end();
    assert!(h.swallows(&ev(true), || false), "the held pause, read late");
    assert!(!h.swallows(&ev(true), || true), "a pause that stands");
    assert!(!h.swallows(&ev(false), || false));
}

#[test]
fn the_status_keeps_what_is_the_viewers_and_drops_what_was_the_streams() {
    let st = Status {
        active: true,
        position: 60.0,
        duration: 600.0,
        title: "T".into(),
        item_id: "i".into(),
        volume: 70.0,
        mute: true,
        speed: 1.5,
        sub_delay: -0.5,
        audio_delay: 0.2,
        buffered: 90.0,
        buffering: true,
        drops_vo: 9,
        hwdec: "vaapi".into(),
        link_bps: Some(1.0),
        fetching: true,
        vo_configured: true,
        ..Default::default()
    };
    let mut play = request("http://x").play;
    let new = after_swap(&st, 60.04, &play);
    assert!(new.active && !new.paused && new.mute);
    assert_eq!((new.position, new.duration, new.volume, new.speed), (60.04, 600.0, 70.0, 1.5));
    assert_eq!((new.title.as_str(), new.item_id.as_str(), new.sub_delay, new.audio_delay), ("T", "i", -0.5, 0.2));
    assert!(!new.buffering && !new.fetching && !new.vo_configured && new.hwdec.is_empty() && new.link_bps.is_none());
    assert_eq!((new.buffered, new.drops_vo), (0.0, 0));
    play.known_duration_seconds = Some(601.0);
    assert_eq!(after_swap(&st, 60.04, &play).duration, 601.0);
}

/// What the page reads.
#[test]
fn the_request_and_the_answer_have_these_shapes() {
    let r: HandOverRequest =
        serde_json::from_value(json!({ "play": { "url": "http://x" }, "target": 12.5, "floor": 9.0, "eager": true })).unwrap();
    assert_eq!((r.target, r.floor, r.eager, r.play.url.as_str()), (12.5, 9.0, true, "http://x"));
    let r: HandOverRequest = serde_json::from_value(json!({ "play": { "url": "http://x" }, "target": 1 })).unwrap();
    assert_eq!((r.floor, r.eager), (0.0, false));
    let made = HandOver { outcome: "made", at: Some(12.5), lined_up_ms: Some(300), why: None };
    assert_eq!(serde_json::to_value(&made).unwrap(), json!({ "outcome": "made", "at": 12.5, "lined_up_ms": 300 }));
    let _s = sandbox();
    assert_eq!(
        serde_json::to_value(HandOver::not("failed", "dry")).unwrap(),
        json!({ "outcome": "failed", "why": "dry" })
    );
}

// ---------- The whole of it, with real cores and no window ----------

/// The surface as a hand-over sees it, keeping a list of what it was asked.
struct FakeStage {
    asked: StdMutex<Vec<String>>,
    refuses: Option<&'static str>,
    attaches: bool,
    promotes: bool,
}

impl FakeStage {
    fn good() -> Self {
        FakeStage { asked: Default::default(), refuses: None, attaches: true, promotes: true }
    }
    fn say(&self, what: &str) {
        self.asked.lock().unwrap().push(what.into());
    }
    fn asked(&self) -> Vec<String> {
        self.asked.lock().unwrap().clone()
    }
}

impl Stage for FakeStage {
    fn refuses(&self) -> Option<&'static str> {
        self.refuses
    }
    fn attach(&self, _: Arc<Mpv>) -> Result<(), String> {
        self.say("attach");
        Ok(())
    }
    fn attach_standby(&self, _: Arc<Mpv>) -> Result<(), String> {
        self.say("standby");
        if self.attaches { Ok(()) } else { Err("no".into()) }
    }
    fn promote_standby(&self, _: Arc<Mpv>) -> bool {
        self.say("promote");
        self.promotes
    }
    fn retire_old(&self) {
        self.say("retire");
    }
    fn drop_standby(&self) {
        self.say("drop");
    }
    fn adopt_session(&self) -> u64 {
        self.say("adopt");
        2
    }
    fn hide_if(&self, id: u64) {
        self.say(&format!("hide {id}"));
    }
}

fn quiet() -> Vec<String> {
    vec!["--ao=null".into(), "--vo=null".into()]
}

/// Fifteen seconds of picture and sound, in the repository.
fn clip() -> String {
    mpv::sync_test_clip(24).expect("the repo's SyncTest-24.mov").to_string_lossy().into_owned()
}

fn request(url: &str) -> HandOverRequest {
    serde_json::from_value(json!({ "play": { "url": url }, "target": 3.0 })).unwrap()
}

fn context(server: &str, play_session: &str) -> PlayContext {
    serde_json::from_value(json!({ "item_id": "item1", "server_url": server, "play_session_id": play_session })).unwrap()
}

fn app() -> tauri::App<tauri::test::MockRuntime> {
    let app = tauri::test::mock_builder()
        .build(tauri::test::mock_context(tauri::test::noop_assets()))
        .expect("mock app");
    app.manage(Player::new());
    app
}

/// Have `player` play `url` as `play()` leaves it, less the window.
async fn playing<R: Runtime>(
    app: &AppHandle<R>,
    stage: Arc<dyn Stage>,
    url: &str,
    ctx: Option<PlayContext>,
    prefs: Vec<String>,
) -> SessionHandle {
    let player = app.state::<Player>();
    let (session, rx) = mpv::Session::start(mpv::Options { volume: 100.0, prefs, ..Default::default() }).expect("mpv core");
    let session = Arc::new(session);
    observe_all(&session);
    session.command(json!(["loadfile", url])).unwrap();
    let handle = SessionHandle {
        session: session.clone(),
        stop: Default::default(),
        exited: Default::default(),
        exited_flag: Default::default(),
        fate: Default::default(),
        hold: Default::default(),
        ctx: ctx.clone(),
        url: url.into(),
    };
    *player.session.lock().await = Some(handle.clone());
    *player.status.lock().unwrap() = Status { active: true, item_id: "item1".into(), speed: 1.0, ..Default::default() };
    let my_epoch = player.epoch.fetch_add(1, Ordering::SeqCst) + 1;
    player.spawn_supervisor(
        app,
        SupervisorParts {
            session,
            rx,
            backlog: Vec::new(),
            ctx,
            my_epoch,
            surface: stage,
            surface_session: 1,
            lock_duration: false,
            local_subs: Vec::new(),
            stop: handle.stop.clone(),
            exited: handle.exited.clone(),
            exited_flag: handle.exited_flag.clone(),
            fate: handle.fate.clone(),
            hold: handle.hold.clone(),
            subs_cancelled: Default::default(),
            reached_back: true,
            took_over: None,
        },
    );
    let h = handle.clone();
    wait_until("the first stream to play", move || h.session.get_f64("time-pos").is_some_and(|t| t > 0.1)).await;
    handle
}

fn outcome(out: &HandOver) -> (&'static str, Option<&'static str>) {
    (out.outcome, out.why)
}

#[tokio::test]
async fn what_cannot_be_handed_over_is_said_to_be_unavailable_and_nothing_is_touched() {
    let _s = sandbox();
    let app = app();
    let player = app.state::<Player>();
    let stage = Arc::new(FakeStage::good());
    let ask = |stage: Arc<FakeStage>, req: HandOverRequest, any: bool| {
        let (player, app) = (app.state::<Player>(), app.handle().clone());
        async move { outcome(&player.hand_over_on(&app, stage, quiet(), req, any).await) }
    };
    assert_eq!(ask(stage.clone(), request("http://x"), false).await, ("unavailable", Some("nothing-playing")));

    let old = playing(app.handle(), stage.clone(), &clip(), None, quiet()).await;
    assert_eq!(ask(stage.clone(), request("http://x"), false).await, ("unavailable", Some("local")));
    let floating = Arc::new(FakeStage { refuses: Some("pip"), ..FakeStage::good() });
    assert_eq!(ask(floating, request("http://x"), true).await, ("unavailable", Some("pip")));
    crate::config::merge(json!({ "auto_two_players": false })).unwrap();
    assert_eq!(ask(stage.clone(), request("http://x"), true).await, ("unavailable", Some("off")));
    crate::config::merge(json!({ "auto_two_players": true })).unwrap();

    let mut other = request("http://x");
    other.play.ctx = Some(context("http://x", "p"));
    assert_eq!(ask(stage.clone(), other, true).await, ("unavailable", Some("another-title")));
    for (live, why) in [(true, "live"), (false, "local")] {
        let mut c = context("http://x", "p");
        c.live = live;
        c.is_local = !live;
        player.session.lock().await.as_mut().unwrap().ctx = Some(c);
        assert_eq!(ask(stage.clone(), request("http://x"), false).await, ("unavailable", Some(why)));
    }
    player.session.lock().await.as_mut().unwrap().ctx = None;
    {
        let _starting = player.transition.lock().await;
        assert_eq!(ask(stage.clone(), request("http://x"), true).await, ("unavailable", Some("busy")));
    }
    assert!(stage.asked().is_empty(), "{:?}", stage.asked());

    let broken = Arc::new(FakeStage { attaches: false, ..FakeStage::good() });
    assert_eq!(ask(broken, request(&clip()), true).await, ("unavailable", Some("surface")));
    assert!(!old.exited_flag.load(Ordering::SeqCst) && !old.session.get_flag("pause"));
    assert!(player.handover_cancel.lock().unwrap().is_none(), "left itself marked as running");
    player.stop().await;
}

/// The swap itself: the new core takes the session, the sound and the
/// viewer's settings; the page is told, the bar is never without a position,
/// and the old core goes without a word.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_picture_is_handed_over_and_the_old_core_goes_quietly() {
    let _s = sandbox();
    let server = FakeServer::start(|_| Resp::status(204));
    sign_in(&server.url);
    let app = app();
    let player = app.state::<Player>();
    let status = capture_events(app.handle(), "player-status");
    let said = capture_events(app.handle(), "player-handover");
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage.clone(), &clip(), Some(context(&server.url, "old")), quiet()).await;
    for (k, v) in [("volume", json!(63)), ("sub-delay", json!(-0.25)), ("speed", json!(1.25))] {
        old.session.command(json!(["set_property", k, v])).unwrap();
    }

    let mut req = request(&clip());
    req.play.ctx = Some(context(&server.url, "new"));
    let out = player.hand_over_on(app.handle(), stage.clone(), quiet(), req, true).await;
    assert_eq!(outcome(&out), ("made", None), "{}", debug_log());
    let at = out.at.unwrap();
    assert!((2.9..3.6).contains(&at), "swapped at {at}");
    assert!(out.lined_up_ms.is_some());
    assert!(debug_log().contains("hand-over: changed with the old stream at"));

    assert_eq!(stage.asked(), ["standby", "promote", "adopt", "retire"]);
    assert!(old.exited_flag.load(Ordering::SeqCst), "the old core was left running");
    let new = player.session.lock().await.clone().unwrap();
    assert!(!Arc::ptr_eq(&new.session, &old.session));
    assert!(!new.session.get_flag("mute") && !new.session.get_flag("pause"));
    assert_eq!(new.session.get_f64("volume"), Some(63.0));
    assert_eq!(new.session.get_f64("sub-delay"), Some(-0.25));
    assert_eq!(new.session.get_f64("speed"), Some(1.25));

    // Its own supervisor is at work: the position goes on.
    let from = player.status().position;
    assert!(from >= 2.9, "{from}");
    wait_until("the position to go on", || app.state::<Player>().status().position > from + 0.5).await;
    let st = player.status();
    assert!(st.active && !st.paused && !st.mute && st.vo_configured);

    wait_until("both reports", || server.requests_to("/Sessions/Playing").len() == 2).await;
    let told: Vec<(String, Value)> = server
        .requests()
        .iter()
        .filter(|r| r.path() != "/Sessions/Playing/Progress")
        .map(|r| (r.path().to_string(), r.json()["PlaySessionId"].clone()))
        .collect();
    let want = [("/Sessions/Playing", "old"), ("/Sessions/Playing/Stopped", "old"), ("/Sessions/Playing", "new")];
    assert_eq!(told, want.map(|(p, s)| (p.to_string(), json!(s))));
    let stopped = server.requests_to("/Sessions/Playing/Stopped")[0].json();
    assert!((stopped["PositionTicks"].as_f64().unwrap() / 1e7 - at).abs() < 0.2, "{stopped}");

    let phases: Vec<Value> = said.all().iter().map(|e| e["phase"].clone()).collect();
    assert_eq!(phases, [json!("lined-up"), json!("made")]);
    assert_eq!(said.last()["at"], json!(at));
    for e in status.all() {
        assert_eq!((&e["active"], &e["paused"], &e["mute"]), (&json!(true), &json!(false), &json!(false)), "{e}");
    }

    // Stop still finds the one that is playing, and says so.
    player.stop().await;
    assert!(new.exited_flag.load(Ordering::SeqCst));
    wait_until("the end to be told", || status.last()["ended"] == json!(true)).await;
    assert_eq!(status.all().iter().filter(|e| e["ended"] == json!(true)).count(), 1);
    assert_eq!(stage.asked().last().map(String::as_str), Some("hide 2"));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_muted_viewer_stays_muted_and_the_lead_is_learnt() {
    let _s = sandbox();
    let app = app();
    let player = app.state::<Player>();
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage.clone(), &clip(), None, quiet()).await;
    old.session.command(json!(["set_property", "mute", true])).unwrap();
    wait_until("the mute to be noted", || app.state::<Player>().status().mute).await;
    let out = player.hand_over_on(app.handle(), stage.clone(), quiet(), request(&clip()), true).await;
    assert_eq!(outcome(&out), ("made", None), "{}", debug_log());
    let new = player.session.lock().await.clone().unwrap();
    assert!(new.session.get_flag("mute") && player.status().mute);
    let lead = *player.start_lead.lock().unwrap();
    assert!((-0.15..=0.5).contains(&lead));
    player.stop().await;
}

/// What a line-up given up on must leave behind: the old stream playing, its
/// reading as it was, no second core, and nothing said to the page.
async fn given_up(
    end: impl FnOnce(AppHandle<tauri::test::MockRuntime>, SessionHandle),
    eager: bool,
    want: &'static str,
) -> (tauri::App<tauri::test::MockRuntime>, SessionHandle) {
    let app = app();
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage.clone(), &clip(), None, quiet()).await;
    let limit = old.session.get_string("demuxer-max-bytes");
    let mut req = request(&clip());
    req.target = 12.0;
    req.eager = eager;
    let run = {
        let (app, stage) = (app.handle().clone(), stage.clone());
        tokio::spawn(async move {
            let player = app.state::<Player>();
            player.hand_over_on(&app, stage, quiet(), req, true).await
        })
    };
    wait_until("the standby", || debug_log().contains("hand-over: lined up at")).await;
    if eager {
        assert_eq!(old.session.get_string("demuxer-max-bytes").as_deref(), Some("65536"));
    }
    let asked = Instant::now();
    end(app.handle().clone(), old.clone());
    let out = run.await.unwrap();
    assert_eq!(outcome(&out), ("failed", Some(want)), "{}", debug_log());
    assert!(asked.elapsed() < Duration::from_secs(4), "took {:?} to give up", asked.elapsed());
    assert_eq!(stage.asked()[..2], ["standby", "drop"]);
    if old.session.get_string("path").is_some() {
        assert_eq!(old.session.get_string("demuxer-max-bytes"), limit);
    }
    assert!(app.state::<Player>().handover_cancel.lock().unwrap().is_none());
    (app, old)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn cancelling_ends_a_line_up_and_the_old_stream_plays_on() {
    let _s = sandbox();
    let (app, old) = given_up(|app, _| app.state::<Player>().cancel_hand_over(), true, "cancelled").await;
    let from = old.session.get_f64("time-pos").unwrap();
    wait_until("the old stream to play on", || old.session.get_f64("time-pos").is_some_and(|t| t > from + 0.2)).await;
    assert!(!old.session.get_flag("mute") && app.state::<Player>().is_active());
    app.state::<Player>().stop().await;
}

/// A Stop is never queued behind a line-up.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn stopping_ends_a_line_up_and_the_title() {
    let _s = sandbox();
    let stop = |app: AppHandle<tauri::test::MockRuntime>, _| {
        tokio::spawn(async move { app.state::<Player>().stop().await });
    };
    let (app, old) = given_up(stop, false, "cancelled").await;
    wait_until("the title to stop", || !app.state::<Player>().is_active()).await;
    assert!(old.exited_flag.load(Ordering::SeqCst));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_pause_or_a_jump_drops_the_move() {
    let _s = sandbox();
    let pause = |_, old: SessionHandle| old.session.command(json!(["cycle", "pause"])).unwrap();
    let (app, old) = given_up(pause, false, "paused").await;
    assert!(old.session.get_flag("pause"), "the viewer's pause was undone");
    wait_until("the pause to be told", || app.state::<Player>().status().paused).await;
    app.state::<Player>().stop().await;
    crate::config::reset_for_tests();
    let _ = std::fs::remove_file(crate::config::data_dir().join("debug.log"));
    let jump = |_, old: SessionHandle| old.session.command(json!(["seek", 9, "absolute"])).unwrap();
    let (app, _) = given_up(jump, false, "jumped").await;
    app.state::<Player>().stop().await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_stream_that_cannot_be_opened_fails_the_move_and_not_the_title() {
    let _s = sandbox();
    let app = app();
    let player = app.state::<Player>();
    let ended = capture_events(app.handle(), "player-status");
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage.clone(), &clip(), None, quiet()).await;
    let out = player.hand_over_on(app.handle(), stage.clone(), quiet(), request("/nowhere/at-all.mkv"), true).await;
    assert_eq!(outcome(&out), ("failed", Some("stream")));
    assert!(!old.exited_flag.load(Ordering::SeqCst) && player.is_active());
    assert!(ended.all().iter().all(|e| e["active"] == json!(true)));

    // The video thread says no: the same, and the standby is not heard.
    let refused = Arc::new(FakeStage { promotes: false, ..FakeStage::good() });
    let out = player.hand_over_on(app.handle(), refused.clone(), quiet(), request(&clip()), true).await;
    assert_eq!(outcome(&out), ("failed", Some("swap")), "{}", debug_log());
    assert_eq!(refused.asked(), ["standby", "promote", "drop"]);
    let now = player.session.lock().await.clone().unwrap();
    assert!(Arc::ptr_eq(&now.session, &old.session) && !old.session.get_flag("mute"));
    player.stop().await;
}

/// A core that never holds more than a moment ahead, as a line that has given
/// out leaves it.
fn dry() -> Vec<String> {
    [quiet(), vec!["--cache=no".into(), "--demuxer-readahead-secs=0.1".into()]].concat()
}

/// A server whose line gives out: two seconds of a minute of silence, then
/// nothing until the gate opens. mpv 0.37 (Ubuntu 24.04, CI) reads a second
/// ahead whatever it is told, so [`dry`] alone never runs a playing stream out
/// there. For a core told to play from the header (`--demuxer-lavf-probe-info=no`):
/// newer FFmpeg otherwise reads past the two seconds before playing any.
fn gives_out(gate: &Gate) -> FakeServer {
    const RATE: u32 = 48_000 * 4;
    let mut head = b"RIFF".to_vec();
    head.extend((36 + RATE * 60).to_le_bytes());
    head.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
    head.extend(48_000u32.to_le_bytes());
    head.extend(RATE.to_le_bytes());
    head.extend(b"\x04\0\x20\0data");
    head.extend((RATE * 60).to_le_bytes());
    head.resize(head.len() + RATE as usize * 2, 0);
    let gate = gate.clone();
    FakeServer::start(move |_| Resp {
        status: 200,
        headers: vec![("Content-Type".into(), "audio/wav".into())],
        body: Body::Gated { first: head.clone(), rest: vec![0; RATE as usize * 58], gate: gate.clone(), sized: true },
    })
}

/// A step down whose old stream has run dry holds the picture where it is and
/// swaps there. That pause is the player's own: nobody hears of it.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_picture_run_dry_is_held_unannounced_and_swapped_where_it_stands() {
    let _s = sandbox();
    let app = app();
    let player = app.state::<Player>();
    let status = capture_events(app.handle(), "player-status");
    let stage = Arc::new(FakeStage::good());
    let gate = Gate::new();
    let server = gives_out(&gate);
    playing(app.handle(), stage.clone(), &server.url, None, [quiet(), vec!["--demuxer-lavf-probe-info=no".into()]].concat()).await;
    let mut req = request(&clip());
    req.eager = true;
    req.target = 6.0;
    let out = player.hand_over_on(app.handle(), stage.clone(), quiet(), req, true).await;
    assert_eq!(outcome(&out), ("made", None), "{}", debug_log());
    assert!(out.at.unwrap() < 4.0, "it waited for the place: {out:?}");
    assert!(debug_log().contains("the old stream has run out at"));
    assert!(debug_log().contains(", standing"));
    assert_eq!(*player.start_lead.lock().unwrap(), START_LEAD, "nothing learnt from a standing picture");
    let from = player.status().position;
    wait_until("the position to go on", || app.state::<Player>().status().position > from + 0.5).await;
    assert!(status.all().iter().all(|e| e["paused"] == json!(false)), "{:?}", status.all());
    player.stop().await;
}

/// A server that takes its time to answer a report (a line the stream has
/// filled) holds up neither the position nor the pause the page is told: the
/// position used to stand still, then leap, and a move being readied took that
/// for a jump and was dropped (2026-12-25).
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_slow_answer_to_a_report_does_not_hold_the_status_up() {
    let _s = sandbox();
    let let_go = Arc::new(AtomicBool::new(false));
    let server = {
        let let_go = let_go.clone();
        FakeServer::start(move |req| {
            let began = Instant::now();
            while req.path().ends_with("/Progress") && !let_go.load(Ordering::SeqCst) && began.elapsed() < Duration::from_secs(20) {
                std::thread::sleep(Duration::from_millis(10));
            }
            Resp::status(204)
        })
    };
    sign_in(&server.url);
    let app = app();
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage, &clip(), Some(context(&server.url, "one")), quiet()).await;
    let status = || app.state::<Player>().status();
    old.session.command(json!(["set_property", "pause", true])).unwrap();
    wait_until("the pause", || status().paused).await;
    wait_until("the report of it", || server.requests_to("/Sessions/Playing/Progress").len() == 1).await;
    old.session.command(json!(["set_property", "pause", false])).unwrap();
    wait_until("the play", || !status().paused).await;
    let from = status().position;
    wait_until("the position to go on", || status().position > from + 0.5).await;
    // Reported in turn: the second waits for the first, the stop for both.
    assert_eq!(server.requests_to("/Sessions/Playing/Progress").len(), 1);
    let_go.store(true, Ordering::SeqCst);
    app.state::<Player>().stop().await;
    wait_until("the stop to be reported", || server.requests_to("/Sessions/Playing/Stopped").len() == 1).await;
    let told: Vec<Value> = server.requests_to("/Sessions/Playing/Progress").iter().map(|r| r.json()["IsPaused"].clone()).collect();
    assert_eq!(told, [json!(true), json!(false)]);
}

/// The reach back is for the opening: a jump of the viewer's afterwards must
/// not have the server encode a segment nobody asked for.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_reach_back_ends_once_the_stream_is_open() {
    let _s = sandbox();
    let app = app();
    let prefs = [quiet(), vec!["--hr-seek-demuxer-offset=6".into()]].concat();
    let one = playing(app.handle(), Arc::new(FakeStage::good()), &clip(), None, prefs).await;
    wait_until("the reach back to end", || one.session.get_f64("hr-seek-demuxer-offset") == Some(0.0)).await;
    // A standby has one of its own, until it is swapped to.
    let player = app.state::<Player>();
    let mut asked = request(&clip());
    asked.play.reach_back = Some(2.0);
    let out = player.hand_over_on(app.handle(), Arc::new(FakeStage::good()), quiet(), asked, true).await;
    assert_eq!(outcome(&out), ("made", None), "{}", debug_log());
    let new = player.session.lock().await.clone().unwrap();
    assert_eq!(new.session.get_f64("hr-seek-demuxer-offset"), Some(0.0));
    player.stop().await;
}

/// Held with the new stream not coming: the viewer's Pause is a pause, though
/// the core was paused already; left alone, it is given up after 8 s.
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_held_picture_is_let_go_and_a_press_of_pause_there_is_a_pause() {
    let _s = sandbox();
    let app = app();
    let player = app.state::<Player>();
    let status = capture_events(app.handle(), "player-status");
    let stage = Arc::new(FakeStage::good());
    let old = playing(app.handle(), stage.clone(), &clip(), None, dry()).await;
    // Past the end of the clip, so the standby never holds it.
    let never = || {
        let mut r = request(&clip());
        r.eager = true;
        r.floor = 100.0;
        r.target = 100.0;
        // The clip does not end by itself while this waits.
        r
    };
    old.session.command(json!(["set_property", "keep-open", true])).unwrap();
    let run = |req| {
        let (app, stage) = (app.handle().clone(), stage.clone());
        tokio::spawn(async move { app.state::<Player>().hand_over_on(&app, stage, vec![
            "--ao=null".into(), "--vo=null".into(), "--keep-open=yes".into()], req, true).await })
    };
    let first = run(never());
    wait_until("the hold", || old.session.get_flag("pause")).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(!player.status().paused, "the hold was told");
    player.send(json!(["cycle", "pause"])).await.unwrap();
    assert_eq!(outcome(&first.await.unwrap()), ("failed", Some("paused")));
    assert!(old.session.get_flag("pause") && player.status().paused);
    wait_until("the pause to be told", || status.last()["paused"] == json!(true)).await;

    player.send(json!(["cycle", "pause"])).await.unwrap();
    wait_until("play to go on", || !app.state::<Player>().status().paused).await;
    let told = status.all().len();
    let second = run(never()).await.unwrap();
    assert_eq!(outcome(&second), ("failed", Some("dry")), "{}", debug_log());
    assert!(!old.session.get_flag("pause"), "left standing");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(status.all()[told..].iter().all(|e| e["paused"] == json!(false)));
    player.stop().await;
}
