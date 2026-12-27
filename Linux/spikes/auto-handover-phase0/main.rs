//! Phase 0 spike for the native-Wayland migration.
//!
//! Answers, in one binary, the three questions WAYLAND-MIGRATION.md says have
//! to be answered before the architecture is settled:
//!
//!   1. does a GtkGLArea composite over a WebKitWebView inside a GtkOverlay on
//!      GTK3 + WebKitGTK 4.1?
//!   2. does mpv render into that GLArea through the render API on native
//!      Wayland (no GDK_BACKEND=x11, no XWayland)?
//!   3. does hwdec still resolve to VAAPI once mpv is handed our GL context?
//!
//! It also exercises the replacement for the X11 SHAPE trick: mpv renders into
//! an offscreen FBO at the *full* window height and we blit all but the bottom
//! `--clip` rows into the widget, so revealing the player bar cannot move the
//! picture.
//!
//! Usage: wl-spike <file-or-url> [--clip N] [--config-dir DIR]
mod egl;
mod gl;
mod render;
mod video_thread;
mod wl;

use glib::translate::ToGlibPtr;
use gtk::prelude::*;
use webkit2gtk::WebViewExt;
use libmpv2::render::{OpenGLInitParams, RenderContext, RenderParam, RenderParamApiType};
use libmpv2::Mpv;
use std::cell::RefCell;
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::atomic::{AtomicI32, AtomicU64, Ordering};
use std::sync::Arc;
use video_thread::{Cmd, Size};

/// CSS height of the app's bottom player bar, from embed.rs.
const BAR_HEIGHT_CSS: i32 = 72;

extern "C" {
    fn gdk_wayland_display_get_wl_display(display: *mut c_void) -> *mut c_void;
    fn gdk_x11_display_get_xdisplay(display: *mut c_void) -> *mut c_void;
    fn gdk_wayland_window_get_wl_surface(window: *mut c_void) -> *mut c_void;
}

/// An offscreen colour buffer sized to the *unclipped* window, so mpv's fit and
/// letterboxing never depend on how much of it we choose to show.
struct Offscreen {
    fbo: u32,
    tex: u32,
    w: i32,
    h: i32,
}

impl Offscreen {
    fn ensure(slot: &mut Option<Offscreen>, w: i32, h: i32) -> &mut Offscreen {
        if slot.as_ref().map(|o| (o.w, o.h)) != Some((w, h)) {
            if let Some(old) = slot.take() {
                old.destroy();
            }
            let g = gl::api();
            let (mut fbo, mut tex) = (0u32, 0u32);
            unsafe {
                (g.gen_textures)(1, &mut tex);
                (g.bind_texture)(gl::TEXTURE_2D, tex);
                (g.tex_image_2d)(
                    gl::TEXTURE_2D, 0, gl::RGBA8 as i32, w, h, 0,
                    gl::RGBA as i32, gl::UNSIGNED_BYTE, std::ptr::null(),
                );
                (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MIN_FILTER, gl::NEAREST);
                (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MAG_FILTER, gl::NEAREST);
                (g.bind_texture)(gl::TEXTURE_2D, 0);
                (g.gen_framebuffers)(1, &mut fbo);
                (g.bind_framebuffer)(gl::FRAMEBUFFER, fbo);
                (g.fb_texture_2d)(
                    gl::FRAMEBUFFER, gl::COLOR_ATTACHMENT0, gl::TEXTURE_2D, tex, 0,
                );
                let status = (g.check_fb_status)(gl::FRAMEBUFFER);
                if status != gl::FRAMEBUFFER_COMPLETE {
                    eprintln!("spike: offscreen FBO incomplete: 0x{status:x}");
                }
                (g.bind_framebuffer)(gl::FRAMEBUFFER, 0);
            }
            *slot = Some(Offscreen { fbo, tex, w, h });
        }
        slot.as_mut().unwrap()
    }

    fn destroy(self) {
        let g = gl::api();
        unsafe {
            (g.del_framebuffers)(1, &self.fbo);
            (g.del_textures)(1, &self.tex);
        }
    }
}

struct Video {
    mpv: &'static Mpv,
    render: RenderContext<'static>,
    off: Option<Offscreen>,
}

