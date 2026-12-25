//! libmpv in place of an mpv process, shaped like the JSON IPC it replaces.
//!
//! Playback used to be a child process reached over a unix socket: commands
//! went out as `{"command": [...]}` lines and events came back as JSON. That
//! socket is gone — mpv now runs inside this process, because a render context
//! (see [`render.rs`](crate::render)) can only be built on a handle we own.
//! Everything above this module still speaks the same JSON, though, which is
//! deliberate: [`player.rs`](crate::player) has ~270 lines of event handling
//! that are worth keeping exactly as they are, and the frontend's uosc escape
//! hatch passes mpv command arrays straight through from JavaScript.
//!
//! So this is an adapter, not a wrapper. [`Session::command`] takes the same
//! array the socket took, and the event thread emits the same objects the
//! socket emitted — `mpv_event_to_node` is in fact the very call mpv's own IPC
//! server makes before serialising, so the shapes are not merely similar.
//!
//! `libmpv2`'s safe API is not enough on its own here: its `PropertyData`
//! panics on `MPV_FORMAT_NODE` (`unimplemented!()`), and `track-list`,
//! `chapter-list` and `mouse-pos` are all node-typed. The event loop and the
//! command path are therefore hand-rolled on `libmpv2-sys`, the same way
//! `render.rs` hand-rolls the render context.
//!
//! Threading: the handle is `Send + Sync` and every mpv call except
//! `mpv_wait_event` is thread-safe, so commands come from wherever the caller
//! happens to be (tokio, the D-Bus thread) while one dedicated OS thread stays
//! parked in `mpv_wait_event`. That thread holds an `Arc<Mpv>` of its own, so
//! the handle cannot be destroyed out from under it.

use libmpv2::Mpv;
use serde_json::{Map, Value};
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::PathBuf;
use std::sync::Arc;
use tokio::sync::mpsc;

// --------------------------------------------------------------- config dirs

/// The frame rates the audio sync clips come in: the Apple app's
/// `DelayRate.presets`, rendered by `Aquarium/Tools/SyncTestClip`.
pub const SYNC_TEST_RATES: [u32; 5] = [24, 25, 30, 50, 60];

/// A sync clip: installed at /usr/share/aquarium/sync beside the executable's
/// share folder, or, in a build from the repository, the Apple app's own copy.
pub fn sync_test_clip(fps: u32) -> Option<PathBuf> {
    sync_clip_from(fps, std::env::current_exe().ok(), Some(PathBuf::from(env!("CARGO_MANIFEST_DIR"))))
}

fn sync_clip_from(fps: u32, exe: Option<PathBuf>, manifest: Option<PathBuf>) -> Option<PathBuf> {
    if !SYNC_TEST_RATES.contains(&fps) {
        return None;
    }
    let name = format!("SyncTest-{fps}.mov");
    let installed = exe.and_then(|e| e.parent().map(|d| d.join("../share/aquarium/sync").join(&name)));
    let repo = manifest.map(|m| m.join("../../Aquarium/Aquarium/Player/TV").join(&name));
    [installed, repo].into_iter().flatten().find(|p| p.is_file()).and_then(|p| p.canonicalize().ok())
}

/// mpv config dir shipped with the package (uosc UI + our control layout).
/// Installed at /usr/share/aquarium/mpv, found relative to the executable.
pub fn resolve_mpv_config_dir() -> Option<PathBuf> {
    config_dir_from(std::env::var("AQUARIUM_MPV_CONFIG").ok(), std::env::current_exe().ok())
}

/// [`resolve_mpv_config_dir`] with the environment and the executable's path
/// passed in, so tests need not change the process environment.
fn config_dir_from(env: Option<String>, exe: Option<PathBuf>) -> Option<PathBuf> {
    if let Some(p) = env {
        let p = PathBuf::from(p);
        if p.is_dir() {
            return Some(p);
        }
    }
    if let Some(exe) = exe {
        if let Some(dir) = exe.parent() {
            let cand = dir.join("../share/aquarium/mpv");
            if cand.is_dir() {
                return cand.canonicalize().ok();
            }
        }
    }
    None
}

/// Delete every mpv log. Run at sign-out, and at launch unless logging was
/// asked for, because logs from before `AQUARIUM_MPV_LOG` hold access tokens.
pub fn remove_logs() {
    let _ = std::fs::remove_dir_all(crate::config::data_dir().join("mpv-logs"));
}

/// Per-session mpv debug log under the app data dir, only when
/// `AQUARIUM_MPV_LOG` is set; keeps the last few.
///
/// Off by default because mpv's `log-file` records at debug level or above, and
/// that level includes every command's arguments: the `Authorization` header
/// set in `Session::start`, and any `ApiKey` in a transcode URL. A log taken
/// with this on holds a live token, so it must not be shared as it is.
pub fn mpv_log_path() -> Option<PathBuf> {
    std::env::var_os("AQUARIUM_MPV_LOG")?;
    let ts = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    new_log_in(&crate::config::data_dir().join("mpv-logs"), ts)
}

/// The part of [`mpv_log_path`] after the opt-in check: make `dir`, keep the
/// 5 newest logs in it, and name a new one for `ts` (seconds).
fn new_log_in(dir: &std::path::Path, ts: u64) -> Option<PathBuf> {
    let dir = dir.to_path_buf();
    std::fs::create_dir_all(&dir).ok()?;
    // Prune: keep the 5 newest logs.
    if let Ok(entries) = std::fs::read_dir(&dir) {
        let mut logs: Vec<_> = entries
            .filter_map(|e| e.ok())
            .filter(|e| e.file_name().to_string_lossy().ends_with(".log"))
            .collect();
        logs.sort_by_key(|e| {
            e.metadata()
                .and_then(|m| m.modified())
                .unwrap_or(std::time::SystemTime::UNIX_EPOCH)
        });
        while logs.len() > 5 {
            let old = logs.remove(0);
            let _ = std::fs::remove_file(old.path());
        }
    }
    Some(dir.join(format!("mpv-{}.log", ts)))
}

// -------------------------------------------------------------- throwaway probes
//
// Two things the Settings page wants that aren't playback: what mpv build is
// actually running, and what audio outputs it can see. Both used to shell out
// to the standalone `mpv` binary Aquarium depended on for exactly this; there
// is no such binary any more (see WAYLAND-MIGRATION.md Phase 5), so both spin
// up a throwaway core — `Mpv::new()` already gives the isolated, no-config,
// no-terminal handle these want — read one property, and drop it.

/// The mpv core's own version string (e.g. `"mpv 0.41.0"`), for diagnostics —
/// Settings and bug reports want to know what's actually running, not just
/// that *some* libmpv is linked in. `None` if the throwaway core couldn't be
/// created at all, which the caller should treat as "unknown", not an error.
///
/// Asked once per process: the linked library can't change under a running
/// app, and `app_info` (which reports this) runs on every sidebar refresh,
/// where a fresh core each time is a needless cost.
pub fn runtime_version() -> Option<String> {
    static VERSION: std::sync::OnceLock<Option<String>> = std::sync::OnceLock::new();
    VERSION
        .get_or_init(|| {
            unsafe {
                libc::setlocale(libc::LC_NUMERIC, c"C".as_ptr());
            }
            let mpv = Mpv::new().ok()?;
            mpv.get_property::<String>("mpv-version").ok()
        })
        .clone()
}

/// Audio outputs this machine has, as mpv sees them: `(name, description)`.
/// Asked of mpv rather than of PulseAudio/PipeWire directly, because the name
/// in the first half is the string that has to go back to mpv as
/// `--audio-device`, and only mpv knows how it spells its own devices.
///
/// `audio-device-list` is node-typed (an array of `{name, description}`
/// maps), which is exactly what `libmpv2`'s safe API can't read — see the
/// module docs — so this is hand-rolled on `libmpv2-sys` the same way the
/// event loop and command path are.
pub fn audio_devices() -> Vec<(String, String)> {
    unsafe {
        libc::setlocale(libc::LC_NUMERIC, c"C".as_ptr());
    }
    let Ok(mpv) = Mpv::new() else {
        return Vec::new();
    };
    let Ok(cname) = CString::new("audio-device-list") else {
        return Vec::new();
    };
    let mut node = empty_node();
    let err = unsafe {
        libmpv2_sys::mpv_get_property(
            mpv.ctx.as_ptr(),
            cname.as_ptr(),
            libmpv2_sys::mpv_format_MPV_FORMAT_NODE,
            &mut node as *mut libmpv2_sys::mpv_node as *mut c_void,
        )
    };
    if err < 0 {
        return Vec::new();
    }
    let value = node_to_json(&node);
    unsafe { libmpv2_sys::mpv_free_node_contents(&mut node) };
    devices_from(&value)
}

