//! The video thread: owns EGL, the GL context, the mpv render context and the
//! `wl_egl_window` on the video surface. Nothing on the GTK thread runs at
//! frame rate — that is the whole point (WAYLAND-SUBSURFACE-PLAN.md §3).
//!
//! Two inputs: commands from the GTK thread, and mpv's update callback,
//! which is coalesced into one `dirty` flag so a burst of callbacks costs
//! one `update()`.
use crate::egl;
use crate::render::{NativeDisplay, RenderCtx};
use crate::wl;
use libmpv2::Mpv;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering};
use std::sync::{mpsc, Arc};
use std::time::Instant;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Size {
    /// Logical width of the placeholder widget.
    pub w_css: i32,
    /// Logical height mpv fits and letterboxes to — the widget plus any
    /// strip cropped off the bottom.
    pub full_h_css: i32,
    /// Logical height actually shown (the widget's).
    pub vis_h_css: i32,
    pub scale: i32,
}

pub enum Cmd {
    Attach { surface: Arc<wl::VideoSurface>, mpv: &'static Mpv },
    Resize(Size),
    /// Unmap the video surface (no buffer) without tearing anything down.
    Hide,
    /// AUTO-HANDOVER-PLAN.md Phase 0: a second core's render context on the
    /// same GL context, drawn nowhere until promoted.
    Standby { mpv: &'static Mpv, reply: mpsc::Sender<Result<(), String>> },
    /// Draw the standby from now on and free the first render context.
    Promote { reply: mpsc::Sender<bool>, free_now: bool },
    /// Free the render context a promote set aside, once its core has
    /// stopped its video.
    Retire,
    Quit,
}

enum Msg {
    Cmd(Cmd),
    Update(u64),
}

struct Slot {
    id: u64,
    ctx: RenderCtx,
    dirty: Arc<AtomicBool>,
    warmed: bool,
    skipped: u64,
}

struct Offscreen {
    fbo: u32,
    tex: u32,
}

impl Offscreen {
    fn new(w: i32, h: i32) -> Offscreen {
        use crate::gl;
        let g = gl::api();
        let (mut fbo, mut tex) = (0u32, 0u32);
        unsafe {
            (g.gen_textures)(1, &mut tex);
            (g.bind_texture)(gl::TEXTURE_2D, tex);
            (g.tex_image_2d)(gl::TEXTURE_2D, 0, gl::RGBA8 as i32, w, h, 0, gl::RGBA as i32, gl::UNSIGNED_BYTE, std::ptr::null());
            (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MIN_FILTER, gl::NEAREST);
            (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MAG_FILTER, gl::NEAREST);
            (g.bind_texture)(gl::TEXTURE_2D, 0);
            (g.gen_framebuffers)(1, &mut fbo);
            (g.bind_framebuffer)(gl::FRAMEBUFFER, fbo);
            (g.fb_texture_2d)(gl::FRAMEBUFFER, gl::COLOR_ATTACHMENT0, gl::TEXTURE_2D, tex, 0);
            let status = (g.check_fb_status)(gl::FRAMEBUFFER);
            if status != gl::FRAMEBUFFER_COMPLETE {
                eprintln!("spike: offscreen FBO incomplete: 0x{status:x}");
            }
            (g.bind_framebuffer)(gl::FRAMEBUFFER, 0);
        }
        Offscreen { fbo, tex }
    }
    fn destroy(self) {
        let g = crate::gl::api();
        unsafe {
            (g.del_framebuffers)(1, &self.fbo);
            (g.del_textures)(1, &self.tex);
        }
    }
}

/// One swap: when, which render context, how long `render` took.
type SwapLog = Vec<(Instant, u64, u64)>;

#[derive(Default)]
pub struct Stats {
    pub frames: AtomicU64,
    pub tid: AtomicI32,
    pub ready: AtomicBool,
    pub dirty: AtomicBool,
    /// Longest single `eglSwapBuffers` seen, in microseconds — a blocking
    /// swap is the failure mode swap interval 0 exists to rule out.
    pub max_swap_us: AtomicU64,
    pub last_size: std::sync::Mutex<Option<Size>>,
}

pub struct Handle {
    tx: mpsc::Sender<Msg>,
    pub stats: Arc<Stats>,
    join: Option<std::thread::JoinHandle<()>>,
}

impl Handle {
    pub fn spawn(globals: Arc<wl::Globals>) -> Handle {
        let (tx, rx) = mpsc::channel();
        let stats = Arc::new(Stats::default());
        let join = {
            let tx = tx.clone();
            let stats = stats.clone();
            std::thread::Builder::new()
                .name("video".into())
                .spawn(move || run(globals, rx, tx, stats))
                .expect("spawn video thread")
        };
        Handle { tx, stats, join: Some(join) }
    }

    /// A sender another thread can keep (the hand-over controller).
    pub fn cmd_sender(&self) -> impl Fn(Cmd) + Send + 'static {
        let tx = self.tx.clone();
        move |c| {
            let _ = tx.send(Msg::Cmd(c));
        }
    }

    pub fn send(&self, c: Cmd) {
        let _ = self.tx.send(Msg::Cmd(c));
    }

    pub fn quit(mut self) {
        self.send(Cmd::Quit);
        if let Some(j) = self.join.take() {
            let _ = j.join();
        }
    }
}

struct Live {
    vs: Arc<wl::VideoSurface>,
    win: egl::Window,
    ctx: RenderCtx,
    id: u64,
    dirty: Arc<AtomicBool>,
    standby: Option<Slot>,
    retiring: Option<Slot>,
    size: Size,
}

fn apply_size(vs: &wl::VideoSurface, size: &Size) {
    vs.set_buffer_scale(size.scale);
    vs.set_opaque(size.w_css, size.full_h_css);
    if size.vis_h_css < size.full_h_css {
        vs.set_crop(size.w_css, size.vis_h_css);
    } else {
        vs.clear_crop();
    }
}

fn run(globals: Arc<wl::Globals>, rx: mpsc::Receiver<Msg>, tx: mpsc::Sender<Msg>, stats: Arc<Stats>) {
    stats.tid.store(unsafe { libc::gettid() }, Ordering::SeqCst);
    let egl = match egl::Egl::new(globals.display as *mut c_void) {
        Ok(e) => e,
        Err(e) => {
            eprintln!("spike: video thread: {e}");
            return;
        }
    };
    println!("spike: video thread up, EGL {}", egl.describe());

    let mut live: Option<Live> = None;
    let mut pending_size: Option<Size> = None;

    let mut next_id = 1u64;
    let mut log: SwapLog = Vec::new();
    let mut promoted: Option<(Instant, u64, u64)> = None; // when, old id, new id
    let mut dumped = false;
    let mut standby_at: Option<Instant> = None;

    let draw = |l: &mut Live, stats: &Stats, log: &mut SwapLog| {
        let w = l.size.w_css * l.size.scale;
        let h = l.size.full_h_css * l.size.scale;
        let tr = Instant::now();
        if let Err(e) = l.ctx.render(0, w, h, true) {
            eprintln!("spike: {e}");
        }
        let render_us = tr.elapsed().as_micros() as u64;
        let t = Instant::now();
        if !egl.swap(l.win.surface) {
            eprintln!("spike: eglSwapBuffers failed");
        }
        let us = t.elapsed().as_micros() as u64;
        stats.max_swap_us.fetch_max(us, Ordering::Relaxed);
        l.ctx.report_swap();
        log.push((Instant::now(), l.id, render_us));
        if log.len() > 4000 {
            log.drain(..2000);
        }
        stats.frames.fetch_add(1, Ordering::Relaxed);
        globals.dispatch_pending();
    };

    while let Ok(msg) = rx.recv() {
        match msg {
            Msg::Cmd(Cmd::Attach { surface, mpv }) => {
                let size = pending_size.take().unwrap_or(Size {
                    w_css: 1,
                    full_h_css: 1,
                    vis_h_css: 1,
                    scale: 1,
                });
                let win = match egl::Window::new(
                    &egl,
                    surface.surface as *mut c_void,
                    size.w_css * size.scale,
                    size.full_h_css * size.scale,
                ) {
                    Ok(w) => w,
                    Err(e) => {
                        eprintln!("spike: {e}");
                        continue;
                    }
                };
                if !egl.make_current(win.surface) {
                    eprintln!("spike: eglMakeCurrent failed");
                    continue;
                }
                // mpv paces frames itself; a swap that waits for the
                // compositor's frame callback would stall forever on an
                // occluded surface.
                egl.set_swap_interval(0);
                {
                    let g = crate::gl::api();
                    let s = |e: u32| unsafe {
                        let p = (g.get_string)(e);
                        if p.is_null() {
                            "?".into()
                        } else {
                            std::ffi::CStr::from_ptr(p as *const _).to_string_lossy().into_owned()
                        }
                    };
                    println!("spike: video GL vendor={} renderer={} version={}", s(0x1F00), s(0x1F01), s(0x1F02));
                }
                let mut ctx = match RenderCtx::new(
                    mpv,
                    NativeDisplay::Wayland(globals.display as *mut c_void),
                    true,
                ) {
                    Ok(c) => c,
                    Err(e) => {
                        eprintln!("spike: {e}");
                        continue;
                    }
                };
                let id = next_id;
                next_id += 1;
                let dirty = Arc::new(AtomicBool::new(false));
                {
                    let tx = tx.clone();
                    let dirty = dirty.clone();
                    ctx.set_update_callback(move || {
                        if !dirty.swap(true, Ordering::AcqRel) {
                            let _ = tx.send(Msg::Update(id));
                        }
                    });
                }
                apply_size(&surface, &size);
                *stats.last_size.lock().unwrap() = Some(size);
                let (sid, ssid) = surface.ids();
                println!("spike: attached: wl_surface@{sid} wl_subsurface@{ssid} buffer {}x{} scale {}", win.w, win.h, size.scale);
                live = Some(Live { vs: surface, win, ctx, id, dirty, standby: None, retiring: None, size });
                stats.ready.store(true, Ordering::SeqCst);
            }
            Msg::Cmd(Cmd::Resize(size)) => match live.as_mut() {
                Some(l) => {
                    if l.size == size {
                        continue;
                    }
                    l.win.resize(size.w_css * size.scale, size.full_h_css * size.scale);
                    apply_size(&l.vs, &size);
                    l.size = size;
                    *stats.last_size.lock().unwrap() = Some(size);
                    // Redraw at the new size now rather than at mpv's next
                    // frame, so a paused picture follows the window too.
                    draw(l, &stats, &mut log);
                }
                None => pending_size = Some(size),
            },
            Msg::Cmd(Cmd::Hide) => {
                if let Some(l) = live.as_ref() {
                    l.vs.unmap();
                    globals.flush();
                }
            }
            Msg::Cmd(Cmd::Standby { mpv, reply }) => {
                let r = match live.as_mut() {
                    None => Err("no live render context".to_string()),
                    Some(l) if l.standby.is_some() => Err("a standby already exists".to_string()),
                    Some(l) => {
                        egl.make_current(l.win.surface);
                        let t = Instant::now();
                        standby_at = Some(t);
                        match RenderCtx::new(mpv, NativeDisplay::Wayland(globals.display as *mut c_void), true) {
                            Ok(mut ctx) => {
                                let id = next_id;
                                next_id += 1;
                                let dirty = Arc::new(AtomicBool::new(false));
                                {
                                    let tx = tx.clone();
                                    let dirty = dirty.clone();
                                    ctx.set_update_callback(move || {
                                        if !dirty.swap(true, Ordering::AcqRel) {
                                            let _ = tx.send(Msg::Update(id));
                                        }
                                    });
                                }
                                println!("handover: standby render context {id} created in {:.1} ms", t.elapsed().as_secs_f64() * 1e3);
                                l.standby = Some(Slot { id, ctx, dirty, warmed: false, skipped: 0 });
                                Ok(())
                            }
                            Err(e) => Err(e),
                        }
                    }
                };
                let _ = reply.send(r);
            }
            Msg::Cmd(Cmd::Retire) => {
                if let Some(l) = live.as_mut() {
                    if let Some(r) = l.retiring.take() {
                        egl.make_current(l.win.surface);
                        let t = Instant::now();
                        drop(r.ctx);
                        println!("handover: retired context {} freed in {:.2} ms ({} updates served while retiring)", r.id, t.elapsed().as_secs_f64() * 1e3, r.skipped);
                    }
                }
            }
            Msg::Cmd(Cmd::Promote { reply, free_now }) => {
                let mut ok = false;
                if let Some(l) = live.as_mut() {
                    if let Some(s) = l.standby.take() {
                        egl.make_current(l.win.surface);
                        let at = Instant::now();
                        let old = std::mem::replace(&mut l.ctx, s.ctx);
                        let old_id = std::mem::replace(&mut l.id, s.id);
                        let old_dirty = std::mem::replace(&mut l.dirty, s.dirty.clone());
                        // First: the new picture. Then the old context goes.
                        draw(l, &stats, &mut log);
                        let first_ms = at.elapsed().as_secs_f64() * 1e3;
                        let t = Instant::now();
                        if free_now {
                            drop(old);
                        } else {
                            let dirty = old_dirty;
                            l.retiring = Some(Slot { id: old_id, ctx: old, dirty, warmed: true, skipped: 0 });
                        }
                        println!(
                            "handover: promoted {} -> {} (warmed={}, {} frames skipped while hidden); first draw+swap {first_ms:.2} ms, old context freed in {:.2} ms",
                            old_id, l.id, s.warmed, s.skipped, t.elapsed().as_secs_f64() * 1e3
                        );
                        promoted = Some((at, old_id, l.id));
                        dumped = false;
                        ok = true;
                    }
                }
                let _ = reply.send(ok);
            }
            Msg::Update(id) => {
                if let Some(l) = live.as_mut() {
                    if id == l.id {
                        l.dirty.store(false, Ordering::Release);
                        if l.ctx.update() & RenderCtx::UPDATE_FRAME != 0 {
                            draw(l, &stats, &mut log);
                        }
                    } else if let Some(r) = l.retiring.as_mut().filter(|r| r.id == id) {
                        // Keep serving the old core so its video can wind
                        // down: update() runs what its VO asks of this thread.
                        r.dirty.store(false, Ordering::Release);
                        r.skipped += 1;
                        if r.ctx.update() & RenderCtx::UPDATE_FRAME != 0 {
                            let _ = r.ctx.render_skip();
                            r.ctx.report_swap();
                        }
                    } else if let Some(s) = l.standby.as_mut().filter(|s| s.id == id) {
                        s.dirty.store(false, Ordering::Release);
                        if s.ctx.update() & RenderCtx::UPDATE_FRAME != 0 {
                            if !s.warmed && std::env::var_os("SPIKE_NO_WARM").is_none() {
                                let w = l.size.w_css * l.size.scale;
                                let h = l.size.full_h_css * l.size.scale;
                                let off = Offscreen::new(w, h);
                                let t = Instant::now();
                                if let Err(e) = s.ctx.render(off.fbo as i32, w, h, false) {
                                    eprintln!("spike: {e}");
                                }
                                println!("handover: standby warm-up render {w}x{h} took {:.2} ms", t.elapsed().as_secs_f64() * 1e3);
                                off.destroy();
                                s.warmed = true;
                            } else {
                                if let Err(e) = s.ctx.render_skip() {
                                    eprintln!("spike: {e}");
                                }
                                s.skipped += 1;
                            }
                            s.ctx.report_swap();
                        }
                    }
                }
                // Two seconds after a promote: what the swap looked like.
                if let Some((at, old_id, new_id)) = promoted {
                    if !dumped && at.elapsed().as_secs_f64() > 2.0 {
                        dumped = true;
                        let ms = |t: Instant| {
                            if t >= at { t.duration_since(at).as_secs_f64() * 1e3 } else { -(at.duration_since(t).as_secs_f64() * 1e3) }
                        };
                        let mut max_before = 0f64;
                        let mut max_across = 0f64;
                        let mut max_after = 0f64;
                        let mut near = String::new();
                        let mut max_prep = 0f64;
                        for w in log.windows(2) {
                            let (t0, _, _) = w[0];
                            let (t1, id1, r1) = w[1];
                            let gap = t1.duration_since(t0).as_secs_f64() * 1e3;
                            let (a, b) = (ms(t0), ms(t1));
                            if b < -2000.0 {
                                if standby_at.map_or(false, |s| t1 >= s) { max_prep = max_prep.max(gap); }
                                continue;
                            }
                            if b < 0.0 { max_before = max_before.max(gap); }
                            else if a < 0.0 { max_across = gap; }
                            else if b <= 2000.0 { max_after = max_after.max(gap); }
                            if b > -200.0 && b < 300.0 {
                                near += &format!("\n  {:>8.2} ms  ctx {}  gap {:>6.2} ms  render {:>5.2} ms", b, if id1 == old_id { "A" } else if id1 == new_id { "B" } else { "?" }, gap, r1 as f64 / 1e3);
                            }
                        }
                        println!("handover: longest gap while the standby was made ready: {max_prep:.2} ms");
                        println!("handover: swap gaps: longest in 2 s before {max_before:.2} ms, across the change {max_across:.2} ms, in 2 s after {max_after:.2} ms{near}");
                    }
                }
            }
            Msg::Cmd(Cmd::Quit) => break,
        }
    }

    if let Some(l) = live.take() {
        egl.make_current(l.win.surface);
        drop(l.standby);
        drop(l.retiring);
        drop(l.ctx);
        egl.release_current();
        l.win.destroy(&egl);
        l.vs.destroy();
        globals.flush();
    }
    println!("spike: video thread down");
}