fn init_video(area: &gtk::GLArea, file: &str, config_dir: &str, backend: &str, at: &str) -> Video {
    if let Some(e) = area.error() {
        eprintln!("spike: GLArea failed to realize: {e}");
        std::process::exit(1);
    }
    let g = gl::api();
    let vendor = unsafe {
        let p = (g.get_string)(0x1F00);
        std::ffi::CStr::from_ptr(p as *const _).to_string_lossy().into_owned()
    };
    let renderer = unsafe {
        let p = (g.get_string)(0x1F01);
        std::ffi::CStr::from_ptr(p as *const _).to_string_lossy().into_owned()
    };
    println!("spike: GL vendor={vendor} renderer={renderer}");

    let mpv = create_mpv(config_dir, at);

    // Hardware decode interop only gets set up if mpv is handed the
    // display connection. Miss this and decoding drops to software
    // without saying so.
    let display = gdk::Display::default().unwrap();
    let dpy: *mut c_void =
        ToGlibPtr::<*mut gdk::ffi::GdkDisplay>::to_glib_none(&display).0 as *mut c_void;
    let native = if backend.contains("Wayland") {
        RenderParam::WaylandDisplay(unsafe { gdk_wayland_display_get_wl_display(dpy) })
    } else {
        RenderParam::X11Display(unsafe { gdk_x11_display_get_xdisplay(dpy) })
    };

    let mut render = mpv
        .create_render_context(vec![
            RenderParam::ApiType(RenderParamApiType::OpenGl),
            RenderParam::InitParams(OpenGLInitParams {
                get_proc_address: gl::mpv_get_proc_address,
                ctx: (),
            }),
            native,
        ])
        .expect("mpv render context");

    let weak: glib::SendWeakRef<gtk::GLArea> = area.downgrade().into();
    render.set_update_callback(move || {
        // Fires on mpv's render thread: it must not touch GL, only ask
        // the main loop for a frame.
        let weak = weak.clone();
        glib::idle_add_once(move || {
            if let Some(a) = weak.upgrade() {
                a.queue_render();
            }
        });
    });

    mpv.command("loadfile", &[file]).expect("loadfile");

    Video { mpv, render, off: None }
}

/// The libmpv core, configured the way the app configures it, with its event
/// queue drained on a thread of its own. Leaked: the spike never tears it down.
fn create_mpv(config_dir: &str, at: &str) -> &'static Mpv {
    let cfg = config_dir.to_string();
    let mpv = Mpv::with_initializer(|init| {
        init.set_property("terminal", "yes")?;
        // Verbose for the render module so the hwdec interop line
        // ("Using EGL dmabuf interop") shows up.
        init.set_property("msg-level", "all=info,libmpv_render=v")?;
        // No mpv-owned window exists any more; the render API is the vo.
        init.set_property("vo", "libmpv")?;
        init.set_property("hwdec", "vaapi,nvdec")?;
        init.set_property("keep-open", "no")?;
        init.set_property("ytdl", "no")?;
        if !at.is_empty() {
            // A fixed, paused frame, so two runs can be diffed pixel for pixel.
            init.set_property("start", at)?;
            init.set_property("pause", "yes")?;
        }
        if cfg.is_empty() {
            // libmpv reads no config at all unless told to; without this
            // the bundled uosc layout would silently not load.
            init.set_property("config", "no")?;
        } else {
            init.set_property("config", "yes")?;
            init.set_property("config-dir", cfg.as_str())?;
        }
        Ok(())
    })
    .expect("mpv create");
    let mpv: &'static Mpv = Box::leak(Box::new(mpv));
    std::thread::spawn(move || loop {
        match mpv.wait_event(1.0) {
            Some(Ok(libmpv2::events::Event::Shutdown)) => break,
            _ => {}
        }
    });
    mpv
}

/// Read the widget's own framebuffer back to disk. It is the only way to see
/// what mpv actually put on screen from a session that cannot take a
/// screenshot, and it makes the clip geometry checkable rather than eyeballed.
fn dump_widget(path: &str, w: i32, h: i32, fbo: u32) {
    let g = gl::api();
    let mut buf = vec![0u8; (w * h * 4) as usize];
    unsafe {
        (g.bind_framebuffer)(gl::READ_FRAMEBUFFER, fbo);
        (g.read_pixels)(0, 0, w, h, gl::RGBA, gl::UNSIGNED_BYTE, buf.as_mut_ptr() as *mut _);
        (g.bind_framebuffer)(gl::FRAMEBUFFER, fbo);
    }
    // GL hands back rows bottom-up; write them top-down so the file is viewable.
    let stride = (w * 4) as usize;
    let mut out = Vec::with_capacity(buf.len());
    for row in buf.chunks_exact(stride).rev() {
        out.extend_from_slice(row);
    }
    std::fs::write(path, &out).ok();
    println!("spike: dumped {w}x{h} RGBA to {path}");
}

static FRAMES: AtomicI32 = AtomicI32::new(0);