/// `audio-device-list`, as JSON, to `(name, description)` pairs: entries
/// without a name are dropped, and an empty description falls back to the name.
fn devices_from(value: &Value) -> Vec<(String, String)> {
    value
        .as_array()
        .map(|devices| {
            devices
                .iter()
                .filter_map(|d| {
                    let name = d.get("name")?.as_str()?.to_string();
                    let description = d
                        .get("description")
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.is_empty())
                        .unwrap_or(&name)
                        .to_string();
                    Some((name, description))
                })
                .collect()
        })
        .unwrap_or_default()
}

// ------------------------------------------------------------------- options

/// The per-stream half of mpv's configuration — everything the old command
/// line carried that isn't a user preference. The rest (decoding, languages,
/// subtitle appearance, audio, picture) arrives in `prefs` already formatted
/// as `--name=value`, straight from [`crate::prefs::Prefs::args`].
#[derive(Default)]
pub struct Options {
    /// Shown by uosc and reported to MPRIS; the container's own title is
    /// usually a transcoder artefact, so the server's wins.
    pub title: String,
    /// 0–130. Applied as an option rather than a command after startup, so a
    /// session the user left quiet doesn't open with a burst at full volume.
    pub volume: f64,
    /// Resume point in seconds. `None` for live streams and for a file that
    /// starts at the beginning.
    pub start: Option<f64>,
    /// How far before `start`, in seconds, mpv's reader is sent to find it. An
    /// HLS stream is read from the first keyframe at or after the place it is
    /// sent to, up to ten seconds on in a copied picture; sent this much
    /// earlier, mpv plays up to `start` unseen and opens there. No more than
    /// the server has: `reachBack` in handover.ts.
    pub reach_back: f64,
    /// `Authorization:` for the stream, when it goes to the Jellyfin server
    /// this token belongs to. See `player::http_auth_header`.
    pub auth_header: Option<String>,
    /// `user-agent` for the stream's HTTP requests. Set for a channel from a
    /// custom playlist (the same string `resolve_stream` warmed it up with);
    /// `None` keeps mpv's own.
    pub user_agent: Option<String>,
    /// `--name=value` strings from the Settings page.
    pub prefs: Vec<String>,
    /// Open on a still frame, exactly at `start` (a core lining up behind the
    /// one playing; see `player/handover.rs`).
    pub paused: bool,
    /// Open without sound.
    pub muted: bool,
}

// ------------------------------------------------------------------- session

/// A running mpv core and the thread draining its event queue.
pub struct Session {
    mpv: Arc<Mpv>,
    /// The bundled uosc, loaded on first use rather than with the core.
    ui_script: Option<PathBuf>,
    ui_loaded: std::sync::atomic::AtomicBool,
}

impl Session {
    /// Create the core, apply `opts`, and start the event thread. The receiver
    /// yields IPC-shaped JSON until mpv shuts down, at which point it closes.
    ///
    /// Nothing is playing yet: the caller loads a file with
    /// `command(json!(["loadfile", url]))` once it has attached the handle to
    /// the video surface, so the first frame has somewhere to go.
    pub fn start(opts: Options) -> Result<(Session, mpsc::UnboundedReceiver<Value>), String> {
        let config_dir = resolve_mpv_config_dir();
        let log_file = mpv_log_path();

        let mpv = Mpv::with_initializer(|init| {
            let set = |name: &str, value: &str| {
                // An option this mpv doesn't have is worth a log line and
                // nothing more: the old command line was filtered against
                // `mpv --list-options` for exactly this reason, and a
                // hard failure here would mean no playback at all.
                if let Err(e) = init.set_property(name, value) {
                    crate::debug_log_line(&format!("mpv: option {}={} rejected: {}", name, value, e));
                }
            };

            // No mpv-owned window exists any more, so no `--force-window` and
            // no `--gpu-context=x11egl` (that workaround existed only for the
            // embedded X11 child). The render API is the video output, and
            // naming it is what makes `mpv_render_context_create` legal.
            set("vo", "libmpv");
            set("terminal", "no");
            set("keep-open", "no");
            set("ytdl", "no");
            if let Some(ua) = opts.user_agent.as_deref().filter(|s| !s.trim().is_empty()) {
                set("user-agent", ua.trim());
            }
            // mpv before 2026 doesn't check HTTPS certificates unless told to,
            // and it sends the Authorization header on whatever answers. Naming
            // Debian's bundle means this doesn't depend on how the distro's
            // FFmpeg finds its default roots.
            set("tls-verify", "yes");
            const CA_BUNDLE: &str = "/etc/ssl/certs/ca-certificates.crt";
            if std::path::Path::new(CA_BUNDLE).exists() {
                set("tls-ca-file", CA_BUNDLE);
            }
            set("cache", "yes");
            // Read the stream in bursts rather than a trickle. With a plain
            // byte cap the demuxer tops the cache up the moment playback eats
            // into it, so the network (Wi-Fi radio included) never goes idle
            // for the length of a film. The hysteresis lets the cache run
            // down to 30 s before refilling it to the cap in one go; at the
            // 10 Mbps a typical 1080p transcode runs at, 150 MiB is about two
            // minutes, so the radio gets ~90 s off between refills. At bit
            // rates where the cap holds less than 30 s the hysteresis never
            // engages and reading is continuous, i.e. no worse than before.
            set("demuxer-max-bytes", "150MiB");
            set("demuxer-hysteresis-secs", "30");
            // PipeWire runs its whole graph at the smallest latency any
            // stream asks for, and mpv otherwise takes the server's default
            // quantum: ~47 wakeups a second in mpv's audio thread and in the
            // graph. Video has no use for low audio latency — mpv reports the
            // latency and schedules frames against it — so ask for 100 ms and
            // let the graph run at its largest quantum while only we play.
            set("pipewire-buffer", "100");
            // mpv's built-in Lua scripts, each a Lua VM with a thread of its
            // own and its own property observers: the stats page (`i`), the
            // console (`\``), the select menus, the positioning helpers, the
            // command history, conditional auto-profiles and the right-click
            // menu that input.conf already suppresses. Nothing in Aquarium
            // uses any of them.
            for builtin in [
                "load-stats-overlay",
                "load-console",
                "load-select",
                "load-positioning",
                "load-commands",
                "load-auto-profiles",
                "load-context-menu",
            ] {
                set(builtin, "no");
            }

            // libmpv reads no config files at all unless told to, and if told
            // to without a directory it would read the *command line player's*
            // config. Both are init-only options, which is why they are set
            // here rather than after `initialize()`.
            match &config_dir {
                Some(d) => {
                    set("config", "yes");
                    set("config-dir", &d.to_string_lossy());
                    // The bundled config carries uosc, which replaces mpv's
                    // own on-screen controller rather than sitting next to it.
                    set("osc", "no");
                    set("osd-bar", "no");
                    // Also off by default under libmpv, and also init-only:
                    // without it the bundled `input.conf` would load into a
                    // player that ignores key bindings.
                    set("input-default-bindings", "yes");
                    // uosc is *not* loaded with the core. With every one of
                    // its always-on elements turned off (uosc.conf) it has
                    // nothing to show until a menu opens, a stream stalls or
                    // the user pauses — yet it observes playback all the
                    // same, ~70 wakeups a second for the length of a film.
                    // `Session::ensure_ui` loads it the first time it's
                    // needed; see there.
                    set("load-scripts", "no");
                }
                None => {
                    set("config", "no");
                    set("osc", "yes");
                }
            }

            // Settings-page options, `--name=value` → `name`, `value`. Applied
            // after the config dir so the file cannot be read as one of them,
            // which is the ordering the command line used for the same reason.
            for arg in &opts.prefs {
                let Some((name, value)) = arg.trim_start_matches('-').split_once('=') else {
                    continue;
                };
                set(name, value);
            }

            if !opts.title.is_empty() {
                set("force-media-title", &opts.title);
            }
            set("volume", &format!("{:.0}", opts.volume.clamp(0.0, 130.0)));
            if let Some(s) = opts.start {
                // A core lining up has to land on the frame, and a reach back
                // is reckoned from the exact place.
                let decimals = if opts.paused || opts.reach_back > 0.0 { 3 } else { 1 };
                set("start", &format!("+{s:.decimals$}"));
                if opts.reach_back > 0.0 {
                    set("hr-seek-demuxer-offset", &format!("{:.3}", opts.reach_back));
                }
            }
            if opts.paused {
                set("pause", "yes");
            }
            if opts.muted {
                set("mute", "yes");
            }
            if let Some(log) = &log_file {
                set("log-file", &log.to_string_lossy());
            }
            Ok(())
        })
        .map_err(|e| format!("Could not start mpv: {}", e))?;

        let mpv = Arc::new(mpv);
        let (tx, rx) = mpsc::unbounded_channel();
        let thread_mpv = mpv.clone();
        std::thread::Builder::new()
            .name("mpv-events".into())
            .spawn(move || pump_events(thread_mpv, tx))
            .map_err(|e| format!("Could not start the mpv event thread: {}", e))?;
        let session = Session {
            mpv,
            ui_script: config_dir
                .as_ref()
                .map(|d| d.join("scripts").join("uosc"))
                .filter(|p| p.join("main.lua").is_file()),
            ui_loaded: std::sync::atomic::AtomicBool::new(false),
        };

        // Authenticate with a header rather than an `api_key=` query parameter:
        // the token would otherwise be written verbatim into Jellyfin's access
        // log and into our own mpv log for every stream.
        //
        // This is the one option that cannot simply be set. `http-header-fields`
        // is a *list*, and the MediaBrowser scheme is full of commas, so
        // assigning the header as a string splits it into malformed
        // continuation lines and the token never arrives — which is why the
        // command line said `--http-header-fields-append=`. That name does not
        // exist through the option API: setting it is accepted, does nothing,
        // and the only symptom is a 400 from Jellyfin. So the list is appended
        // to with the command that exists for exactly this.
        if let Some(auth) = &opts.auth_header {
            session.command(serde_json::json!([
                "change-list",
                "http-header-fields",
                "append",
                format!("Authorization: {}", auth)
            ]))?;
        }

        crate::debug_log_line(&format!(
            "mpv: core up, config-dir={:?} log={:?}",
            config_dir, log_file
        ));
        Ok((session, rx))
    }