fn main() {
    let mut args = std::env::args().skip(1);
    let mut file = String::new();
    let mut clip_css = 0i32;
    let mut config_dir = String::new();
    let mut dump = String::new();
    let mut at = String::new();
    let mut dumpwin = String::new();
    let mut no_video = false;
    let mut plain = false;
    let mut no_mpv = false;
    let mut subsurface = false;
    let mut fullscreen = false;
    let mut sync_mode = false;
    let mut mute = false;
    let mut wiggle = false;
    let mut quit_after = 0u32;
    let mut twocore = TwoCore { on: false, b_file: String::new(), b_at: 20.0, lead: 0.01, free_now: false };
    while let Some(a) = args.next() {
        match a.as_str() {
            "--clip" => clip_css = args.next().unwrap_or_default().parse().unwrap_or(BAR_HEIGHT_CSS),
            "--config-dir" => config_dir = args.next().unwrap_or_default(),
            "--dump" => dump = args.next().unwrap_or_default(),
            "--at" => at = args.next().unwrap_or_default(),
            "--dumpwin" => dumpwin = args.next().unwrap_or_default(),
            "--no-video" => no_video = true,
            "--plain" => plain = true,
            "--no-mpv" => no_mpv = true,
            "--subsurface" => subsurface = true,
            "--twocore" => twocore.on = true,
            "--b-file" => twocore.b_file = args.next().unwrap_or_default(),
            "--b-at" => twocore.b_at = args.next().unwrap_or_default().parse().unwrap_or(20.0),
            "--lead" => twocore.lead = args.next().unwrap_or_default().parse().unwrap_or(0.01),
            "--free-now" => twocore.free_now = true,
            "--fullscreen" => fullscreen = true,
            "--sync" => sync_mode = true,
            "--mute" => mute = true,
            "--wiggle" => wiggle = true,
            "--quit-after" => quit_after = args.next().unwrap_or_default().parse().unwrap_or(0),
            other => file = other.to_string(),
        }
    }
    if file.is_empty() {
        eprintln!("usage: wl-spike <file-or-url> [--clip N] [--config-dir DIR]");
        std::process::exit(2);
    }

    let clip_arg = clip_css;
    gtk::init().expect("gtk init");
    // libmpv refuses to be created under a non-C LC_NUMERIC — mpv_create()
    // just returns NULL. The mpv *binary* does this for itself; in-process it
    // is ours to do, and it has to come after gtk_init, which sets the locale
    // from the environment.
    unsafe {
        libc::setlocale(libc::LC_NUMERIC, c"C".as_ptr());
    }

    let display = gdk::Display::default().expect("no display");
    let backend = display.type_().name().to_string();
    println!("spike: GDK backend = {backend}");

    let window = gtk::Window::new(gtk::WindowType::Toplevel);
    window.set_title("FellyJin Wayland spike");
    window.set_default_size(1280, 720);
    window.connect_delete_event(|_, _| {
        gtk::main_quit();
        glib::Propagation::Proceed
    });

    // The app's layout: a webview filling the window with the player bar drawn
    // in HTML at the bottom, and the video surface pinned over everything above
    // it. `get_child_position` is not bound in gtk-rs 0.18 (out-parameter), so
    // the same rectangle is expressed as halign/valign plus a size request,
    // which is all this app's geometry ever needs.
    let overlay = gtk::Overlay::new();
    if plain {
        // Same layout with a pure-GTK child, to tell "GLArea breaks the overlay"
        // apart from "GLArea breaks WebKitGTK specifically".
        let da = gtk::DrawingArea::new();
        da.connect_draw(|w, cr| {
            let (width, height) = (w.allocated_width() as f64, w.allocated_height() as f64);
            cr.set_source_rgb(0.23, 0.12, 0.36);
            let _ = cr.paint();
            cr.set_source_rgb(0.14, 0.07, 0.22);
            let mut x = -height;
            while x < width {
                cr.move_to(x, height);
                cr.line_to(x + height, 0.0);
                cr.line_to(x + height + 20.0, 0.0);
                cr.line_to(x + 20.0, height);
                cr.close_path();
                let _ = cr.fill();
                x += 40.0;
            }
            cr.set_source_rgb(0.086, 0.086, 0.122);
            cr.rectangle(0.0, height - 72.0, width, 72.0);
            let _ = cr.fill();
            cr.set_source_rgb(0.878, 0.141, 0.369);
            cr.arc(38.0, height - 36.0, 22.0, 0.0, std::f64::consts::PI * 2.0);
            let _ = cr.fill();
            glib::Propagation::Proceed
        });
        overlay.add(&da);
    } else {
        let webview = webkit2gtk::WebView::new();
        webview.load_html(PAGE, None);
        overlay.add(&webview);
    }

    if subsurface {
        run_subsurface(window, overlay, file, clip_arg, config_dir, at, fullscreen, sync_mode, mute, wiggle, quit_after, twocore);
        return;
    }

    let area = gtk::GLArea::new();
    area.set_auto_render(false);
    area.set_has_depth_buffer(false);
    area.set_has_stencil_buffer(false);
    area.set_halign(gtk::Align::Fill);
    area.set_valign(gtk::Align::Start);
    area.set_hexpand(true);
    if !no_video {
        overlay.add_overlay(&area);
    }
    window.add(&overlay);

    // Models the fullscreen case, which is the one the SHAPE trick exists for:
    // the video fills the window, and revealing the controls takes `--clip` CSS
    // px off the *widget* while mpv keeps rendering at the full height.
    // The overlay child's rectangle, the direct analogue of today's
    // `configure_window` on the X11 child. gtk-rs 0.18 does not bind
    // `get-child-position` (it has an out-parameter), so it is connected by
    // hand. Driving it from `size-allocate` + `set_size_request` instead queues
    // a resize from inside allocation, which GTK ignores.
    // The overlay child's rectangle, the analogue of today's `configure_window`
    // on the X11 child. `get-child-position` is not needed for it: halign/valign
    // plus a height request is enough, and the signal alone is not — GTK falls
    // back to the child's natural size (0 for a GLArea) on allocation passes
    // where it is not re-emitted. Setting the request from inside size-allocate
    // queues a resize during allocation, which GTK discards, hence the idle hop.
    {
        let area = area.clone();
        let clip = clip_arg;
        overlay.connect_size_allocate(move |_, alloc| {
            let want = (alloc.height() - clip).max(1);
            if area.height_request() != want {
                let area = area.clone();
                glib::idle_add_local_once(move || area.set_size_request(-1, want));
            }
        });
    }

    let video: Rc<RefCell<Option<Video>>> = Rc::new(RefCell::new(None));
    let want_dump = Rc::new(std::cell::Cell::new(false));
    let clip_css = Rc::new(clip_css);

    {
        let video = video.clone();
        let clip_css = clip_css.clone();
        let file = file.clone();
        let config_dir = config_dir.clone();
        let backend = backend.clone();
        let dump = dump.clone();
        let at = at.clone();
        let want_dump = want_dump.clone();
        area.connect_render(move |area, _ctx| {
            // GtkGLArea only creates its GdkGLContext in its own realize
            // handler, which runs *after* any handler we connect, so a
            // `connect_realize` that calls GL segfaults. The render signal is
            // the first place the context is guaranteed current.
            if no_mpv {
                // Leave the GL context alone entirely: the widget is present and
                // realized, but nothing draws into it.
                return glib::Propagation::Proceed;
            }
            let mut guard = video.borrow_mut();
            if guard.is_none() {
                *guard = Some(init_video(area, &file, &config_dir, &backend, &at));
            }
            let v = guard.as_mut().unwrap();
            let scale = area.scale_factor();
            let w = (area.allocated_width() * scale).max(1);
            let visible = (area.allocated_height() * scale).max(1);
            let clip = *clip_css * scale;
            let full = visible + clip;

            let g = gl::api();
            // GTK leaves an error pending on the first frame; mpv reads it back
            // as its own and warns. Drain it so mpv's diagnostics mean something.
            let mut drained = 0;
            loop {
                let e = unsafe { (g.get_error)() };
                if e == 0 || drained > 8 { break; }
                println!("spike: drained pre-existing GL error 0x{e:x}");
                drained += 1;
            }
            FRAMES.fetch_add(1, Ordering::Relaxed);
            let mut target = 0i32;
            unsafe { (g.get_integerv)(gl::DRAW_FRAMEBUFFER_BINDING, &mut target) };

            if clip == 0 {
                // Nothing to hide: render straight into the widget.
                let _ = v.render.render::<()>(target, w, visible, true);
            } else {
                let off = Offscreen::ensure(&mut v.off, w, full);
                let (fbo, ow, oh) = (off.fbo, off.w, off.h);
                let _ = v.render.render::<()>(fbo as i32, ow, oh, true);
                unsafe {
                    (g.bind_framebuffer)(gl::READ_FRAMEBUFFER, fbo);
                    (g.bind_framebuffer)(gl::DRAW_FRAMEBUFFER, target as u32);
                    // Keep the picture pinned: take the top `visible` rows of a
                    // full-height render rather than re-rendering smaller.
                    (g.blit_framebuffer)(
                        0, clip, w, full,
                        0, 0, w, visible,
                        gl::COLOR_BUFFER_BIT, gl::NEAREST as u32,
                    );
                    (g.bind_framebuffer)(gl::FRAMEBUFFER, target as u32);
                }
            }
            if want_dump.get() && !dump.is_empty() {
                want_dump.set(false);
                println!("spike: widget={}x{} scale={} clip_px={}", area.allocated_width(), area.allocated_height(), scale, clip);
                dump_widget(&dump, w, visible, target as u32);
            }
            glib::Propagation::Stop
        });
    }

    // Report what the decode path actually resolved to — the silent failure
    // mode this spike exists to catch.
    {
        let video = video.clone();
        let area_dbg = area.clone();
        glib::timeout_add_seconds_local(2, move || {
            if let Some(v) = video.borrow().as_ref() {
                let hw = v.mpv.get_property::<String>("hwdec-current").unwrap_or_default();
                let drops = v.mpv.get_property::<i64>("frame-drop-count").unwrap_or(-1);
                let pos = v.mpv.get_property::<f64>("time-pos").unwrap_or(-1.0);
                let a = area_dbg.allocation();
                println!(
                    "spike: hwdec-current={hw} time-pos={pos:.1} frame-drops={drops} \
                     alloc={}x{}+{}+{} visible={} frames={}",
                    a.width(), a.height(), a.x(), a.y(), area_dbg.is_visible(),
                    FRAMES.load(Ordering::Relaxed)
                );
            }
            glib::ControlFlow::Continue
        });
    }

    if !dump.is_empty() {
        let want_dump = want_dump.clone();
        let area = area.clone();
        glib::timeout_add_seconds_local(6, move || {
            want_dump.set(true);
            area.queue_render();
            glib::ControlFlow::Break
        });
    }

    // Render the whole widget tree into an image surface. It is not what the
    // compositor puts on screen, but it does say whether the webview is
    // painting at all underneath the video.
    if !dumpwin.is_empty() {
        let window2 = window.clone();
        let path = dumpwin.clone();
        glib::timeout_add_seconds_local(8, move || {
            let w = window2.allocated_width().max(1);
            let h = window2.allocated_height().max(1);
            let mut surface = gtk::cairo::ImageSurface::create(gtk::cairo::Format::ARgb32, w, h)
                .expect("cairo surface");
            {
                let cr = gtk::cairo::Context::new(&surface).expect("cairo ctx");
                window2.draw(&cr);
            }
            surface.flush();
            let stride = surface.stride() as usize;
            let data = surface.data().expect("surface data");
            let mut out = Vec::with_capacity((w * h * 4) as usize);
            for y in 0..h as usize {
                out.extend_from_slice(&data[y * stride..y * stride + (w as usize) * 4]);
            }
            drop(data);
            std::fs::write(&path, &out).ok();
            println!("spike: wrote window snapshot {w}x{h} BGRA to {path}");
            glib::ControlFlow::Break
        });
    }

    window.show_all();
    gtk::main();
}

/// Stands in for the app page: something with visible HTML above and below the
/// video rectangle, so it is obvious whether the GL surface composites over it.
const PAGE: &str = r#"
<html><body style="margin:0;background:#0e0e14;color:#eee;font:14px system-ui">
<div style="height:calc(100vh - 72px);display:flex;align-items:center;justify-content:center;
            background:repeating-linear-gradient(45deg,#3a1f5d,#3a1f5d 20px,#241238 20px,#241238 40px)">
  <div style="font-size:32px">WEBVIEW BEHIND VIDEO — should be hidden</div>
</div>
<div style="height:72px;background:#16161f;display:flex;align-items:center;padding:0 16px;gap:12px">
  <div style="width:44px;height:44px;border-radius:50%;background:#e0245e"></div>
  <div>PLAYER BAR — must stay visible below the video</div>
</div>
</body></html>
"#;

// ------------------------------------------------- two cores, one GL context
//
// AUTO-HANDOVER-PLAN.md Phase 0. Core A plays; ten seconds before `b_at` a
// second core B is started paused at `b_at` on the same video thread and GL
// context; when A's picture reaches `b_at`, B is let go and promoted.

struct TwoCore {
    on: bool,
    b_file: String,
    b_at: f64,
    lead: f64,
    free_now: bool,
}

fn proc_ticks() -> u64 {
    let s = std::fs::read_to_string("/proc/self/stat").unwrap_or_default();
    let rest = s.rsplit(')').next().unwrap_or("");
    let f: Vec<&str> = rest.split_whitespace().collect();
    f.get(11).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0)
        + f.get(12).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0)
}