    /// The handle to hand [`crate::surface::Surface::attach`]. Cloning it is
    /// what keeps the core alive while the GLArea still holds a render
    /// context over it — mpv requires the context to be freed first, and the
    /// `Arc` is what enforces that ordering.
    pub fn handle(&self) -> Arc<Mpv> {
        self.mpv.clone()
    }

    /// Load the bundled uosc into this core if it isn't already. Returns
    /// whether this call did the loading.
    ///
    /// Safe to call ahead of a message for it: `load-script` creates the
    /// script's client before returning, so `script-message-to uosc` finds
    /// its target, and the message waits in that client's queue until the
    /// script's main chunk has registered its handlers. A menu opened before
    /// uosc has seen `osd-dimensions` is laid out at its placeholder size and
    /// re-laid out when the size arrives (`Menu:on_display`).
    pub fn ensure_ui(&self) -> bool {
        use std::sync::atomic::Ordering;
        let Some(path) = &self.ui_script else { return false };
        if self.ui_loaded.swap(true, Ordering::AcqRel) {
            return false;
        }
        let loaded = self.run_node(&[
            Value::String("load-script".into()),
            Value::String(path.to_string_lossy().into_owned()),
        ]);
        match loaded {
            Ok(()) => {
                crate::debug_log_line("mpv: uosc loaded on first use");
                true
            }
            Err(e) => {
                crate::debug_log_line(&format!("mpv: loading uosc failed: {e}"));
                false
            }
        }
    }

    /// Run one JSON command array, exactly as the IPC socket did.
    ///
    /// The `{"command": [...]}` envelope is accepted as well as the bare
    /// array, because that is the shape the supervisor already queues.
    pub fn command(&self, cmd: Value) -> Result<(), String> {
        let cmd = match cmd {
            Value::Object(mut o) => o.remove("command").unwrap_or(Value::Null),
            other => other,
        };
        let Some(args) = cmd.as_array() else {
            return Err("mpv command must be an array".into());
        };
        let name = args.first().and_then(|v| v.as_str()).unwrap_or("");

        // Anything addressed to uosc is the moment it's first needed.
        let target = args.get(1).and_then(|v| v.as_str()).unwrap_or("");
        if (name == "script-message-to" && target == "uosc")
            || (name == "script-binding" && target.starts_with("uosc/"))
        {
            self.ensure_ui();
        }

        // Two commands that only ever existed in the IPC layer, not in mpv:
        // `mpv_command_node` has never heard of them, and passing them on
        // would fail every property observation in the supervisor.
        match name {
            "observe_property" | "observe_property_string" => {
                let id = args.get(1).and_then(|v| v.as_u64()).ok_or("observe_property: bad id")?;
                let prop = args.get(2).and_then(|v| v.as_str()).ok_or("observe_property: bad name")?;
                // NODE unless the caller explicitly asked for a string, so
                // `track-list`, `chapter-list` and `mouse-pos` arrive whole
                // rather than as mpv's flattened string rendering.
                let format = if name.ends_with("_string") {
                    libmpv2_sys::mpv_format_MPV_FORMAT_STRING
                } else {
                    libmpv2_sys::mpv_format_MPV_FORMAT_NODE
                };
                let cname = CString::new(prop).map_err(|e| e.to_string())?;
                let err = unsafe {
                    libmpv2_sys::mpv_observe_property(
                        self.mpv.ctx.as_ptr(),
                        id,
                        cname.as_ptr(),
                        format,
                    )
                };
                return check(err);
            }
            // Nor is the IPC server's `set_property` a command: the socket
            // implemented it with `mpv_set_property`, and the frontend, MPRIS
            // and track selection all still speak it. Passed on as a command
            // it got "Command 'set_property' not found" from the core —
            // quietly, for every volume, mute, speed, subtitle-delay and
            // audio/subtitle-track change made from the app since the move
            // off the socket.
            "set_property" => {
                let prop = args.get(1).and_then(|v| v.as_str()).ok_or("set_property: bad name")?;
                let value = args.get(2).cloned().unwrap_or(Value::Null);
                let cname = CString::new(prop).map_err(|e| e.to_string())?;
                let mut arena = Arena::default();
                let mut node = arena.node(&value);
                let mut err = unsafe {
                    libmpv2_sys::mpv_set_property(
                        self.mpv.ctx.as_ptr(),
                        cname.as_ptr(),
                        libmpv2_sys::mpv_format_MPV_FORMAT_NODE,
                        &mut node as *mut libmpv2_sys::mpv_node as *mut std::ffi::c_void,
                    )
                };
                // mpv 0.37 (Ubuntu 24.04) answers a node of the wrong type for
                // some option-backed properties (`hwdec` from a bool) with
                // PROPERTY_ERROR instead of PROPERTY_FORMAT; retrying a
                // non-text value as text is harmless when the error was real.
                let mistyped = err == libmpv2_sys::mpv_error_MPV_ERROR_PROPERTY_FORMAT
                    || (err == libmpv2_sys::mpv_error_MPV_ERROR_PROPERTY_ERROR
                        && !value.is_string());
                if mistyped {
                    // A node of a type the property will not take (mpv converts
                    // the obvious cases itself). Text goes through the option
                    // parser, which accepts anything the command line would.
                    let text = match &value {
                        Value::String(s) => s.clone(),
                        Value::Bool(b) => (if *b { "yes" } else { "no" }).to_string(),
                        other => other.to_string(),
                    };
                    let ctext = CString::new(text).map_err(|e| e.to_string())?;
                    let mut p = ctext.as_ptr() as *mut c_char;
                    err = unsafe {
                        libmpv2_sys::mpv_set_property(
                            self.mpv.ctx.as_ptr(),
                            cname.as_ptr(),
                            libmpv2_sys::mpv_format_MPV_FORMAT_STRING,
                            &mut p as *mut *mut c_char as *mut std::ffi::c_void,
                        )
                    };
                }
                return check(err);
            }
            "unobserve_property" => {
                let id = args.get(1).and_then(|v| v.as_u64()).ok_or("unobserve_property: bad id")?;
                let err =
                    unsafe { libmpv2_sys::mpv_unobserve_property(self.mpv.ctx.as_ptr(), id) };
                // This one returns the number of properties it removed, which
                // is a success, not an error code.
                return if err < 0 { check(err) } else { Ok(()) };
            }
            _ => {}
        }

        // Everything else goes through as a node array rather than as strings,
        // so `["seek", 12.5, "absolute"]` and `["set_property", "aid", 2]`
        // keep their types instead of being re-parsed out of decimal text.
        self.run_node(args)
    }