fn hand_over(
    a: &'static Mpv,
    cmd: impl Fn(Cmd),
    b_file: String,
    config_dir: String,
    b_at: f64,
    lead: f64,
    mute: bool,
    free_now: bool,
) {
    use std::time::{Duration, Instant};
    let pos = |m: &Mpv| m.get_property::<f64>("time-pos").unwrap_or(-1.0);
    let s = |m: &Mpv, p: &str| m.get_property::<String>(p).unwrap_or_else(|_| "?".into());
    let cpu = |since: (u64, Instant)| {
        (proc_ticks() - since.0) as f64 / since.1.elapsed().as_secs_f64().max(0.001)
    };

    while pos(a) < 2.0 {
        std::thread::sleep(Duration::from_millis(50));
    }
    let alone = (proc_ticks(), Instant::now());
    while pos(a) < b_at - 10.0 {
        std::thread::sleep(Duration::from_millis(50));
    }
    println!("handover: A alone: process CPU {:.1}% | hwdec={} ao={}", cpu(alone), s(a, "hwdec-current"), s(a, "current-ao"));

    let t0 = Instant::now();
    let b = create_mpv(&config_dir, &format!("{b_at:.3}"));
    let _ = b.set_property("mute", true);
    let (rtx, rrx) = std::sync::mpsc::channel();
    cmd(Cmd::Standby { mpv: b, reply: rtx });
    match rrx.recv_timeout(Duration::from_secs(2)) {
        Ok(Ok(())) => {}
        other => {
            println!("handover: FAILED to attach standby: {other:?}");
            return;
        }
    }
    b.command("loadfile", &[&b_file]).expect("loadfile B");
    let both = (proc_ticks(), Instant::now());
    // Lined up: B has a position and has stopped seeking.
    let lined = loop {
        let seeking = b.get_property::<bool>("seeking").unwrap_or(true);
        if pos(b) >= 0.0 && !seeking {
            break true;
        }
        if t0.elapsed() > Duration::from_secs(8) {
            break false;
        }
        std::thread::sleep(Duration::from_millis(5));
    };
    println!(
        "handover: B lined up={lined} in {:.0} ms at {:.3} (A at {:.3}) | B hwdec={} ao={}",
        t0.elapsed().as_secs_f64() * 1e3, pos(b), pos(a), s(b, "hwdec-current"), s(b, "current-ao")
    );
    if !lined {
        return;
    }

    let mut cpu_both = 0.0;
    loop {
        let left = b_at - lead - pos(a);
        if left <= 0.0 {
            break;
        }
        if left > 0.3 {
            cpu_both = cpu(both);
            std::thread::sleep(Duration::from_millis(50));
        } else {
            std::thread::sleep(Duration::from_millis(if left > 0.03 { 5 } else { 1 }));
        }
    }
    let go = Instant::now();
    let b0 = pos(b);
    let _ = b.set_property("pause", false);
    while pos(b) <= b0 && go.elapsed() < Duration::from_secs(2) {
        std::thread::sleep(Duration::from_millis(1));
    }
    let moved_ms = go.elapsed().as_secs_f64() * 1e3;
    let (pa, pb) = (pos(a), pos(b));
    let (ptx, prx) = std::sync::mpsc::channel();
    cmd(Cmd::Promote { reply: ptx, free_now });
    let ok = prx.recv_timeout(Duration::from_millis(500)).unwrap_or(false);
    let _ = a.set_property("mute", true);
    let _ = b.set_property("mute", mute);
    println!(
        "handover: swap made={ok}; B moved {moved_ms:.1} ms after unpause; at the swap A={pa:.3} B={pb:.3} apart={:+.0} ms | both running: process CPU {cpu_both:.1}% | A hwdec={} ao={} | B hwdec={} ao={}",
        (pa - pb) * 1e3, s(a, "hwdec-current"), s(a, "current-ao"), s(b, "hwdec-current"), s(b, "current-ao")
    );
    if !free_now {
        // Wind A's video down on its own threads, then free its context.
        let t = Instant::now();
        let _ = a.command("stop", &[]);
        while !a.get_property::<bool>("idle-active").unwrap_or(false) && t.elapsed() < Duration::from_secs(3) {
            std::thread::sleep(Duration::from_millis(5));
        }
        println!("handover: A stopped (idle) {:.0} ms after the swap", t.elapsed().as_secs_f64() * 1e3);
        cmd(Cmd::Retire);
        std::thread::sleep(Duration::from_millis(300));
    }
    let _ = a.command("quit", &[]);
    let after = (proc_ticks(), Instant::now());
    for _ in 0..3 {
        std::thread::sleep(Duration::from_secs(2));
        println!(
            "handover: B alone: process CPU {:.1}% | t={:.1} hwdec={} ao={} drops={} vo-drops={}",
            cpu(after), pos(b), s(b, "hwdec-current"), s(b, "current-ao"),
            b.get_property::<i64>("decoder-frame-drop-count").unwrap_or(-1),
            b.get_property::<i64>("frame-drop-count").unwrap_or(-1),
        );
    }
}

// ------------------------------------------------------------- subsurface mode
//
// WAYLAND-SUBSURFACE-PLAN.md Phase 0. The GLArea is replaced by a plain
// DrawingArea that paints once and takes input; the video goes to a
// wl_subsurface of the toplevel, rendered by a thread of its own.

static DRAWS: AtomicU64 = AtomicU64::new(0);
static MOTIONS: AtomicU64 = AtomicU64::new(0);

/// utime+stime of one thread, in clock ticks.
fn thread_ticks(tid: i32) -> u64 {
    let Ok(stat) = std::fs::read_to_string(format!("/proc/self/task/{tid}/stat")) else { return 0 };
    let Some(rest) = stat.rsplit_once(')').map(|(_, r)| r) else { return 0 };
    let f: Vec<&str> = rest.split_whitespace().collect();
    // After the comm field: state is field 3, utime 14, stime 15.
    let g = |i: usize| f.get(i - 3).and_then(|v| v.parse::<u64>().ok()).unwrap_or(0);
    g(14) + g(15)
}

#[allow(clippy::too_many_arguments)]
fn run_subsurface(
    window: gtk::Window,
    overlay: gtk::Overlay,
    file: String,
    clip_css: i32,
    config_dir: String,
    at: String,
    fullscreen: bool,
    sync_mode: bool,
    mute: bool,
    wiggle: bool,
    quit_after: u32,
    twocore: TwoCore,
) {
    let display = gdk::Display::default().expect("no display");
    if !display.type_().name().contains("Wayland") {
        eprintln!("spike: --subsurface needs the Wayland backend");
        std::process::exit(1);
    }
    let dpy: *mut c_void =
        ToGlibPtr::<*mut gdk::ffi::GdkDisplay>::to_glib_none(&display).0 as *mut c_void;
    let wl_display = unsafe { gdk_wayland_display_get_wl_display(dpy) } as *mut wl::wl_display;
    let globals = Arc::new(wl::Globals::new(wl_display).expect("wayland globals"));
    println!(
        "spike: bound wl_compositor + wl_subcompositor on a private queue; wp_viewporter={}",
        globals.has_viewporter()
    );

    let mpv = create_mpv(&config_dir, &at);
    if mute {
        let _ = mpv.set_property("mute", true);
    }
    let video: Rc<RefCell<Option<video_thread::Handle>>> =
        Rc::new(RefCell::new(Some(video_thread::Handle::spawn(globals.clone()))));
    let stats = video.borrow().as_ref().unwrap().stats.clone();
    let send = {
        let video = video.clone();
        move |c: Cmd| {
            if let Some(v) = video.borrow().as_ref() {
                v.send(c);
            }
        }
    };

    if twocore.on {
        let cmd = video.borrow().as_ref().unwrap().cmd_sender();
        let b_file = if twocore.b_file.is_empty() { file.clone() } else { twocore.b_file.clone() };
        let config_dir = config_dir.clone();
        let (b_at, lead, free_now) = (twocore.b_at, twocore.lead, twocore.free_now);
        std::thread::spawn(move || hand_over(mpv, cmd, b_file, config_dir, b_at, lead, mute, free_now));
    }

    // The placeholder: same rectangle the GLArea had, paints the background
    // once per layout change, and is what the pointer lands on over the video.
    let area = gtk::DrawingArea::new();
    area.set_halign(gtk::Align::Fill);
    area.set_valign(gtk::Align::Start);
    area.set_hexpand(true);
    area.set_can_focus(true);
    area.add_events(
        gdk::EventMask::POINTER_MOTION_MASK
            | gdk::EventMask::BUTTON_PRESS_MASK
            | gdk::EventMask::BUTTON_RELEASE_MASK
            | gdk::EventMask::SCROLL_MASK
            | gdk::EventMask::KEY_PRESS_MASK,
    );
    overlay.add_overlay(&area);
    window.add(&overlay);

    // A colour nothing else uses, so any gap between the widget and the
    // subsurface is visible in a screenshot.
    area.connect_draw(|_, cr| {
        DRAWS.fetch_add(1, Ordering::Relaxed);
        cr.set_source_rgb(0.85, 0.1, 0.55);
        let _ = cr.paint();
        glib::Propagation::Stop
    });

    {
        let area = area.clone();
        overlay.connect_size_allocate(move |_, alloc| {
            let want = (alloc.height() - clip_css).max(1);
            if area.height_request() != want {
                let area = area.clone();
                glib::idle_add_local_once(move || area.set_size_request(-1, want));
            }
        });
    }

    let vs: Rc<RefCell<Option<Arc<wl::VideoSurface>>>> = Rc::new(RefCell::new(None));
    let last_pos = Rc::new(std::cell::Cell::new((0, 0)));
    let last_size: Rc<std::cell::Cell<Option<Size>>> = Rc::new(std::cell::Cell::new(None));

    // The parent wl_surface exists once the toplevel is realized, which is
    // before any child realizes.
    {
        let globals = globals.clone();
        let vs = vs.clone();
        let last_pos = last_pos.clone();
        let send = send.clone();
        area.connect_realize(move |a| {
            let top = a.toplevel().expect("toplevel");
            let gw = top.window().expect("toplevel GdkWindow");
            let ptr = ToGlibPtr::<*mut gdk::ffi::GdkWindow>::to_glib_none(&gw).0 as *mut c_void;
            let parent = unsafe { gdk_wayland_window_get_wl_surface(ptr) } as *mut wl::wl_proxy;
            let s = Arc::new(wl::VideoSurface::new(&globals, parent).expect("video surface"));
            if sync_mode {
                s.set_sync();
            }
            let (x, y) = last_pos.get();
            s.set_position(x, y);
            println!("spike: subsurface created on parent {parent:?}, initial position ({x},{y})");
            *vs.borrow_mut() = Some(s.clone());
            send(Cmd::Attach { surface: s, mpv });
            a.queue_draw();
        });
    }

    {
        let vs = vs.clone();
        let last_pos = last_pos.clone();
        let last_size = last_size.clone();
        let send = send.clone();
        area.connect_size_allocate(move |a, alloc| {
            let top = a.toplevel().expect("toplevel");
            // Toplevel-widget coordinates are surface coordinates: the
            // GtkWindow widget is allocated the whole wl_surface, CSD shadow
            // included.
            let (x, y) = a
                .translate_coordinates(&top, 0, 0)
                .unwrap_or((alloc.x(), alloc.y()));
            let scale = a.scale_factor();
            let size = Size {
                w_css: alloc.width(),
                full_h_css: alloc.height() + clip_css,
                vis_h_css: alloc.height(),
                scale,
            };
            if last_pos.get() != (x, y) || last_size.get() != Some(size) {
                let ta = top.allocation();
                println!(
                    "spike: placeholder {}x{}+{}+{} → subsurface at ({x},{y}) in toplevel {}x{}; \
                     buffer {}x{} scale {} crop {}",
                    alloc.width(), alloc.height(), alloc.x(), alloc.y(),
                    ta.width(), ta.height(),
                    size.w_css * scale, size.full_h_css * scale, scale,
                    if size.vis_h_css < size.full_h_css { "yes" } else { "no" }
                );
            }
            last_pos.set((x, y));
            last_size.set(Some(size));
            if let Some(s) = vs.borrow().as_ref() {
                s.set_position(x, y);
            }
            send(Cmd::Resize(size));
            // The position lands on the parent's next commit; a redraw of
            // the placeholder is what makes GTK commit.
            a.queue_draw();
        });
    }

    // Input: the subsurface has an empty input region, so all of this lands
    // on the placeholder — same translation the app does on the GLArea.
    area.connect_motion_notify_event(move |a, ev| {
        let (x, y) = ev.position();
        let s = a.scale_factor() as f64;
        let n = MOTIONS.fetch_add(1, Ordering::Relaxed);
        if n < 3 {
            println!("spike: pointer motion reached placeholder at ({x:.0},{y:.0})");
        }
        let _ = mpv.command(
            "mouse",
            &[&((x * s).round() as i64).to_string(), &((y * s).round() as i64).to_string()],
        );
        glib::Propagation::Stop
    });
    area.connect_button_press_event(move |a, ev| {
        if ev.event_type() == gdk::EventType::ButtonPress {
            a.grab_focus();
            let (x, y) = ev.position();
            println!("spike: button {} pressed on placeholder at ({x:.0},{y:.0})", ev.button());
            if ev.button() == 1 {
                let _ = mpv.command("keydown", &["MBTN_LEFT"]);
            }
        }
        glib::Propagation::Stop
    });
    area.connect_button_release_event(move |_, ev| {
        if ev.button() == 1 {
            let _ = mpv.command("keyup", &["MBTN_LEFT"]);
        }
        glib::Propagation::Stop
    });
    {
        let window = window.clone();
        let send = send.clone();
        area.connect_key_press_event(move |_, ev| {
            use gdk::keys::constants as k;
            let kv = ev.keyval();
            if kv == k::f {
                let fs = window
                    .window()
                    .map(|w| w.state().contains(gdk::WindowState::FULLSCREEN))
                    .unwrap_or(false);
                if fs { window.unfullscreen() } else { window.fullscreen() }
            } else if kv == k::q || kv == k::Escape {
                gtk::main_quit();
            } else if kv == k::h {
                send(Cmd::Hide);
            } else if kv == k::space {
                let _ = mpv.command("keypress", &["SPACE"]);
            } else if let Some(c) = kv.to_unicode() {
                let _ = mpv.command("keypress", &[&c.to_string()]);
            }
            glib::Propagation::Stop
        });
    }

    // Load the file only once the render context exists (see the app's
    // `Surface::attach` for why).
    {
        let stats = stats.clone();
        let file = file.clone();
        glib::timeout_add_local(std::time::Duration::from_millis(20), move || {
            if stats.ready.load(Ordering::SeqCst) {
                println!("spike: render context ready, loading {file}");
                mpv.command("loadfile", &[&file]).expect("loadfile");
                glib::ControlFlow::Break
            } else {
                glib::ControlFlow::Continue
            }
        });
    }

    // Per-thread CPU: the number this whole plan is about.
    {
        let stats = stats.clone();
        let main_tid = unsafe { libc::gettid() };
        let mut last = (thread_ticks(main_tid), 0u64, std::time::Instant::now(), 0u64);
        glib::timeout_add_seconds_local(2, move || {
            let vtid = stats.tid.load(Ordering::SeqCst);
            let now = std::time::Instant::now();
            let (m, v) = (thread_ticks(main_tid), thread_ticks(vtid));
            let dt = now.duration_since(last.2).as_secs_f64().max(0.001);
            // Ticks are 1/100 s.
            let pct = |d: u64| d as f64 / 100.0 / dt * 100.0;
            let frames = stats.frames.load(Ordering::Relaxed);
            let hw = mpv.get_property::<String>("hwdec-current").unwrap_or_default();
            let pos = mpv.get_property::<f64>("time-pos").unwrap_or(-1.0);
            let drops = mpv.get_property::<i64>("frame-drop-count").unwrap_or(-1);
            println!(
                "spike: cpu main={:.1}% video={:.1}% | frames={} ({:.1}/s) draws={} | hwdec={hw} t={pos:.1} drops={drops} max_swap={}us",
                pct(m - last.0), pct(v.saturating_sub(last.1)),
                frames, (frames - last.3) as f64 / dt,
                DRAWS.load(Ordering::Relaxed),
                stats.max_swap_us.swap(0, Ordering::Relaxed),
            );
            last = (m, v, now, frames);
            glib::ControlFlow::Continue
        });
    }

    // The "desync vs. resize" unknown: change the window size every second
    // and watch whether the subsurface follows without a visible gap. Logged
    // geometry says whether GTK and the video thread agree; the eye says
    // whether a frame of disagreement shows.
    if wiggle {
        let window = window.clone();
        let mut n = 0;
        glib::timeout_add_seconds_local(1, move || {
            n += 1;
            let (w, h) = if n % 2 == 0 { (1280, 720) } else { (960, 600) };
            window.resize(w, h);
            glib::ControlFlow::Continue
        });
    }

    // Quit mid-playback through the same path the window's close button
    // takes, to prove the teardown order is right (the app's libepoxy
    // assertion on quit is the failure this guards against).
    if quit_after > 0 {
        glib::timeout_add_seconds_local(quit_after, || {
            println!("spike: quitting mid-playback");
            gtk::main_quit();
            glib::ControlFlow::Break
        });
    }

    window.connect_delete_event(|_, _| {
        gtk::main_quit();
        glib::Propagation::Stop
    });
    window.show_all();
    if fullscreen {
        window.fullscreen();
    }
    area.grab_focus();
    gtk::main();

    // GTK is idle now, so nothing else touches the surface while the video
    // thread frees the render context (GL current), the EGL window, then the
    // protocol objects.
    let handle = video.borrow_mut().take();
    if let Some(v) = handle {
        v.quit();
    }
}