    /// One property as mpv formats it for display (`video-params/w`,
    /// `video-codec`, …), or `None` when it isn't available right now — which
    /// for most of them means "not until the file is open".
    pub fn get_string(&self, name: &str) -> Option<String> {
        let c = std::ffi::CString::new(name).ok()?;
        // SAFETY: the handle outlives the call (we hold the Arc), and the
        // returned string is mpv's to free, which happens before returning.
        unsafe {
            let raw = libmpv2_sys::mpv_get_property_string(self.mpv.ctx.as_ptr(), c.as_ptr());
            if raw.is_null() {
                return None;
            }
            let out = std::ffi::CStr::from_ptr(raw).to_string_lossy().into_owned();
            libmpv2_sys::mpv_free(raw as *mut std::ffi::c_void);
            Some(out)
        }
    }

    /// A number, or `None` when mpv has none to give right now.
    pub fn get_f64(&self, name: &str) -> Option<f64> {
        self.mpv.get_property::<f64>(name).ok().filter(|v| v.is_finite())
    }

    /// A flag; one mpv doesn't have right now reads as off.
    pub fn get_flag(&self, name: &str) -> bool {
        self.mpv.get_property::<bool>(name).unwrap_or(false)
    }

    /// A structured property (`track-list`, `demuxer-cache-state`) as JSON,
    /// null when it isn't available.
    pub fn get_node(&self, name: &str) -> Value {
        let Ok(cname) = CString::new(name) else { return Value::Null };
        let mut node = empty_node();
        // SAFETY: the handle outlives the call, mpv fills the node, and its
        // contents are freed here once converted.
        unsafe {
            let err = libmpv2_sys::mpv_get_property(
                self.mpv.ctx.as_ptr(),
                cname.as_ptr(),
                libmpv2_sys::mpv_format_MPV_FORMAT_NODE,
                &mut node as *mut libmpv2_sys::mpv_node as *mut c_void,
            );
            if err < 0 {
                return Value::Null;
            }
            let value = node_to_json(&node);
            libmpv2_sys::mpv_free_node_contents(&mut node);
            value
        }
    }

    /// `mpv_command_node` on a JSON array, types kept.
    fn run_node(&self, args: &[Value]) -> Result<(), String> {
        let cmd = Value::Array(args.to_vec());
        let mut arena = Arena::default();
        let mut node = arena.node(&cmd);
        let mut result = empty_node();
        let err = unsafe {
            libmpv2_sys::mpv_command_node(self.mpv.ctx.as_ptr(), &mut node, &mut result)
        };
        unsafe { libmpv2_sys::mpv_free_node_contents(&mut result) };
        check(err)
    }
}

fn check(err: i32) -> Result<(), String> {
    if err < 0 {
        Err(libmpv2_sys::mpv_error_str(err).to_string())
    } else {
        Ok(())
    }
}

// -------------------------------------------------------------- event thread

/// Drain mpv's event queue for the life of the core.
///
/// The one-second timeout is not a poll: it is how the thread notices that the
/// receiver has been dropped (the supervisor finished) even though mpv itself
/// has nothing to say, so a session that ends without a shutdown still lets go
/// of its `Arc` and lets the handle be destroyed.
fn pump_events(mpv: Arc<Mpv>, tx: mpsc::UnboundedSender<Value>) {
    let ctx = mpv.ctx.as_ptr();
    loop {
        // SAFETY: this is the only thread that ever calls `mpv_wait_event` on
        // this handle, which is the API's sole threading restriction, and the
        // `Arc` we hold keeps the handle alive across the call.
        let ev = unsafe { libmpv2_sys::mpv_wait_event(ctx, 1.0) };
        if ev.is_null() {
            continue;
        }
        let id = unsafe { (*ev).event_id };
        if id == libmpv2_sys::mpv_event_id_MPV_EVENT_NONE {
            // Timed out with nothing queued. Only worth noticing if the far
            // end has gone away.
            if tx.is_closed() {
                break;
            }
            continue;
        }
        // `mpv_event_to_node` is what mpv's own IPC server calls before it
        // serialises, so what comes out here is the message the socket used to
        // carry — "event", "name"/"data" for a property change, "args" for a
        // client-message, "reason" for end-file — and not an approximation of
        // it. The node borrows from the event, so it has to be converted
        // before the next `mpv_wait_event`; it is, immediately below.
        let mut node = empty_node();
        let msg = unsafe {
            let err = libmpv2_sys::mpv_event_to_node(&mut node, ev);
            let v = if err < 0 {
                Value::Null
            } else {
                node_to_json(&node)
            };
            libmpv2_sys::mpv_free_node_contents(&mut node);
            v
        };
        let shutdown = id == libmpv2_sys::mpv_event_id_MPV_EVENT_SHUTDOWN;
        if !msg.is_null() && tx.send(msg).is_err() {
            break;
        }
        if shutdown {
            // The core is gone; nothing further will ever arrive. Dropping
            // `tx` here is what closes the supervisor's receiver, which is
            // what the process exit used to do.
            break;
        }
    }
    crate::debug_log_line("mpv: event thread finished");
    drop(mpv);
}

// -------------------------------------------------------- node <-> JSON

fn empty_node() -> libmpv2_sys::mpv_node {
    libmpv2_sys::mpv_node {
        u: libmpv2_sys::mpv_node__bindgen_ty_1 { int64: 0 },
        format: libmpv2_sys::mpv_format_MPV_FORMAT_NONE,
    }
}

unsafe fn cstr(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

/// mpv's own JSON writer, in Rust. Byte arrays have no JSON spelling and mpv
/// writes them as null; nothing we observe is one.
fn node_to_json(node: &libmpv2_sys::mpv_node) -> Value {
    unsafe {
        match node.format {
            libmpv2_sys::mpv_format_MPV_FORMAT_STRING => Value::String(cstr(node.u.string)),
            libmpv2_sys::mpv_format_MPV_FORMAT_FLAG => Value::Bool(node.u.flag != 0),
            libmpv2_sys::mpv_format_MPV_FORMAT_INT64 => Value::from(node.u.int64),
            libmpv2_sys::mpv_format_MPV_FORMAT_DOUBLE => {
                // JSON has no NaN or infinity; mpv's writer emits null too.
                serde_json::Number::from_f64(node.u.double_)
                    .map(Value::Number)
                    .unwrap_or(Value::Null)
            }
            libmpv2_sys::mpv_format_MPV_FORMAT_NODE_ARRAY => {
                let list = node.u.list;
                if list.is_null() {
                    return Value::Array(Vec::new());
                }
                let n = (*list).num.max(0) as usize;
                let mut out = Vec::with_capacity(n);
                for i in 0..n {
                    out.push(node_to_json(&*(*list).values.add(i)));
                }
                Value::Array(out)
            }
            libmpv2_sys::mpv_format_MPV_FORMAT_NODE_MAP => {
                let list = node.u.list;
                if list.is_null() {
                    return Value::Object(Map::new());
                }
                let n = (*list).num.max(0) as usize;
                let mut out = Map::with_capacity(n);
                for i in 0..n {
                    let key = if (*list).keys.is_null() {
                        i.to_string()
                    } else {
                        cstr(*(*list).keys.add(i))
                    };
                    out.insert(key, node_to_json(&*(*list).values.add(i)));
                }
                Value::Object(out)
            }
            _ => Value::Null,
        }
    }
}

/// Owns everything an `mpv_node` tree points at for the length of one call.
///
/// mpv reads the tree during `mpv_command_node` and copies out whatever it
/// keeps, so this only has to outlive the call — but every pointer in it has
/// to stay valid *for* the call, which is why the strings and the child arrays
/// are boxed rather than left in a `Vec` that can reallocate mid-build.
#[derive(Default)]
struct Arena {
    strings: Vec<CString>,
    values: Vec<Box<[libmpv2_sys::mpv_node]>>,
    keys: Vec<Box<[*mut c_char]>>,
    lists: Vec<Box<libmpv2_sys::mpv_node_list>>,
}

impl Arena {
    fn cstring(&mut self, s: &str) -> *mut c_char {
        // A NUL inside a command argument can't be passed to mpv at all;
        // truncating at it is what the C API would do anyway.
        let c = CString::new(s).unwrap_or_else(|e| {
            let bytes = e.into_vec();
            let end = bytes.iter().position(|b| *b == 0).unwrap_or(bytes.len());
            CString::new(&bytes[..end]).unwrap_or_default()
        });
        let p = c.as_ptr() as *mut c_char;
        self.strings.push(c);
        p
    }

    fn node(&mut self, v: &Value) -> libmpv2_sys::mpv_node {
        match v {
            Value::Null => empty_node(),
            Value::Bool(b) => libmpv2_sys::mpv_node {
                u: libmpv2_sys::mpv_node__bindgen_ty_1 { flag: *b as i32 },
                format: libmpv2_sys::mpv_format_MPV_FORMAT_FLAG,
            },
            Value::Number(n) => {
                if let Some(i) = n.as_i64() {
                    libmpv2_sys::mpv_node {
                        u: libmpv2_sys::mpv_node__bindgen_ty_1 { int64: i },
                        format: libmpv2_sys::mpv_format_MPV_FORMAT_INT64,
                    }
                } else {
                    libmpv2_sys::mpv_node {
                        u: libmpv2_sys::mpv_node__bindgen_ty_1 {
                            double_: n.as_f64().unwrap_or(0.0),
                        },
                        format: libmpv2_sys::mpv_format_MPV_FORMAT_DOUBLE,
                    }
                }
            }
            Value::String(s) => {
                let p = self.cstring(s);
                libmpv2_sys::mpv_node {
                    u: libmpv2_sys::mpv_node__bindgen_ty_1 { string: p },
                    format: libmpv2_sys::mpv_format_MPV_FORMAT_STRING,
                }
            }
            Value::Array(items) => {
                let values: Vec<_> = items.iter().map(|i| self.node(i)).collect();
                let list = self.list(values, None);
                libmpv2_sys::mpv_node {
                    u: libmpv2_sys::mpv_node__bindgen_ty_1 { list },
                    format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_ARRAY,
                }
            }
            Value::Object(map) => {
                let mut values = Vec::with_capacity(map.len());
                let mut keys = Vec::with_capacity(map.len());
                for (k, val) in map {
                    keys.push(self.cstring(k));
                    values.push(self.node(val));
                }
                let list = self.list(values, Some(keys));
                libmpv2_sys::mpv_node {
                    u: libmpv2_sys::mpv_node__bindgen_ty_1 { list },
                    format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_MAP,
                }
            }
        }
    }

    fn list(
        &mut self,
        values: Vec<libmpv2_sys::mpv_node>,
        keys: Option<Vec<*mut c_char>>,
    ) -> *mut libmpv2_sys::mpv_node_list {
        let num = values.len() as i32;
        let mut values = values.into_boxed_slice();
        let values_ptr = values.as_mut_ptr();
        self.values.push(values);
        let keys_ptr = match keys {
            Some(k) => {
                let mut k = k.into_boxed_slice();
                let p = k.as_mut_ptr();
                self.keys.push(k);
                p
            }
            None => std::ptr::null_mut(),
        };
        let mut list = Box::new(libmpv2_sys::mpv_node_list {
            num,
            values: values_ptr,
            keys: keys_ptr,
        });
        let p = list.as_mut() as *mut _;
        self.lists.push(list);
        p
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// A real mpv build always reports a version; this is what Settings and
    /// bug reports show now that there's no external binary to name instead.
    #[test]
    fn runtime_version_reports_something() {
        let v = runtime_version().expect("throwaway core should start");
        assert!(v.contains("mpv"), "unexpected version string: {v}");
    }

    /// Every dev box this runs on has at least one audio output — a node-typed
    /// property read straight off a throwaway core, no external binary.
    #[test]
    fn audio_devices_lists_at_least_one_output() {
        let devices = audio_devices();
        assert!(!devices.is_empty(), "no audio devices reported");
        assert!(devices.iter().all(|(name, desc)| !name.is_empty() && !desc.is_empty()));
    }

    /// The two conversions are each other's inverse for everything a command
    /// or an event can carry. Run together because a bug in either one is
    /// invisible from the other side: mpv would take a malformed tree without
    /// complaint and simply do the wrong thing.
    #[test]
    fn json_survives_the_round_trip_through_mpv_nodes() {
        for v in [
            json!(["seek", 12.5, "absolute"]),
            json!(["set_property", "aid", 2]),
            json!(["set_property", "pause", true]),
            json!(["loadfile", "http://example/x", "replace", { "start": "+30.0" }]),
            json!([]),
            json!({ "a": null, "b": [1, 2.5, false, "s"] }),
        ] {
            let mut arena = Arena::default();
            let node = arena.node(&v);
            assert_eq!(node_to_json(&node), v, "round trip failed for {v}");
        }
    }

    /// A JSON integer must not arrive as a double. mpv's `set_property` on a
    /// track id takes an integer choice, and 2.0 is not one of its values.
    #[test]
    fn integers_stay_integers() {
        let mut arena = Arena::default();
        let node = arena.node(&json!(2));
        assert_eq!(node.format, libmpv2_sys::mpv_format_MPV_FORMAT_INT64);
        let node = arena.node(&json!(2.5));
        assert_eq!(node.format, libmpv2_sys::mpv_format_MPV_FORMAT_DOUBLE);
    }

    /// The command path is the frontend's escape hatch, so it is reachable
    /// with whatever JavaScript sends.
    #[test]
    fn a_command_that_is_not_an_array_is_refused_not_panicked_on() {
        let (session, _rx) = Session::start(Options::default()).expect("mpv core");
        assert!(session.command(json!("quit")).is_err());
        assert!(session.command(json!({ "command": "quit" })).is_err());
        let _ = session.command(json!(["quit"]));
    }

    /// `set_property` is the IPC name the app still speaks. libmpv has no
    /// command of that name, so it has to be turned into a property write —
    /// and a JSON integer has to land on a float property (`sub-pos`), which
    /// is what the fullscreen bar sends.
    #[test]
    fn set_property_writes_the_property() {
        let opts = Options {
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Options::default()
        };
        let (session, mut rx) = Session::start(opts).expect("mpv core");
        session.command(json!(["observe_property", 7, "volume"])).expect("observe");
        session.command(json!(["observe_property", 8, "sub-pos"])).expect("observe");
        session.command(json!(["set_property", "volume", 37])).expect("set volume");
        session
            .command(json!(["set_property", "sub-pos", 93]))
            .expect("set sub-pos from an integer");
        assert!(session.command(json!(["set_property", "no-such-property", 1])).is_err());
        // Something to play, so events keep flowing until the stream closes.
        session
            .command(json!(["loadfile", "av://lavfi:testsrc=size=64x64:rate=25:duration=1"]))
            .expect("loadfile");
        let (mut volume, mut sub_pos) = (None, None);
        while let Some(msg) = rx.blocking_recv() {
            match msg.get("event").and_then(|v| v.as_str()) {
                Some("end-file") => {
                    let _ = session.command(json!(["quit"]));
                }
                Some("property-change") => match msg.get("name").and_then(|v| v.as_str()) {
                    Some("volume") => volume = msg.get("data").and_then(|v| v.as_f64()),
                    Some("sub-pos") => sub_pos = msg.get("data").and_then(|v| v.as_f64()),
                    _ => {}
                },
                _ => {}
            }
        }
        assert_eq!(volume, Some(37.0), "volume never arrived at the core");
        assert_eq!(sub_pos, Some(93.0), "sub-pos never arrived at the core");
    }

    /// End to end, with no window and no surface: the options apply, a file
    /// loads, the observations come back node-shaped, and the stream closes
    /// when mpv shuts down rather than leaving the reader hanging.
    #[test]
    fn a_session_plays_and_reports_in_ipc_shape() {
        let opts = Options {
            title: "round trip".into(),
            volume: 0.0,
            start: None,
            auth_header: None,
            user_agent: None,
            // No audio output in a test runner, and nothing to render into.
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Options::default()
        };
        let (session, mut rx) = Session::start(opts).expect("mpv core");
        for (id, prop) in [(1u64, "time-pos"), (4, "track-list"), (3, "duration")] {
            session
                .command(json!(["observe_property", id, prop]))
                .expect("observe");
        }
        // A synthetic source, so the test needs no media and no network.
        session
            .command(json!([
                "loadfile",
                "av://lavfi:testsrc=size=320x240:rate=25:duration=2"
            ]))
            .expect("loadfile");

        let mut saw_start = false;
        let mut saw_tracks = false;
        let mut saw_position = false;
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(20);
        while let Some(msg) = rx.blocking_recv() {
            match msg.get("event").and_then(|v| v.as_str()) {
                Some("start-file") => saw_start = true,
                Some("property-change") => match msg.get("name").and_then(|v| v.as_str()) {
                    // Node-typed: the shape libmpv2's safe API cannot produce.
                    Some("track-list") => {
                        if let Some(list) = msg.get("data").and_then(|v| v.as_array()) {
                            saw_tracks |= list
                                .iter()
                                .any(|t| t.get("type").and_then(|v| v.as_str()) == Some("video"));
                        }
                    }
                    Some("time-pos") => {
                        saw_position |= msg.get("data").and_then(|v| v.as_f64()).is_some()
                    }
                    _ => {}
                },
                Some("end-file") => {
                    // `keep-open=no` plus libmpv's idle mode: the core stays up
                    // after the file, so shutdown has to be asked for.
                    let _ = session.command(json!(["quit"]));
                }
                _ => {}
            }
            if std::time::Instant::now() > deadline {
                let _ = session.command(json!(["quit"]));
            }
        }
        // The receiver closing *is* the "mpv exited" signal Phase 3 replaces
        // `child.wait()` with, so reaching here at all is half the assertion.
        assert!(saw_start, "no start-file event");
        assert!(saw_tracks, "track-list never arrived as a node array");
        assert!(saw_position, "time-pos never arrived");
    }
    /// Every option in [`Session::start`] read back off a live core.
    ///
    /// Worth the length because every failure in here is silent. mpv accepts
    /// an option name it does not have and does nothing with it, so the whole
    /// class of bug — no uosc, no hardware decode, no `Authorization` header
    /// and a 400 from Jellyfin — looks from the outside like "video didn't
    /// work". `http-header-fields` in particular was written as the command
    /// line wrote it, `-append`, which is accepted here and has no effect.
    #[test]
    fn every_option_reaches_the_core() {
        let opts = Options {
            title: "A Title".into(),
            volume: 42.0,
            start: Some(30.0),
            reach_back: 0.0,
            // Full of commas, which is the point: `http-header-fields` is a
            // list option and a plain assignment would split this into
            // malformed continuation lines.
            auth_header: Some("MediaBrowser Token=\"abc\", Device=\"Linux\"".into()),
            user_agent: Some("VLC/3.0.20 LibVLC/3.0.20".into()),
            prefs: vec![
                "--ao=null".into(),
                "--hwdec=vaapi,nvdec".into(),
                "--sub-font-size=44".into(),
            ],
            paused: false,
            muted: false,
        };
        let (session, _rx) = Session::start(opts).expect("mpv core");
        let read = |name: &str| -> String {
            session
                .mpv
                .get_property(name)
                .unwrap_or_else(|e| panic!("{name}: {e}"))
        };
        for (name, want) in [
            // Without this the render context cannot be created at all.
            ("vo", "libmpv"),
            ("terminal", "no"),
            ("keep-open", "no"),
            ("ytdl", "no"),
            ("cache", "yes"),
            ("demuxer-max-bytes", "157286400"),
            ("demuxer-hysteresis-secs", "30.000000"),
            ("pipewire-buffer", "100"),
            ("load-stats-overlay", "no"),
            ("load-console", "no"),
            ("load-select", "no"),
            ("force-media-title", "A Title"),
            ("start", "+30"),
            // From `prefs`, i.e. the Settings page.
            ("hwdec", "vaapi,nvdec"),
            ("ao", "null"),
            ("sub-font-size", "44.000000"),
            ("volume", "42.000000"),
            ("pause", "no"),
            ("mute", "no"),
            (
                "http-header-fields",
                "Authorization: MediaBrowser Token=\"abc\", Device=\"Linux\"",
            ),
        ] {
            // The `load-*` switches for mpv's built-in scripts arrived over
            // several releases (Ubuntu 24.04's 0.37 has no `load-console` or
            // `load-select`); an mpv without the option has no such script to
            // keep from loading, so "property not found" passes for those.
            if name.starts_with("load-") {
                match session.mpv.get_property::<String>(name) {
                    Ok(got) => assert_eq!(got, want, "option {name}"),
                    Err(libmpv2::Error::Raw(e))
                        if e == libmpv2_sys::mpv_error_MPV_ERROR_PROPERTY_NOT_FOUND => {}
                    Err(e) => panic!("{name}: {e}"),
                }
                continue;
            }
            assert_eq!(read(name), want, "option {name}");
        }
        // The config dir is the machine's, so only its consequences are fixed:
        // whichever branch ran, mpv must not be reading the command line
        // player's configuration, and the on-screen UI must be exactly one of
        // ours or mpv's, never both.
        let config = read("config");
        if config == "yes" {
            assert!(!read("config-dir").is_empty(), "config=yes with no dir");
            assert_eq!(read("osc"), "no", "uosc and mpv's OSC would both draw");
            // Off by default under libmpv, and init-only: without it the
            // bundled input.conf loads into a player that ignores bindings.
            assert_eq!(read("input-default-bindings"), "yes");
            // uosc waits for `ensure_ui` rather than loading with the core.
            assert_eq!(read("load-scripts"), "no");
            assert_eq!(read("user-agent"), "VLC/3.0.20 LibVLC/3.0.20");
        }
        let _ = session.command(json!(["quit"]));

        // A core that lines up behind the one playing: still, silent, and
        // opened on the frame rather than to the nearest tenth of a second.
        let (session, _rx) = Session::start(Options {
            start: Some(612.3456),
            reach_back: 6.5,
            paused: true,
            muted: true,
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Options::default()
        })
        .expect("mpv core");
        assert_eq!(session.get_string("start").as_deref(), Some("+612.346"));
        assert_eq!(session.get_f64("hr-seek-demuxer-offset"), Some(6.5));
        assert!(session.get_flag("pause"));
        assert!(session.get_flag("mute"));
        let _ = session.command(json!(["quit"]));
    }

    #[test]
    fn numbers_flags_and_structures_are_read_typed_and_absent_ones_are_not_errors() {
        let (session, _rx) = quiet_session();
        session.command(json!(["set_property", "volume", 12.5])).unwrap();
        assert_eq!(session.get_f64("volume"), Some(12.5));
        assert_eq!(session.get_f64("time-pos"), None, "nothing is open");
        assert_eq!(session.get_f64("bad\u{0}name"), None);
        assert!(session.get_flag("idle-active") || session.get_flag("core-idle"));
        assert!(!session.get_flag("no-such-property"));
        assert_eq!(session.get_node("track-list"), json!([]));
        assert_eq!(session.get_node("no-such-property"), Value::Null);
        assert_eq!(session.get_node("bad\u{0}name"), Value::Null);
        let _ = session.command(json!(["quit"]));
    }

    /// uosc loads on first use and only once, and a message sent to it in
    /// the same breath as the load finds its target rather than failing with
    /// "can't find script". Skipped where there is no bundled config dir.
    #[test]
    fn uosc_loads_on_first_use() {
        let (session, _rx) = Session::start(Options {
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Default::default()
        })
        .expect("mpv core");
        if session.ui_script.is_none() {
            eprintln!("no bundled uosc here (set AQUARIUM_MPV_CONFIG); skipping");
            return;
        }
        // Straight to the core, bypassing `command`'s own `ensure_ui`: no uosc
        // client may exist yet.
        let direct = session.run_node(&[json!("script-message-to"), json!("uosc"), json!("noop")]);
        assert!(direct.is_err(), "uosc loaded with the core");
        session
            .command(json!(["script-message-to", "uosc", "update-menu", "{}"]))
            .expect("message to a uosc loaded on demand");
        assert!(!session.ensure_ui(), "loaded twice");
        let _ = session.command(json!(["quit"]));
    }

    // ------------------------------------------------------------------
    // Headless tests added with the test suite. The ones that start a core
    // use `vo=null`/`ao=null`, like the tests above.

    fn temp_dir(tag: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("aquarium-mpv-{tag}-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn quiet_session() -> (Session, mpsc::UnboundedReceiver<Value>) {
        Session::start(Options {
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Options::default()
        })
        .expect("mpv core")
    }

    #[test]
    fn the_config_dir_from_the_environment_wins_when_it_exists() {
        let dir = temp_dir("cfg-env");
        let exe = dir.join("bin/aquarium");
        assert_eq!(
            config_dir_from(Some(dir.to_string_lossy().into_owned()), Some(exe)),
            Some(dir.clone())
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// The package installs the config at /usr/share/aquarium/mpv next to
    /// /usr/bin/aquarium; an `AQUARIUM_MPV_CONFIG` that is not a folder is
    /// ignored rather than handed to mpv.
    #[test]
    fn the_packaged_config_dir_is_found_beside_the_executable() {
        let base = temp_dir("cfg-pkg");
        std::fs::create_dir_all(base.join("bin")).unwrap();
        std::fs::create_dir_all(base.join("share/aquarium/mpv")).unwrap();
        let exe = base.join("bin/aquarium");
        let not_a_dir = base.join("missing").to_string_lossy().into_owned();
        assert_eq!(
            config_dir_from(Some(not_a_dir), Some(exe.clone())),
            Some(base.join("share/aquarium/mpv").canonicalize().unwrap())
        );
        assert_eq!(config_dir_from(None, Some(exe)), base.join("share/aquarium/mpv").canonicalize().ok());
        std::fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn sync_clips_are_found_installed_or_in_the_repository_and_only_for_known_rates() {
        let base = temp_dir("sync-clip");
        std::fs::create_dir_all(base.join("bin")).unwrap();
        std::fs::create_dir_all(base.join("share/aquarium/sync")).unwrap();
        std::fs::write(base.join("share/aquarium/sync/SyncTest-24.mov"), b"x").unwrap();
        let exe = base.join("bin/aquarium");
        assert_eq!(
            sync_clip_from(24, Some(exe.clone()), None),
            base.join("share/aquarium/sync/SyncTest-24.mov").canonicalize().ok()
        );
        assert_eq!(sync_clip_from(25, Some(exe.clone()), None), None);
        assert_eq!(sync_clip_from(23, Some(exe), None), None);
        // A build from the repository uses the Apple app's clips.
        let here = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        assert!(sync_clip_from(60, None, Some(here)).is_some());
        std::fs::remove_dir_all(&base).unwrap();
    }

    #[test]
    fn no_config_dir_means_none() {
        let base = temp_dir("cfg-none");
        assert_eq!(config_dir_from(None, Some(base.join("bin/aquarium"))), None);
        assert_eq!(config_dir_from(None, None), None);
        std::fs::remove_dir_all(&base).unwrap();
    }

    /// The log records the access token, so it is off unless asked for
    /// (regression: f1e01de mpv's log is off unless AQUARIUM_MPV_LOG is set).
    #[test]
    fn the_mpv_log_is_off_without_the_opt_in() {
        if std::env::var_os("AQUARIUM_MPV_LOG").is_some() {
            eprintln!("AQUARIUM_MPV_LOG is set for this run; skipping");
            return;
        }
        assert_eq!(mpv_log_path(), None);
    }

    #[test]
    fn a_new_log_keeps_only_the_five_newest() {
        let dir = temp_dir("logs");
        for i in 0..7u64 {
            let p = dir.join(format!("old-{i}.log"));
            std::fs::write(&p, b"x").unwrap();
            std::fs::File::options()
                .write(true)
                .open(&p)
                .unwrap()
                .set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_secs(1_000 + i))
                .unwrap();
        }
        std::fs::write(dir.join("notes.txt"), b"keep").unwrap();
        let path = new_log_in(&dir, 42).expect("a log path");
        assert_eq!(path, dir.join("mpv-42.log"));
        let mut left: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(
            left,
            vec!["notes.txt", "old-2.log", "old-3.log", "old-4.log", "old-5.log", "old-6.log"]
        );
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn new_log_in_makes_its_folder() {
        let base = temp_dir("logs-new");
        let dir = base.join("mpv-logs");
        assert_eq!(new_log_in(&dir, 7), Some(dir.join("mpv-7.log")));
        assert!(dir.is_dir());
        std::fs::remove_dir_all(&base).unwrap();
    }

    /// Sign-out and launch delete every log (regression: f1e01de old logs go
    /// at launch and sign-out).
    #[test]
    fn remove_logs_deletes_the_whole_folder() {
        let _s = crate::test_support::sandbox();
        let dir = crate::config::data_dir().join("mpv-logs");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("mpv-1.log"), b"Token=\"secret\"").unwrap();
        remove_logs();
        assert!(!dir.exists());
        // Nothing there is not an error.
        remove_logs();
    }

    #[test]
    fn audio_devices_need_a_name_and_fall_back_to_it_for_a_description() {
        let list = json!([
            { "name": "auto", "description": "Autoselect device" },
            { "name": "pipewire/alsa_output.hdmi", "description": "" },
            { "name": "pulse/x" },
            { "description": "no name" },
            "not a map",
        ]);
        assert_eq!(
            devices_from(&list),
            vec![
                ("auto".to_string(), "Autoselect device".to_string()),
                ("pipewire/alsa_output.hdmi".to_string(), "pipewire/alsa_output.hdmi".to_string()),
                ("pulse/x".to_string(), "pulse/x".to_string()),
            ]
        );
        assert!(devices_from(&json!(null)).is_empty());
        assert!(devices_from(&json!({ "name": "x" })).is_empty());
    }

    #[test]
    fn runtime_version_is_asked_once_and_kept() {
        assert_eq!(runtime_version(), runtime_version());
    }

    #[test]
    fn check_passes_counts_and_names_errors() {
        assert_eq!(check(0), Ok(()));
        assert_eq!(check(3), Ok(()));
        let e = check(libmpv2_sys::mpv_error_MPV_ERROR_PROPERTY_NOT_FOUND).unwrap_err();
        assert_eq!(e, libmpv2_sys::mpv_error_str(libmpv2_sys::mpv_error_MPV_ERROR_PROPERTY_NOT_FOUND));
        assert!(!e.is_empty());
    }

    /// mpv's own JSON writer has no NaN or infinity, and neither may ours:
    /// serde_json would otherwise have nothing to write.
    #[test]
    fn doubles_json_cannot_hold_become_null() {
        for d in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let node = libmpv2_sys::mpv_node {
                u: libmpv2_sys::mpv_node__bindgen_ty_1 { double_: d },
                format: libmpv2_sys::mpv_format_MPV_FORMAT_DOUBLE,
            };
            assert_eq!(node_to_json(&node), Value::Null);
        }
    }

    #[test]
    fn node_shapes_json_has_no_spelling_for() {
        // A flag is any non-zero int.
        let flag = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { flag: 2 },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_FLAG,
        };
        assert_eq!(node_to_json(&flag), json!(true));
        // Byte arrays and NONE are written as null, as mpv does.
        let bytes = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { int64: 0 },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_BYTE_ARRAY,
        };
        assert_eq!(node_to_json(&bytes), Value::Null);
        assert_eq!(node_to_json(&empty_node()), Value::Null);
        // A null string pointer reads as empty rather than crashing.
        let null_string = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { string: std::ptr::null_mut() },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_STRING,
        };
        assert_eq!(node_to_json(&null_string), json!(""));
    }

    #[test]
    fn null_or_odd_lists_read_as_empty_or_indexed() {
        let null_array = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { list: std::ptr::null_mut() },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_ARRAY,
        };
        assert_eq!(node_to_json(&null_array), json!([]));
        let null_map = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { list: std::ptr::null_mut() },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_MAP,
        };
        assert_eq!(node_to_json(&null_map), json!({}));

        // A map with no key array is keyed by position.
        let mut arena = Arena::default();
        let mut values = [arena.node(&json!(1)), arena.node(&json!("x"))];
        let mut list = libmpv2_sys::mpv_node_list {
            num: 2,
            values: values.as_mut_ptr(),
            keys: std::ptr::null_mut(),
        };
        let keyless = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { list: &mut list },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_MAP,
        };
        assert_eq!(node_to_json(&keyless), json!({ "0": 1, "1": "x" }));

        // A negative count is treated as none.
        let mut negative = libmpv2_sys::mpv_node_list {
            num: -3,
            values: values.as_mut_ptr(),
            keys: std::ptr::null_mut(),
        };
        let node = libmpv2_sys::mpv_node {
            u: libmpv2_sys::mpv_node__bindgen_ty_1 { list: &mut negative },
            format: libmpv2_sys::mpv_format_MPV_FORMAT_NODE_ARRAY,
        };
        assert_eq!(node_to_json(&node), json!([]));
    }

    /// A NUL can't cross the C API; the argument is cut there, as C would.
    #[test]
    fn a_nul_in_an_argument_truncates_it() {
        let mut arena = Arena::default();
        let node = arena.node(&json!("ab\u{0}cd"));
        assert_eq!(node_to_json(&node), json!("ab"));
        let node = arena.node(&json!({ "k\u{0}ey": "v" }));
        assert_eq!(node_to_json(&node), json!({ "k": "v" }));
    }

    /// Strings and child lists are boxed so no pointer moves while the tree
    /// is still being built; a large command exercises the growth.
    #[test]
    fn a_large_tree_keeps_every_pointer_valid() {
        let items: Vec<Value> = (0..500)
            .map(|i| json!({ "name": format!("item-{i}"), "list": [i, format!("s{i}"), [true, null]] }))
            .collect();
        let v = Value::Array(items);
        let mut arena = Arena::default();
        let node = arena.node(&v);
        assert_eq!(node_to_json(&node), v);
    }

    #[test]
    fn the_handle_is_the_same_core() {
        let (session, _rx) = quiet_session();
        assert!(Arc::ptr_eq(&session.handle(), &session.handle()));
        let _ = session.command(json!(["quit"]));
    }

    /// The two IPC-only commands refuse malformed arguments with a message
    /// rather than passing them to mpv.
    #[test]
    fn ipc_only_commands_check_their_arguments() {
        let (session, _rx) = quiet_session();
        let err = |cmd: Value| session.command(cmd).unwrap_err();
        assert!(err(json!(["observe_property", "x", "volume"])).contains("bad id"));
        assert!(err(json!(["observe_property", 1])).contains("bad name"));
        assert!(err(json!(["observe_property_string", 1, 5])).contains("bad name"));
        assert!(err(json!(["set_property"])).contains("set_property: bad name"));
        assert!(err(json!(["set_property", 3, 1])).contains("set_property: bad name"));
        assert!(err(json!(["unobserve_property", "x"])).contains("bad id"));
        // Removing an observation that doesn't exist removes nothing, which
        // is a success (the count, 0), not an error code.
        assert_eq!(session.command(json!(["unobserve_property", 99])), Ok(()));
        assert_eq!(session.command(json!(["observe_property_string", 5, "volume"])), Ok(()));
        assert_eq!(session.command(json!(["unobserve_property", 5])), Ok(()));
        // An unknown command is mpv's error, not a panic.
        assert!(session.command(json!(["no-such-command"])).is_err());
        let _ = session.command(json!(["quit"]));
    }

    /// The `{"command": [...]}` envelope the supervisor queues reaches the
    /// same `mpv_set_property` mapping (CLAUDE.md invariant).
    #[test]
    fn set_property_in_an_envelope_is_still_a_property_write() {
        let (session, _rx) = quiet_session();
        session
            .command(json!({ "command": ["set_property", "volume", 61] }))
            .expect("enveloped set_property");
        assert_eq!(session.mpv.get_property::<f64>("volume").unwrap(), 61.0);
        let _ = session.command(json!(["quit"]));
    }

    /// A value of a type the property won't take is retried as text through
    /// the option parser, booleans spelled the way mpv spells them.
    #[test]
    fn set_property_retries_a_mistyped_value_as_text() {
        let (session, _rx) = quiet_session();
        session.command(json!(["set_property", "hwdec", true])).expect("hwdec from a bool");
        assert_eq!(session.get_string("hwdec").as_deref(), Some("yes"));
        session.command(json!(["set_property", "loop-file", "inf"])).expect("loop-file from text");
        assert_eq!(session.get_string("loop-file").as_deref(), Some("inf"));
        session.command(json!(["set_property", "speed", 1.5])).expect("speed from a double");
        assert_eq!(session.mpv.get_property::<f64>("speed").unwrap(), 1.5);
        let _ = session.command(json!(["quit"]));
    }

    #[test]
    fn get_string_reads_display_strings_and_none_for_unknown_ones() {
        let (session, _rx) = quiet_session();
        assert!(session.get_string("mpv-version").is_some_and(|v| v.contains("mpv")));
        assert_eq!(session.get_string("no-such-property"), None);
        assert_eq!(session.get_string("bad\u{0}name"), None);
        let _ = session.command(json!(["quit"]));
    }

    /// mpv checks certificates and only then gets the token (regression:
    /// f1e01de mpv now verifies HTTPS certificates).
    #[test]
    fn tls_is_verified_against_the_system_bundle() {
        let (session, _rx) = quiet_session();
        assert_eq!(session.get_string("tls-verify").as_deref(), Some("yes"));
        let bundle = "/etc/ssl/certs/ca-certificates.crt";
        if std::path::Path::new(bundle).exists() {
            assert_eq!(session.get_string("tls-ca-file").as_deref(), Some(bundle));
        }
        let _ = session.command(json!(["quit"]));
    }

    #[test]
    fn a_session_without_a_bundled_ui_never_loads_one() {
        let (session, _rx) = quiet_session();
        if session.ui_script.is_some() {
            eprintln!("bundled uosc present; covered by uosc_loads_on_first_use");
        } else {
            assert!(!session.ensure_ui());
            // Addressing uosc must not fail just because there is none to load.
            let _ = session.command(json!(["script-binding", "uosc/flash-pause-indicator"]));
            assert!(!session.ensure_ui());
        }
        let _ = session.command(json!(["quit"]));
    }

    /// The event thread's one-second wait is how it notices the supervisor
    /// has gone: it then lets go of its handle, so the core can be destroyed
    /// even without a shutdown event.
    #[test]
    fn the_event_thread_lets_go_once_the_receiver_is_dropped() {
        let (session, rx) = quiet_session();
        let handle = session.handle();
        drop(rx);
        let started = std::time::Instant::now();
        // session.mpv + `handle`; the event thread's own reference is gone.
        while Arc::strong_count(&handle) > 2 {
            assert!(
                started.elapsed() < std::time::Duration::from_secs(20),
                "event thread still holds the core"
            );
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
    }

    /// Volume is clamped to mpv's 0–130 and the start point is relative.
    #[test]
    fn options_are_clamped_and_formatted() {
        let (session, _rx) = Session::start(Options {
            volume: 400.0,
            start: Some(12.345),
            prefs: vec!["--ao=null".into(), "--vo=null".into(), "not-an-option".into()],
            ..Options::default()
        })
        .expect("mpv core");
        assert_eq!(session.mpv.get_property::<f64>("volume").unwrap(), 130.0);
        assert_eq!(session.get_string("start").as_deref(), Some("+12.3"));
        let _ = session.command(json!(["quit"]));
        let (session, _rx) = Session::start(Options {
            volume: -5.0,
            prefs: vec!["--ao=null".into(), "--vo=null".into()],
            ..Options::default()
        })
        .expect("mpv core");
        assert_eq!(session.mpv.get_property::<f64>("volume").unwrap(), 0.0);
        let _ = session.command(json!(["quit"]));
    }
}
