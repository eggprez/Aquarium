//! The video surface: where libmpv's picture goes, overlaid on the webview.
//!
//! Two implementations behind one API ([`Surface`]), chosen once at startup:
//!
//! - **Wayland subsurface** (`Backend::Wl`, the default on a Wayland
//!   session): mpv renders on a thread of its own, through an EGL context of
//!   its own, into a `wl_subsurface` of the toplevel. GTK never repaints per
//!   video frame. The widget in the overlay is a plain `GtkDrawingArea` that
//!   paints the app background once per layout change, receives input (the
//!   subsurface has an empty input region, so the pointer falls through to
//!   it), and whose allocation is what positions and sizes the subsurface.
//!   See WAYLAND-SUBSURFACE-PLAN.md.
//! - **GtkGLArea** (`Backend::Gl`: X11 sessions, a Wayland compositor without
//!   `wp_viewporter`, or the `AQUARIUM_VIDEO_BACKEND=gl` override): mpv
//!   renders on the GTK thread into the GLArea's framebuffer, and every video
//!   frame costs GTK a repaint of the widget's rectangle. See
//!   WAYLAND-MIGRATION.md.
//!
//! Either way the layout is the direct analogue of the old X11 child window:
//! a `GtkOverlay` with the webview as its main child and the video widget as
//! an overlay child pinned to the top, sized to the same rectangle
//! `geometry()` has always computed. HTML still cannot draw over video —
//! which is why the player bar lives *below* it rather than on top — and the
//! pointer still lands on the video widget over the video region, so uosc's
//! hover, click and drag behave as they do today.
//!
//! # Threading
//!
//! GTK objects are not `Send`, so every widget lives in a thread-local that
//! only the main thread ever populates, and every operation is dispatched
//! there through `AppHandle::run_on_main_thread`. What callers off the main
//! thread need to read synchronously — is anything showing, are we in
//! picture-in-picture — is mirrored into atomics on [`Surface`] itself. On
//! the subsurface backend the main thread in turn only ever *sends* to the
//! video thread (`video_thread.rs`); it never touches EGL or the render
//! context.
//!
//! On the GLArea backend the render context is created lazily on the first
//! `render` signal (the one exception is a standby's, below). That is not a convenience: `GtkGLArea` only creates its
//! `GdkGLContext` inside its *own* realize handler, which runs after any
//! handler connected from Rust, so a `connect_realize` that touches GL
//! segfaults. `render` is the earliest point the context is guaranteed
//! current.
//!
//! # Two cores on the GLArea
//!
//! During a hand-over (AUTO-HANDOVER-PLAN.md §7) [`Video`] holds a second
//! render context, and after it the old one for a moment, as the video thread
//! does (`slots.rs`, and "Two cores" in `video_thread.rs`). Here they share the
//! GLArea's context and the GTK thread, and that costs them two things: they
//! can't outlive a move of the widget to another window, which destroys that
//! context, so picture-in-picture during a line-up ends the hand-over; and
//! making one ready holds up the page as well as the picture.
use crate::gl;
use crate::hole::Hole;
use crate::render::{NativeDisplay, RenderCtx};
use crate::slots::{free_slot, hand_over_log, readying_line, Gaps, Job, Jobs, Role, Slot, Slots, WARM_WAIT};
use crate::video_thread::{self, Cmd, Size};
use crate::{egl, wl};
use gtk::gdk;
use gtk::glib;
use gtk::glib::translate::ToGlibPtr;
use gtk::prelude::*;
use libmpv2::Mpv;
use std::cell::{Cell, RefCell};
use std::ffi::c_void;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Manager};

/// CSS height of the bottom player bar; the video surface stops above it.
pub const BAR_HEIGHT_CSS: f64 = 72.0;

/// Opening size of the picture-in-picture window. 16:9 at a size that is
/// readable over a browser without being in the way; the compositor lets it be
/// dragged and resized from there. Unlike the X11 version there is no opening
/// position: a Wayland client cannot place its own toplevels.
const PIP_W: i32 = 480;
const PIP_H: i32 = 270;
const PIP_TITLE: &str = "Aquarium — Picture in Picture";

/// The app background, so the surface reads as part of the window before the
/// first frame arrives. Same colour the X11 child was filled with.
const BG: (f32, f32, f32) = (0x0e as f32 / 255.0, 0x0e as f32 / 255.0, 0x14 as f32 / 255.0);

extern "C" {
    fn gdk_wayland_display_get_wl_display(display: *mut c_void) -> *mut c_void;
    fn gdk_x11_display_get_xdisplay(display: *mut c_void) -> *mut c_void;
    /// On a child `GdkWindow` this returns the *toplevel's* surface (GTK3
    /// child windows are client-side); always call it on the toplevel's and
    /// position the subsurface in toplevel coordinates.
    fn gdk_wayland_window_get_wl_surface(window: *mut c_void) -> *mut c_void;
}

/// `AQUARIUM_SURFACE_TEST=1` turns on the migration's own diagnostics: the
/// widget tree the surface was built into, and what the render callback (or
/// the video thread) actually got handed. The failure modes here — a widget
/// allocated zero height, hwdec silently resolving to `no`, a subsurface
/// positioned off its rectangle — all look like nothing happening.
pub fn debug_enabled() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        matches!(
            std::env::var("AQUARIUM_SURFACE_TEST").as_deref(),
            Ok("1") | Ok("true")
        )
    })
}

fn dump_tree(w: &gtk::Widget, depth: usize) {
    let a = w.allocation();
    eprintln!(
        "aquarium:   {:indent$}{} {}x{}+{}+{} visible={}",
        "",
        w.type_().name(),
        a.width(),
        a.height(),
        a.x(),
        a.y(),
        w.is_visible(),
        indent = depth * 2
    );
    if let Some(c) = w.downcast_ref::<gtk::Container>() {
        for child in c.children() {
            dump_tree(&child, depth + 1);
        }
    }
}

/// Compute the video surface geometry in physical pixels.
/// `reserve_bar` leaves the bottom player bar visible below the video —
/// always in windowed mode, and in fullscreen while the auto-hiding
/// controls are revealed.
pub fn geometry(
    size: tauri::PhysicalSize<u32>,
    scale: f64,
    reserve_bar: bool,
) -> (i16, i16, u16, u16) {
    let bar = if reserve_bar {
        (BAR_HEIGHT_CSS * scale).ceil() as u32
    } else {
        0
    };
    let h = size.height.saturating_sub(bar).max(1);
    (0, 0, size.width.max(1) as u16, h as u16)
}

// ---------------------------------------------------------------- offscreen

/// An offscreen colour buffer sized to the *unclipped* surface, so mpv's fit,
/// letterboxing and zoom never depend on how much of it we choose to show.
/// The GLArea backend draws every clipped frame through one; the subsurface
/// backend crops with `wp_viewport`, and uses one only to warm a standby
/// core's render context up out of sight.
///
/// This is what replaces the X11 SHAPE trick. Shrinking the surface makes mpv
/// re-fit the picture, so the whole frame jumps the moment the fullscreen
/// controls arrive; rendering full-size and blitting all but the bottom strip
/// leaves the picture pinned to the pixel and simply stops the strip from
/// being drawn, revealing the player bar underneath.
pub(crate) struct Offscreen {
    pub(crate) fbo: u32,
    tex: u32,
    w: i32,
    h: i32,
}

impl Offscreen {
    pub(crate) fn ensure<'a>(slot: &'a mut Option<Offscreen>, g: &gl::Api, w: i32, h: i32) -> &'a mut Offscreen {
        if slot.as_ref().map(|o| (o.w, o.h)) != Some((w, h)) {
            if let Some(old) = slot.take() {
                old.destroy(g);
            }
            let (mut fbo, mut tex) = (0u32, 0u32);
            unsafe {
                (g.gen_textures)(1, &mut tex);
                (g.bind_texture)(gl::TEXTURE_2D, tex);
                (g.tex_image_2d)(
                    gl::TEXTURE_2D,
                    0,
                    gl::RGBA8 as i32,
                    w,
                    h,
                    0,
                    gl::RGBA as i32,
                    gl::UNSIGNED_BYTE,
                    std::ptr::null(),
                );
                (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MIN_FILTER, gl::NEAREST);
                (g.tex_parameteri)(gl::TEXTURE_2D, gl::TEXTURE_MAG_FILTER, gl::NEAREST);
                (g.bind_texture)(gl::TEXTURE_2D, 0);
                (g.gen_framebuffers)(1, &mut fbo);
                (g.bind_framebuffer)(gl::FRAMEBUFFER, fbo);
                (g.fb_texture_2d)(gl::FRAMEBUFFER, gl::COLOR_ATTACHMENT0, gl::TEXTURE_2D, tex, 0);
                let status = (g.check_fb_status)(gl::FRAMEBUFFER);
                if status != gl::FRAMEBUFFER_COMPLETE {
                    eprintln!("aquarium: offscreen FBO incomplete: 0x{status:x}");
                }
                (g.bind_framebuffer)(gl::FRAMEBUFFER, 0);
            }
            *slot = Some(Offscreen { fbo, tex, w, h });
        }
        slot.as_mut().unwrap()
    }

    pub(crate) fn destroy(self, g: &gl::Api) {
        unsafe {
            (g.del_framebuffers)(1, &self.fbo);
            (g.del_textures)(1, &self.tex);
        }
    }
}

// ------------------------------------------------------------- main-thread UI

/// Everything the render signal needs. Kept apart from [`Ui`] so that a frame
/// arriving mid-operation cannot re-enter a borrow the caller is holding.
/// `mpv` is used by both backends (input goes through it); the rest is the
/// GLArea backend's.
struct Video {
    mpv: Option<Arc<Mpv>>,
    slots: Slots<RenderCtx>,
    jobs: Jobs<NewStandby>,
    /// When a standby was swapped in, until its first frame has been drawn.
    promoted: Option<Instant>,
    gaps: Gaps,
    /// When a due frame was asked of GTK, until it is drawn or work of our own
    /// has got in between (`AQUARIUM_SURFACE_TEST` only).
    asked: Option<Instant>,
    off: Option<Offscreen>,
    /// The true unclipped physical height mpv should always fit/letterbox to
    /// — set synchronously from `Geom::h`, never from the GLArea's own
    /// allocation. The widget's allocated height lags this by up to a frame
    /// (its resize is only queued from an idle callback, see `Layout::apply`),
    /// so deriving the clip from *that* instead of from a fixed target would
    /// hand mpv a wrongly-sized FBO for that frame — mpv re-fits to it, and
    /// the picture visibly jolts before snapping back once the widget catches
    /// up. Keeping `full` fixed means mpv always fits the same height; only
    /// how much of it gets blitted out changes, so nothing ever re-fits.
    full: i32,
}

/// A core to make a standby render context for, and who is waiting for it.
struct NewStandby {
    mpv: Arc<Mpv>,
    reply: std::sync::mpsc::Sender<Result<(), String>>,
}

impl Video {
    /// Free the GL-side state. The caller must have made the GLArea's context
    /// current: mpv requires the render context to be freed on the thread that
    /// owns the GL context, with that context current.
    fn release_gl(&mut self) {
        self.slots.clear();
        self.jobs.clear();
        self.standby_gone();
        self.promoted = None;
        self.gaps.interrupted();
        if let (Some(off), Some(g)) = (self.off.take(), gl::api()) {
            off.destroy(g);
        }
    }

    /// The buffer to draw into, in physical px: its width, the height that is
    /// shown, and the height mpv fits to.
    ///
    /// `full` is the fixed target height set synchronously in `apply_geom`,
    /// never the live widget allocation — see the comment on the field.
    /// `visible` can still be momentarily behind it (the widget's own resize
    /// is queued from an idle callback), in which case this simply blits less
    /// of the same fit than steady state will settle on, rather than handing
    /// mpv a wrongly-sized FBO to re-fit into.
    fn frame_dims(&self, area: &gtk::GLArea) -> (i32, i32, i32) {
        let scale = area.scale_factor().max(1);
        let w = (area.allocated_width() * scale).max(1);
        let visible = (area.allocated_height() * scale).max(1);
        (w, visible, self.full.max(visible))
    }

    /// There is no standby any more, whatever became of it.
    fn standby_gone(&mut self) {
        self.jobs.standby_gone();
        if let Some(longest) = self.gaps.readying.take() {
            hand_over_log(&readying_line(longest));
        }
    }

    /// An update callback from render context `id`. Whether the area has to be
    /// drawn for it.
    ///
    /// Frames that aren't shown are taken without `report_swap`: mpv counts on
    /// that being called for every frame once it has been called for one, and
    /// the drawing here never calls it.
    fn update(&mut self, area: &gtk::GLArea, id: u64) -> bool {
        let Some(role) = self.slots.role_of(id) else {
            // From a context that has been freed since. With none to take its
            // place, drawing is what builds one.
            return self.slots.playing.is_none();
        };
        let Some(slot) = self.slots.get(role) else { return false };
        if slot.ctx.update() & RenderCtx::UPDATE_FRAME == 0 {
            return false;
        }
        match role {
            Role::Playing => {
                if debug_enabled() {
                    self.asked.get_or_insert_with(Instant::now);
                }
                return true;
            }
            Role::Standby if !slot.warmed => {
                self.after_a_frame(area, Job::Warm);
            }
            // For the retiring one, this is what lets the old core's video
            // wind down.
            _ => {
                area.make_current();
                if let Err(e) = slot.ctx.render_skip(false) {
                    eprintln!("aquarium: {e}");
                }
            }
        }
        false
    }

    /// Have `job` done when the next frame has been drawn, or in a moment if
    /// none is (paused, or out of sight).
    fn after_a_frame(&mut self, area: &gtk::GLArea, job: Job<NewStandby>) {
        if !self.jobs.add(job) {
            return;
        }
        let area = area.clone();
        glib::timeout_add_local_once(WARM_WAIT, move || do_job(&area));
    }

    /// The playing picture has just been drawn.
    fn drawn(&mut self, area: &gtk::GLArea) {
        if let Some(at) = self.promoted.take() {
            hand_over_log(&format!(
                "swapped to the standby, first frame in {} ms (warmed up: {})",
                at.elapsed().as_millis(),
                self.slots.playing.as_ref().is_some_and(|s| s.warmed)
            ));
        }
        if !self.jobs.is_empty() {
            // An idle runs once GTK has painted this frame.
            let area = area.clone();
            glib::idle_add_local_once(move || do_job(&area));
        }
        if debug_enabled() {
            if let Some(line) = self.gaps.swapped(Instant::now()) {
                hand_over_log(&line);
            }
        }
    }

    /// See [`Job::Attach`].
    fn attach_standby(&mut self, area: &gtk::GLArea, mpv: Arc<Mpv>) -> Result<(), String> {
        if !area.is_realized() || area.error().is_some() {
            return Err("no video surface".into());
        }
        self.slots.standby_allowed()?;
        area.make_current();
        let started = Instant::now();
        if debug_enabled() {
            self.gaps.readying = Some(Duration::ZERO);
        }
        match new_slot(area, &mut self.slots, mpv) {
            Ok(slot) => {
                hand_over_log(&format!(
                    "standby render context {} up in {} ms",
                    slot.id,
                    started.elapsed().as_millis()
                ));
                self.slots.standby = Some(slot);
                Ok(())
            }
            Err(e) => {
                self.standby_gone();
                Err(e)
            }
        }
    }

    /// See [`Job::Warm`].
    fn warm_up(&mut self, area: &gtk::GLArea) {
        let (w, _, full) = self.frame_dims(area);
        let (Some(slot), Some(g)) = (self.slots.standby.as_mut(), gl::api()) else { return };
        area.make_current();
        let started = Instant::now();
        let mut off = None;
        let fbo = Offscreen::ensure(&mut off, g, w, full).fbo;
        if let Err(e) = slot.ctx.render(fbo as i32, w, full, true) {
            eprintln!("aquarium: {e}");
        }
        slot.warmed = true;
        if let Some(off) = off {
            off.destroy(g);
        }
        hand_over_log(&format!("standby warmed up at {w}x{full} in {} ms", started.elapsed().as_millis()));
    }

    /// [`Surface::promote_standby`] on the GLArea backend: from the next frame
    /// the area draws, it draws the standby. Not made from inside the `render`
    /// signal, which doesn't come while the window is out of sight.
    fn promote_standby(&mut self, area: &gtk::GLArea, mpv: Arc<Mpv>) -> bool {
        // Frees the old context of the swap before, if that is still there.
        area.make_current();
        let at = Instant::now();
        if !self.slots.promote() {
            return false;
        }
        // One left from that swap would be for this one's old context.
        self.jobs.clear();
        // Its last frame may be waiting for a `render` that will now draw the
        // other one, and until it is taken the old core can't stop.
        if let Some(old) = &self.slots.retiring {
            let _ = old.ctx.render_skip(false);
        }
        self.standby_gone();
        self.mpv = Some(mpv);
        self.promoted = Some(at);
        if debug_enabled() {
            self.gaps.promoted = Some(at);
        }
        area.queue_render();
        true
    }

    /// See [`Job::Retire`].
    fn retire_old(&mut self, area: &gtk::GLArea) {
        let Some(slot) = self.slots.retiring.take() else { return };
        area.make_current();
        let started = Instant::now();
        free_slot(slot);
        hand_over_log(&format!("old render context freed in {} ms", started.elapsed().as_millis()));
    }

    /// [`Surface::drop_standby`] on the GLArea backend.
    fn drop_standby(&mut self, area: &gtk::GLArea) {
        self.jobs.standby_gone();
        let Some(slot) = self.slots.standby.take() else { return };
        area.make_current();
        free_slot(slot);
        self.standby_gone();
        hand_over_log("standby dropped");
    }
}

/// Do the first of [`Video::jobs`], if there is one left.
fn do_job(area: &gtk::GLArea) {
    UI.with(|ui| {
        let Ok(ui) = ui.try_borrow() else { return };
        let Some(ui) = ui.as_ref() else { return };
        let Ok(mut v) = ui.video.try_borrow_mut() else { return };
        v.asked = None;
        match v.jobs.next() {
            Some(Job::Attach(NewStandby { mpv, reply })) => {
                let _ = reply.send(v.attach_standby(area, mpv));
            }
            Some(Job::Warm) => v.warm_up(area),
            Some(Job::Retire) => v.retire_old(area),
            None => {}
        }
    });
}

/// How tall the video widget should be, expressed as what it leaves *clear*
/// rather than as an absolute height.
///
/// The absolute height cannot come from the caller. `inner_size()` on the
/// Tauri window is the whole client area including the client-side title bar
/// — under GNOME Wayland that is 47 logical px the overlay never gets — so
/// sizing the widget to it silently covers the top of the player bar. Only the
/// *difference* between the window height and the height the caller asked for
/// is meaningful, and that difference is `trim`; the absolute size is anchored
/// to the overlay's own allocation, which is the real space available.
struct Layout {
    /// Logical px kept clear at the bottom of the overlay: the permanent
    /// player-bar reserve, plus in fullscreen the strip the revealed bar
    /// occupies.
    trim: Cell<i32>,
    /// Logical px of the fullscreen control strip alone — the part of `trim`
    /// that is cut *out of* the video rather than reserved below it. The
    /// subsurface backend adds it back to the widget's allocation to get the
    /// height mpv should fit to, so revealing the bar crops instead of
    /// re-fitting.
    bar_css: Cell<i32>,
    /// Last height requested, so an unchanged allocation queues nothing.
    requested: Cell<i32>,
    /// While the widget lives in the picture-in-picture window it fills it,
    /// and the overlay has nothing to say about its size.
    pip: Cell<bool>,
    /// Where a player card shows through the video (see `hole.rs`). Always
    /// `None` in picture-in-picture: nothing covers the page then.
    hole: Cell<Option<Hole>>,
}

impl Layout {
    /// The height `apply` asks for out of `avail`: the overlay less the trim,
    /// never below 1.
    fn want(&self, avail: i32) -> i32 {
        (avail - self.trim.get()).max(1)
    }

    /// `avail` is the overlay's logical height. Applied from an idle rather
    /// than inline: GTK discards a resize queued from inside allocation, and
    /// this runs from `size-allocate`.
    fn apply(self: &Rc<Self>, area: &gtk::Widget, avail: i32) {
        if self.pip.get() {
            return;
        }
        let want = self.want(avail);
        if debug_enabled() {
            eprintln!(
                "aquarium: layout: avail {avail} trim {} → want {want} (requested {}, allocated {})",
                self.trim.get(),
                self.requested.get(),
                area.allocated_height()
            );
        }
        if self.requested.get() == want {
            return;
        }
        self.requested.set(want);
        let area = area.clone();
        let me = self.clone();
        glib::idle_add_local_once(move || {
            if !me.pip.get() {
                if debug_enabled() {
                    eprintln!("aquarium: layout: set_size_request(-1, {})", me.requested.get());
                }
                area.set_size_request(-1, me.requested.get());
            }
        });
    }
}

/// The subsurface backend's main-thread state.
struct Wl {
    area: gtk::DrawingArea,
    thread: video_thread::Handle,
    globals: Arc<wl::Globals>,
    /// The subsurface the video is on right now, and the toplevel
    /// `wl_surface` it hangs off. Replaced whenever the widget finds itself
    /// in a different toplevel (picture-in-picture, and back).
    sub: Rc<RefCell<Option<Arc<wl::Subsurface>>>>,
    parent: Rc<Cell<*mut c_void>>,
    /// Last position sent, re-applied to a freshly created subsurface.
    last_pos: Rc<Cell<(i32, i32)>>,
}

enum Backend {
    Gl { area: gtk::GLArea },
    Wl(Wl),
}

struct Ui {
    overlay: gtk::Overlay,
    /// The video widget, whichever kind it is.
    widget: gtk::Widget,
    backend: Backend,
    pip_win: Option<gtk::Window>,
    video: Rc<RefCell<Video>>,
    layout: Rc<Layout>,
}

thread_local! {
    static UI: RefCell<Option<Ui>> = const { RefCell::new(None) };
}

/// Run `f` on the main thread with the UI, if it has been built.
fn with_ui<F: FnOnce(&mut Ui) + Send + 'static>(app: &AppHandle, f: F) {
    let _ = app.run_on_main_thread(move || {
        UI.with(|ui| {
            if let Some(ui) = ui.borrow_mut().as_mut() {
                f(ui);
            }
        })
    });
}

impl Ui {
    /// Make the GLArea's context current so GL objects can be freed, then drop
    /// them. Safe to call when the area was never realized. No-op on the
    /// subsurface backend, whose GL lives on the video thread.
    fn release_gl(&self) {
        if let Backend::Gl { area } = &self.backend {
            if area.is_realized() {
                area.make_current();
            }
            self.video.borrow_mut().release_gl();
        }
    }

    /// Build the render context outside the `render` signal, for
    /// [`Surface::attach`] on the GLArea backend. Returns whether it now
    /// exists.
    ///
    /// No-op until the GLArea is realized: `make_current()` cannot make a
    /// `GdkGLContext` current before GtkGLArea has created one, and the first
    /// GL call without one segfaults (Phase 0, finding 1). Once it is
    /// realized, though, "the context is current" is true anywhere on the main
    /// thread, not only inside the signal.
    fn ensure_render_ctx(&self) -> bool {
        let Backend::Gl { area } = &self.backend else {
            return false;
        };
        if !area.is_realized() || area.error().is_some() {
            return false;
        }
        area.make_current();
        build_render_ctx(area, &mut self.video.borrow_mut())
    }

    fn wl(&self) -> Option<&Wl> {
        match &self.backend {
            Backend::Wl(w) => Some(w),
            Backend::Gl { .. } => None,
        }
    }

    /// Make sure the video subsurface hangs off the toplevel the widget is
    /// in right now, creating a new one if the widget moved (picture-in-
    /// picture). Needs that toplevel realized, which every caller's toplevel
    /// is by the time it calls. The video thread takes over the new surface
    /// and destroys the old one.
    fn wl_ensure_subsurface(&self) {
        let Some(w) = self.wl() else { return };
        let Some(top) = self.widget.toplevel() else { return };
        let parent = toplevel_wl_surface(&top);
        if parent.is_null() {
            return;
        }
        if w.parent.get() == parent && w.sub.borrow().is_some() {
            return;
        }
        match wl::Subsurface::new(&w.globals, parent) {
            Ok(sub) => {
                let sub = Arc::new(sub);
                let (x, y) = w.last_pos.get();
                sub.set_position(x, y);
                if debug_enabled() {
                    let (sid, ssid) = sub.ids();
                    eprintln!(
                        "aquarium: video subsurface wl_surface#{sid}/wl_subsurface#{ssid} on toplevel {parent:?} at ({x},{y})"
                    );
                }
                w.parent.set(parent);
                *w.sub.borrow_mut() = Some(sub.clone());
                w.thread.send(Cmd::Surface(sub));
                // The position lands on the parent's next commit; a redraw
                // of the placeholder is what makes GTK commit.
                self.widget.queue_draw();
                // GTK allocates a toplevel's children before it maps it, and
                // GDK creates the `wl_surface` on map, so an allocation that
                // happened inside `show_all` on a fresh window had no parent
                // to be measured against and was dropped. Now there is one.
                // Coming back from picture-in-picture the widget has just
                // been unparented, which resets its allocation to 1×1, so
                // this sends nothing stale there.
                self.wl_push_geometry();
            }
            Err(e) => eprintln!("aquarium: video subsurface: {e}"),
        }
    }

    /// Send the widget's current allocation to the video thread as position
    /// and size. `size-allocate` does this by itself; this is for the moments
    /// (show, scale change) where the allocation may not change but the
    /// thread has forgotten it.
    fn wl_push_geometry(&self) {
        let Some(w) = self.wl() else { return };
        // In the app window the size is derived from the overlay, not read
        // off the widget: a hidden widget keeps the allocation of its last
        // session, and between sessions the window may have been resized or
        // — the common case — left fullscreen, where the last allocation was
        // the whole window with no bar strip trimmed off. Pushing that put a
        // full-window frame over the player bar at the start of a windowed
        // session; and with the opaque video covering all of GTK's surface,
        // Mutter withheld frame callbacks, GTK's frame clock froze, and the
        // allocation that would have corrected it never ran (see
        // `Cmd::Clip`). What `Layout::apply` will ask for is known now, so
        // ask the video thread for exactly that and let GTK's own pass land
        // as a no-op.
        let (origin, alloc) =
            intended_alloc(&self.layout, &self.widget, &self.overlay, &self.widget.allocation());
        if alloc.width() < 1 || alloc.height() < 1 {
            return;
        }
        wl_geometry_changed(w, &self.layout, &self.widget, origin, &alloc);
    }
}

/// The `wl_surface` of a toplevel widget (from `Widget::toplevel()`), or
/// null if it is not a realized, shown `gtk::Window` — GDK creates the
/// Wayland surface on show and destroys it on hide.
fn toplevel_wl_surface(top: &gtk::Widget) -> *mut c_void {
    if !top.is::<gtk::Window>() {
        return std::ptr::null_mut();
    }
    let Some(gw) = top.window() else {
        return std::ptr::null_mut();
    };
    let ptr = ToGlibPtr::<*mut gtk::gdk::ffi::GdkWindow>::to_glib_none(&gw).0 as *mut c_void;
    unsafe { gdk_wayland_window_get_wl_surface(ptr) }
}

/// The subsurface backend's reaction to the placeholder being allocated:
/// position the subsurface where the widget is, in toplevel-surface
/// coordinates, and tell the video thread the size.
///
/// Toplevel-widget coordinates *are* surface coordinates: the `GtkWindow`
/// widget is allocated the whole `wl_surface`, client-side shadow included
/// (Phase 0 confirmed the arithmetic: (26,60) in a 1332×809 surface for the
/// widget at the overlay's origin under a header bar).
/// `origin` is the widget whose (0, 0) is the video's top-left in the
/// toplevel: the video widget itself when `alloc` is its own allocation, the
/// overlay when `alloc` was derived from the overlay's instead.
fn wl_geometry_changed(
    w: &Wl,
    layout: &Layout,
    widget: &gtk::Widget,
    origin: &gtk::Widget,
    alloc: &gtk::Allocation,
) {
    if debug_enabled() {
        eprintln!(
            "aquarium: layout: placeholder allocated {}x{}+{}+{}",
            alloc.width(),
            alloc.height(),
            alloc.x(),
            alloc.y()
        );
    }
    // GTK's "not allocated yet" placeholder allocation is 1×1 at (-1,-1),
    // and the pass that puts the widget back under the overlay after
    // picture-in-picture allocates it full-width by 1 tall before the height
    // request lands. Neither is a size worth a buffer.
    if alloc.width() <= 1 || alloc.height() <= 1 {
        return;
    }
    let Some(top) = widget.toplevel() else { return };
    // The size only means something against the toplevel it was measured
    // in; the video thread matches it to the subsurface on that toplevel.
    let parent = toplevel_wl_surface(&top);
    if parent.is_null() {
        return;
    }
    let (x, y) = origin
        .translate_coordinates(&top, 0, 0)
        .unwrap_or((alloc.x(), alloc.y()));
    let scale = widget.scale_factor().max(1);
    let size = Size {
        w_css: alloc.width().max(1),
        full_h_css: alloc.height().max(1) + layout.bar_css.get(),
        vis_h_css: alloc.height().max(1),
        scale,
    };
    if debug_enabled() && w.last_pos.get() != (x, y) {
        eprintln!(
            "aquarium: video widget {}x{}+{}+{} → subsurface at ({x},{y}), fit height {} css, scale {scale}",
            alloc.width(),
            alloc.height(),
            alloc.x(),
            alloc.y(),
            size.full_h_css
        );
    }
    w.last_pos.set((x, y));
    if let Some(sub) = w.sub.borrow().as_ref() {
        sub.set_position(x, y);
    }
    w.thread.send(Cmd::Resize {
        size,
        parent: parent as usize,
    });
    widget.queue_draw();
}

// ------------------------------------------------------------------- Surface

#[derive(Clone, Copy)]
struct Geom {
    /// Physical height of the window's inner area, as the caller measured it.
    win_h: u32,
    /// Physical height the caller wants the video to occupy out of it.
    h: u32,
    /// Physical pixels of the fullscreen control strip cut out of the bottom.
    bar: u32,
}

impl Geom {
    /// Logical px the video leaves clear at the bottom (the player-bar
    /// reserve plus the revealed fullscreen strip), and of that the strip
    /// alone. Physical px in, logical px out.
    fn trims(&self, scale: i32) -> (i32, i32) {
        let trim = self.win_h.saturating_sub(self.h) as i32 + self.bar as i32;
        (trim / scale, self.bar as i32 / scale)
    }

    /// Fullscreen with the controls tucked away: the pointer is hidden.
    fn hides_cursor(&self) -> bool {
        self.h >= self.win_h && self.bar == 0
    }
}

pub struct Surface {
    app: AppHandle,
    geom: Mutex<Geom>,
    /// Id of the playback session currently owning the surface, 0 for none.
    /// A finished session must not tear down a surface a newer one just took.
    session: AtomicU64,
    next_session: AtomicU64,
    pip: AtomicBool,
    /// The open player card, as the page last reported it; kept through
    /// picture-in-picture, where it isn't applied.
    hole: Mutex<Option<Hole>>,
    on_pip_close: Mutex<Option<Arc<dyn Fn() + Send + Sync>>>,
}

pub struct SurfaceShared(pub Option<Arc<Surface>>);

/// Which backend to build, and why not the other one.
fn choose_backend() -> Result<Arc<wl::Globals>, String> {
    if std::env::var("AQUARIUM_VIDEO_BACKEND").as_deref() == Ok("gl") {
        return Err("AQUARIUM_VIDEO_BACKEND=gl".into());
    }
    let display = gtk::gdk::Display::default().ok_or("no GDK display")?;
    if !display.type_().name().contains("Wayland") {
        return Err(format!("{} session", display.type_().name()));
    }
    if !wl::available() {
        return Err("libwayland-client unavailable".into());
    }
    if !egl::available() {
        return Err("libEGL / libwayland-egl unavailable".into());
    }
    let dpy: *mut c_void =
        ToGlibPtr::<*mut gtk::gdk::ffi::GdkDisplay>::to_glib_none(&display).0 as *mut c_void;
    let wl_display = unsafe { gdk_wayland_display_get_wl_display(dpy) };
    let globals = wl::Globals::new(wl_display)?;
    if !globals.has_viewporter() {
        // The fullscreen bar reveal needs the crop; without it the GLArea's
        // blit is the only way to keep the picture pinned.
        return Err("compositor has no wp_viewporter".into());
    }
    Ok(Arc::new(globals))
}

/// Give the surface to a new playback session: every later
/// [`release_session`] by an older one is refused.
fn claim_session(next: &AtomicU64, owner: &AtomicU64) -> u64 {
    let id = next.fetch_add(1, Ordering::SeqCst) + 1;
    owner.store(id, Ordering::SeqCst);
    id
}

/// Give the surface up, if `id` is still the session that has it.
fn release_session(owner: &AtomicU64, id: u64) -> bool {
    owner.compare_exchange(id, 0, Ordering::SeqCst, Ordering::SeqCst).is_ok()
}

impl Surface {
    /// Build the widget tree. Must run on the main thread, after Tauri has
    /// created the window — i.e. from `setup()`.
    pub fn new(window: &tauri::WebviewWindow) -> Result<Arc<Self>, String> {
        // libmpv refuses to be created under a non-C LC_NUMERIC: `mpv_create()`
        // just returns NULL and prints one line to stderr. The mpv *binary*
        // does this for itself; in-process it is ours, and it has to happen
        // after GTK has set the locale from the environment — which by here it
        // has. Phase 2 creates the handle; this is the last safe moment before.
        unsafe {
            libc::setlocale(libc::LC_NUMERIC, c"C".as_ptr());
        }

        // Both backends hand mpv GL through libepoxy.
        if !gl::available() {
            return Err("no usable GL entry points (libepoxy missing?)".into());
        }

        let vbox = window
            .default_vbox()
            .map_err(|e| format!("no GTK vbox: {e}"))?;
        let children = vbox.children();
        // wry packs the webview into the vbox expanding; a menu bar, if there
        // is one, is packed before it. Match by type so the order cannot
        // matter, and fall back to the last child.
        let webview = children
            .iter()
            .find(|c| c.type_().name().contains("WebView"))
            .or_else(|| children.last())
            .cloned()
            .ok_or("window has no webview child")?;

        // tauri-runtime-wry connects `button-press-event` and `touch-event`
        // handlers on the webview (`undecorated_resizing::attach_resize_handler`,
        // click-to-resize for undecorated windows — a feature this app never
        // uses, since it ships with ordinary window decorations) unconditionally
        // on every Linux build, before this constructor ever runs. Both walk
        // `webview.parent().parent()`, unwrap a downcast of that to `GtkWindow`,
        // and only *then* check whether the window is undecorated. Nesting the
        // overlay inside tao's vbox added a third hop, so the walk landed on the
        // vbox and the first click reaching the page aborted the process;
        // stripping the click handler by signal id moved the abort to the first
        // touchscreen tap (the touch handler is a separate connection, and the
        // same signal carries wry's own back/forward mouse-button synthesis, so
        // matching by id is the wrong tool anyway). Instead the overlay takes
        // the vbox's place as the window's one child, the walk ends on the
        // window as wry expects, and both handlers become the no-ops they were
        // always meant to be here. The orphaned vbox is only ever used by tauri
        // for a menu bar, which this app has none of.
        let gtk_win = window
            .gtk_window()
            .map_err(|e| format!("no GTK window: {e}"))?;
        let overlay = gtk::Overlay::new();
        vbox.remove(&webview);
        gtk_win.remove(&vbox);
        overlay.add(&webview);
        gtk_win.add(&overlay);
        overlay.show();

        // Test hook: AQUARIUM_TEST_INPUT=1 fires a synthetic left click and a
        // touch-begin at the webview two seconds in, through the same signals
        // real input arrives on, so wry's handlers above run against this
        // widget tree. Handlers of our own, connected last so they run after
        // wry's, swallow the events before WebKit's class handler sees them.
        // The old tree aborted here; the log line proves the new one doesn't.
        if std::env::var_os("AQUARIUM_TEST_INPUT").is_some() {
            let webview = webview.clone();
            glib::timeout_add_local_once(std::time::Duration::from_secs(2), move || {
                webview.connect_button_press_event(|_, _| glib::Propagation::Stop);
                webview.connect_touch_event(|_, _| glib::Propagation::Stop);
                let click = gdk::Event::new(gdk::EventType::ButtonPress);
                unsafe {
                    (*(click.as_ptr() as *mut gdk::ffi::GdkEventButton)).button = 1;
                }
                let touch = gdk::Event::new(gdk::EventType::TouchBegin);
                let a = webview.emit_by_name::<bool>("button-press-event", &[&click]);
                let b = webview.emit_by_name::<bool>("touch-event", &[&touch]);
                eprintln!("aquarium: test input: click={a} touch={b} — survived");
            });
        }

        let video = Rc::new(RefCell::new(Video {
            mpv: None,
            slots: Slots::new(),
            jobs: Jobs::new(),
            promoted: None,
            gaps: Gaps::default(),
            asked: None,
            off: None,
            full: 0,
        }));

        // The video thread comes up before the widget is chosen, so a machine
        // where EGL fails on the thread still gets the GLArea.
        let wl_thread = match choose_backend() {
            Ok(globals) => match video_thread::Handle::spawn(globals.clone()) {
                Ok(thread) => Some((globals, thread)),
                Err(e) => {
                    eprintln!("aquarium: video backend: GtkGLArea ({e})");
                    None
                }
            },
            Err(why) => {
                eprintln!("aquarium: video backend: GtkGLArea ({why})");
                None
            }
        };

        let (widget, backend): (gtk::Widget, Backend) = match wl_thread {
            Some((globals, thread)) => {
                eprintln!("aquarium: video backend: Wayland subsurface");
                let area = gtk::DrawingArea::new();
                // A GdkWindow of its own, like the GLArea has: for the cursor
                // below and so its events are its own rather than the
                // overlay's.
                area.set_has_window(true);
                (
                    area.clone().upcast(),
                    Backend::Wl(Wl {
                        area,
                        thread,
                        globals,
                        sub: Rc::new(RefCell::new(None)),
                        parent: Rc::new(Cell::new(std::ptr::null_mut())),
                        last_pos: Rc::new(Cell::new((0, 0))),
                    }),
                )
            }
            None => {
                let area = gtk::GLArea::new();
                area.set_auto_render(false);
                area.set_has_depth_buffer(false);
                area.set_has_stencil_buffer(false);
                (area.clone().upcast(), Backend::Gl { area })
            }
        };

        // The overlay child's rectangle, the analogue of the old
        // `configure_window` on the X11 child. `get-child-position` is not
        // needed for it — and is not enough on its own: gtk-rs 0.18 does not
        // bind it, and GTK falls back to the child's natural size (0 for a
        // GLArea) on allocation passes where it is not re-emitted.
        widget.set_halign(gtk::Align::Fill);
        widget.set_valign(gtk::Align::Start);
        widget.set_hexpand(true);
        // `show_all` on the toplevel must not reveal the video before anything
        // is playing; visibility is ours to drive.
        widget.set_no_show_all(true);
        // Under X11 the embedded child window had keyboard/mouse input for
        // free; a GTK widget gets plain GTK events instead, which
        // `connect_input` translates into the same commands a real mpv window
        // would produce.
        widget.set_can_focus(true);
        widget.add_events(
            gtk::gdk::EventMask::POINTER_MOTION_MASK
                | gtk::gdk::EventMask::BUTTON_PRESS_MASK
                | gtk::gdk::EventMask::BUTTON_RELEASE_MASK
                | gtk::gdk::EventMask::SCROLL_MASK
                | gtk::gdk::EventMask::SMOOTH_SCROLL_MASK
                | gtk::gdk::EventMask::KEY_PRESS_MASK
                | gtk::gdk::EventMask::KEY_RELEASE_MASK,
        );
        overlay.add_overlay(&widget);

        // A widget with no cursor of its own inherits the toplevel's, which is
        // whatever GTK last set — the resize arrows from a window edge, or a
        // hand from the page. Over the video that reads as "this is all
        // clickable", which it isn't.
        widget.connect_realize(|a| {
            if let (Some(win), Some(display)) = (a.window(), gtk::gdk::Display::default()) {
                if let Some(cursor) = gtk::gdk::Cursor::from_name(&display, "default") {
                    win.set_cursor(Some(&cursor));
                }
            }
        });

        connect_input(&widget, video.clone());

        // The overlay's own allocation is the only honest measure of the space
        // the video can have; re-derive the height request from it on every
        // layout pass. `get-child-position` would not do instead: gtk-rs 0.18
        // does not bind it, and GTK falls back to the child's natural size —
        // zero, for a GLArea — on passes where it is not re-emitted.
        let layout = Rc::new(Layout {
            trim: Cell::new(0),
            bar_css: Cell::new(0),
            requested: Cell::new(-1),
            pip: Cell::new(false),
            hole: Cell::new(None),
        });
        {
            let widget = widget.clone();
            let layout = layout.clone();
            overlay.connect_size_allocate(move |_, alloc| layout.apply(&widget, alloc.height()));
        }

        match &backend {
            Backend::Gl { area } => {
                connect_gl_backend(area, &overlay, &webview, video.clone(), &layout);
            }
            Backend::Wl(w) => {
                connect_wl_backend(w, &layout, &overlay);
            }
        }

        let surface = Arc::new(Surface {
            app: window.app_handle().clone(),
            geom: Mutex::new(Geom { win_h: 1, h: 1, bar: 0 }),
            session: AtomicU64::new(0),
            next_session: AtomicU64::new(0),
            pip: AtomicBool::new(false),
            hole: Mutex::new(None),
            on_pip_close: Mutex::new(None),
        });

        if debug_enabled() {
            eprintln!("aquarium: video surface widget tree:");
            dump_tree(gtk_win.upcast_ref::<gtk::Widget>(), 0);
        }

        UI.with(|slot| {
            *slot.borrow_mut() = Some(Ui {
                overlay,
                widget,
                backend,
                pip_win: None,
                video,
                layout,
            });
        });
        Ok(surface)
    }

    /// Hand the surface the mpv handle it should render, and block until the
    /// render context actually exists.
    ///
    /// The wait is not politeness. mpv initialises `vo=libmpv` while it opens
    /// the file, and a render context that is not there by then means it gives
    /// up on video for that file entirely — "Error opening/initializing the
    /// selected video_out (--vo) device", then "Video: no video", with the
    /// audio playing on as if nothing were wrong. Building the context on the
    /// first `render` signal (Phase 1) leaves whether that signal beats
    /// `loadfile` to chance; on native Wayland it loses. So the caller waits
    /// here, and only then loads a file.
    ///
    /// Must not be called from the GTK main thread — it is that thread the
    /// wait is waiting on.
    pub fn attach(&self, mpv: Arc<Mpv>) -> Result<(), String> {
        let (wl_tx, wl_rx) = std::sync::mpsc::channel::<Result<(), String>>();
        with_ui(&self.app, move |ui| {
            ui.release_gl();
            ui.video.borrow_mut().mpv = Some(mpv.clone());
            match &ui.backend {
                Backend::Gl { area } => area.queue_render(),
                Backend::Wl(w) => {
                    ui.wl_ensure_subsurface();
                    w.thread.send(Cmd::Attach { mpv, reply: wl_tx });
                }
            }
        });
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2);
        loop {
            // Subsurface backend: the thread answers once the context exists.
            match wl_rx.try_recv() {
                Ok(r) => return r,
                Err(std::sync::mpsc::TryRecvError::Empty) => {}
                // The sender was dropped without a reply: GLArea backend, or
                // the UI is gone.
                Err(std::sync::mpsc::TryRecvError::Disconnected) => {}
            }
            let (tx, rx) = std::sync::mpsc::channel();
            with_ui(&self.app, move |ui| {
                let ready = match &ui.backend {
                    Backend::Gl { area } => {
                        let ready = ui.ensure_render_ctx();
                        if !ready {
                            // Not realized yet. Asking for a frame is what
                            // gets it there, and the signal builds the
                            // context too.
                            area.queue_render();
                        }
                        Some(ready)
                    }
                    Backend::Wl(_) => None,
                };
                let _ = tx.send(ready);
            });
            if let Ok(Some(true)) = rx.recv_timeout(std::time::Duration::from_millis(250)) {
                return Ok(());
            }
            if let Ok(r) = wl_rx.try_recv() {
                return r;
            }
            if std::time::Instant::now() >= deadline {
                return Err("video surface did not come up".into());
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
    }

    pub fn detach(&self) {
        with_ui(&self.app, |ui| {
            ui.release_gl();
            if let Some(w) = ui.wl() {
                w.thread.send(Cmd::Detach);
            }
            ui.video.borrow_mut().mpv = None;
        });
    }

    // ---------- Handing over to a second core ----------

    /// Give a second core a render context behind the playing one, so it can
    /// load a file (which it must not do before this returns `Ok`, as with
    /// [`Surface::attach`]) and be swapped in by
    /// [`Surface::promote_standby`]. The playing picture is not touched.
    ///
    /// Must not be called from the GTK main thread, which does the work on the
    /// GLArea backend and passes it on on the other.
    pub fn attach_standby(&self, mpv: Arc<Mpv>) -> Result<(), String> {
        let (reply, rx) = std::sync::mpsc::channel();
        with_ui(&self.app, move |ui| match &ui.backend {
            Backend::Wl(w) => w.thread.send(Cmd::Standby { mpv, reply }),
            Backend::Gl { area } => ui.video.borrow_mut().after_a_frame(area, Job::Attach(NewStandby { mpv, reply })),
        });
        rx.recv_timeout(std::time::Duration::from_secs(2)).unwrap_or_else(|_| {
            // It may still come up; nobody would be there to use it.
            self.drop_standby();
            Err("standby render context did not come up".into())
        })
    }

    /// Show the standby's picture from this frame on, and send the keyboard
    /// and pointer to `mpv`, its core. The old core's render context is kept
    /// until [`Surface::retire_old`].
    ///
    /// `false` means there was no standby, or no answer within 500 ms. In the
    /// second case the swap may still happen, so give the whole hand-over up
    /// with a fresh [`Surface::attach`], which clears every context.
    ///
    /// Must not be called from the GTK main thread.
    pub fn promote_standby(&self, mpv: Arc<Mpv>) -> bool {
        let (reply, rx) = std::sync::mpsc::channel();
        let core = mpv.clone();
        with_ui(&self.app, move |ui| match &ui.backend {
            Backend::Wl(w) => w.thread.send(Cmd::Promote { reply }),
            Backend::Gl { area } => {
                let _ = reply.send(ui.video.borrow_mut().promote_standby(area, core));
            }
        });
        let swapped = rx.recv_timeout(std::time::Duration::from_millis(500)).unwrap_or(false);
        if swapped {
            with_ui(&self.app, move |ui| ui.video.borrow_mut().mpv = Some(mpv));
        }
        swapped
    }

    /// Free the render context a promote replaced. Only once its core has
    /// been sent `stop` and has closed its video output: freeing it while that core
    /// still plays holds the picture up for a quarter of a second.
    pub fn retire_old(&self) {
        with_ui(&self.app, |ui| match &ui.backend {
            Backend::Wl(w) => w.thread.send(Cmd::Retire),
            Backend::Gl { area } => ui.video.borrow_mut().after_a_frame(area, Job::Retire),
        });
    }

    /// Free the standby's render context: the move was given up.
    pub fn drop_standby(&self) {
        with_ui(&self.app, |ui| match &ui.backend {
            Backend::Wl(w) => w.thread.send(Cmd::DropStandby),
            Backend::Gl { area } => ui.video.borrow_mut().drop_standby(area),
        });
    }

    /// Take the surface over for a new session exactly as it is, so the old
    /// session's [`Surface::hide_if`] does nothing. Not [`Surface::show`],
    /// which starts from a windowed picture with no fullscreen bar.
    pub fn adopt_session(&self) -> u64 {
        claim_session(&self.next_session, &self.session)
    }

    /// Reveal the surface at the given geometry and take ownership of it for a
    /// new playback session. The returned id is what [`Surface::hide_if`]
    /// checks, so a session that ends after a newer one started cannot tear
    /// down the newer one's surface.
    pub fn show(&self, _x: i16, _y: i16, _w: u16, h: u16) -> Result<u64, String> {
        let id = self.next_session.fetch_add(1, Ordering::SeqCst) + 1;
        let geom = Geom {
            win_h: self.window_inner_h(h),
            h: h as u32,
            bar: 0,
        };
        *self.geom.lock().unwrap() = geom;
        self.session.store(id, Ordering::SeqCst);
        let in_pip = self.pip.load(Ordering::SeqCst);
        with_ui(&self.app, move |ui| {
            if !in_pip {
                apply_geom(ui, geom);
            }
            ui.widget.show();
            match &ui.backend {
                Backend::Gl { area } => area.queue_render(),
                Backend::Wl(w) => {
                    ui.wl_ensure_subsurface();
                    w.thread.send(Cmd::Show);
                    // The allocation may not change from the last session;
                    // the thread forgot it on Hide.
                    ui.wl_push_geometry();
                }
            }
            // Match the X11 child window, which had input for free as soon as
            // playback started rather than only after the user clicked it.
            ui.widget.grab_focus();
        });
        Ok(id)
    }

    pub fn resize(&self, _x: i16, _y: i16, _w: u16, h: u16) {
        let win_h = self.window_inner_h(h);
        let geom = {
            let mut g = self.geom.lock().unwrap();
            g.win_h = win_h;
            g.h = h as u32;
            *g
        };
        if self.pip.load(Ordering::SeqCst) {
            return;
        }
        with_ui(&self.app, move |ui| apply_geom(ui, geom));
    }

    /// Hide the bottom `bar` physical pixels of the video without moving the
    /// picture. mpv keeps rendering at the full height; the widget shrinks,
    /// and either the GLArea blits only the rows above the strip out of an
    /// offscreen buffer, or the compositor crops the subsurface to them.
    /// `w` and `h` are accepted for symmetry with the geometry the caller
    /// just computed; the height that matters is the one `resize` stored.
    pub fn set_bottom_clip(&self, _w: u16, _h: u16, bar: u32) {
        let geom = {
            let mut g = self.geom.lock().unwrap();
            g.bar = bar;
            *g
        };
        if self.pip.load(Ordering::SeqCst) {
            return;
        }
        with_ui(&self.app, move |ui| {
            apply_geom(ui, geom);
            // Subsurface backend: crop right away as well. GTK's layout may
            // be frozen while the video covers its surface (see
            // `Cmd::Clip`); the crop is what unfreezes it.
            if let Backend::Wl(w) = &ui.backend {
                let scale = ui.widget.scale_factor().max(1);
                w.thread.send(Cmd::Clip {
                    bar_css: geom.bar as i32 / scale,
                });
            }
        });
    }

    /// Leave the picture out of `hole`, where the page is showing a player
    /// card, or fill it in again. Clicks there go to the page.
    pub fn set_hole(&self, hole: Option<Hole>) {
        *self.hole.lock().unwrap() = hole;
        if self.pip.load(Ordering::SeqCst) {
            return;
        }
        with_ui(&self.app, move |ui| apply_hole(ui, hole));
    }

    /// Hide only if `id` is still the current session.
    pub fn hide_if(&self, id: u64) {
        if release_session(&self.session, id) {
            self.hide_now();
        }
    }

    fn hide_now(&self) {
        with_ui(&self.app, |ui| {
            ui.release_gl();
            if let Some(w) = ui.wl() {
                w.thread.send(Cmd::Hide);
            }
            ui.widget.hide();
        });
    }

    /// The window's inner height in physical px — the same measurement the
    /// caller used to compute the geometry it is passing. Only the difference
    /// between the two is used, so a resize landing between the two reads
    /// costs at most one frame at the old trim, which the overlay's next
    /// `size-allocate` corrects.
    fn window_inner_h(&self, at_least: u16) -> u32 {
        self.app
            .get_webview_window("main")
            .and_then(|w| w.inner_size().ok())
            .map(|s| s.height)
            .unwrap_or(at_least as u32)
            .max(at_least as u32)
    }

    pub fn has_surface(&self) -> bool {
        self.session.load(Ordering::SeqCst) != 0
    }

    // ---------- Picture in picture ----------

    pub fn is_pip(&self) -> bool {
        self.pip.load(Ordering::SeqCst)
    }

    /// Move the running video out into a small always-on-top window of its
    /// own. The *widget* moves, not the stream: mpv's playback core never
    /// learns about it, so nothing restarts and nothing buffers.
    ///
    /// GLArea backend: GTK unrealizes the GLArea on the way across and
    /// destroys its `GdkGLContext` with it, so the render context is freed
    /// here and rebuilt on the first frame in its new home. Subsurface
    /// backend: a `wl_subsurface` cannot change parent, so a new one is made
    /// on the floating window's surface and the video thread moves its EGL
    /// window over; the render context is not rebuilt.
    pub fn enter_pip(&self) -> Result<(), String> {
        if self.is_pip() {
            return Ok(());
        }
        if !self.has_surface() {
            return Err("no video surface to move".into());
        }
        self.pip.store(true, Ordering::SeqCst);
        let on_close = self.on_pip_close.lock().unwrap().clone();
        let app = self.app.clone();
        with_ui(&self.app, move |ui| {
            apply_hole(ui, None);
            ui.release_gl();
            ui.overlay.remove(&ui.widget);

            let win = gtk::Window::new(gtk::WindowType::Toplevel);
            win.set_title(PIP_TITLE);
            win.set_default_size(PIP_W, PIP_H);
            win.set_keep_above(true);
            // The picture fills whatever size the user drags the window to;
            // no height request applies here.
            ui.layout.pip.set(true);
            ui.layout.requested.set(-1);
            // No bar to reserve inside the floating window: the picture fits
            // exactly what the widget is allocated.
            ui.layout.bar_css.set(0);
            // `Video::full` is still the windowed frame's unclipped height —
            // e.g. an 800px-tall app window — from the last `apply_geom` before
            // this call, and nothing in the pip path updates it (`set_bottom_clip`
            // and `resize_video_surface` both bail out while `is_pip()` is true).
            // Left alone, the render callback's `clip = full - visible` comes out
            // huge against the ~270px pip window, so every frame blits a thin
            // strip off the *bottom* of a full-window-height offscreen render
            // instead of the whole picture — the floating window shows a sliver
            // of video, not the frame. Zeroing it here makes `full.max(visible)`
            // track whatever height the pip window actually has, for every frame
            // of the session, so nothing gets clipped — there is no bar to
            // reserve inside the floating window in the first place.
            ui.video.borrow_mut().full = 0;
            ui.widget.set_halign(gtk::Align::Fill);
            ui.widget.set_valign(gtk::Align::Fill);
            ui.widget.set_vexpand(true);
            ui.widget.set_size_request(-1, -1);
            win.add(&ui.widget);

            // Closing the floating window has to put the picture back *and*
            // tell the frontend, or the player bar's button still reads "in
            // PiP". Handling the event ourselves (rather than letting GTK
            // destroy the window) is what keeps the widget alive.
            {
                let app = app.clone();
                let on_close = on_close.clone();
                win.connect_delete_event(move |_, _| {
                    leave_pip_on_main(&app);
                    if let Some(f) = &on_close {
                        f();
                    }
                    glib::Propagation::Stop
                });
            }
            win.show_all();
            ui.widget.show();
            ui.pip_win = Some(win);
            // The floating window is realized now: hang a new subsurface off
            // it. Its first allocation positions and sizes the video.
            ui.wl_ensure_subsurface();
        });
        Ok(())
    }

    /// Bring the picture back into the app window and close the floating one.
    /// The caller puts the surface back at the right geometry afterwards.
    pub fn leave_pip(&self) {
        if !self.pip.swap(false, Ordering::SeqCst) {
            return;
        }
        let geom = *self.geom.lock().unwrap();
        let hole = *self.hole.lock().unwrap();
        with_ui(&self.app, move |ui| {
            restore_from_pip(ui);
            apply_geom(ui, geom);
            apply_hole(ui, hole);
        });
    }

    /// Register what to run when the floating window is closed from its own
    /// title bar — the one thing only the window manager can tell us. It runs
    /// after the picture is already back in the app window.
    pub fn watch_pip(self: &Arc<Self>, on_close: impl Fn() + Send + Sync + 'static) {
        *self.on_pip_close.lock().unwrap() = Some(Arc::new(on_close));
    }
}

/// Is the video widget on screen inside the main window's overlay — i.e. over
/// the page, as opposed to hidden or in the picture-in-picture window?
fn video_covers(overlay: &gtk::Overlay, area: &gtk::GLArea) -> bool {
    area.is_mapped() && area.parent().as_ref() == Some(overlay.upcast_ref::<gtk::Widget>())
}

/// Stop GTK repainting what the video hides. GLArea backend only: on the
/// subsurface backend nothing invalidates the video rectangle per frame, so
/// there is nothing to suppress.
///
/// Every video frame invalidates the video widget's rectangle, and GTK then
/// redraws *everything* under that rectangle before blitting the frame over
/// it: the webview composites its full-window frame through cairo (a 21 MB
/// pixman pass at 2880×1920), and the toplevel fills its background under
/// that. Neither pixel survives the blit. Profiled at 55% and 18% of the main
/// thread respectively — three quarters of the app's CPU while a film played.
///
/// The webview's `GdkWindow` gets a shape that excludes the video rectangle,
/// so its draw handler sees an empty clip and paints nothing; the shape is
/// lifted the moment the video stops covering it (hidden, or moved to the
/// picture-in-picture window) — a stale shape would leave the top of the page
/// blank. The toplevel's own fill is skipped with `app_paintable`, but only
/// in fullscreen: in a window GTK draws the client-side decoration in the
/// same pass and would drop the shadow with it. Fullscreen has no decoration,
/// and the webview and video widget between them cover every pixel.
fn sync_webview_clip(overlay: &gtk::Overlay, area: &gtk::GLArea, hole: Option<Hole>) {
    let covering = video_covers(overlay, area);
    let Some(webview) = overlay.child() else { return };
    if let Some(win) = webview.window() {
        if covering {
            let wv = webview.allocation();
            let va = area.allocation();
            let shape = gtk::cairo::Region::create_rectangle(&gtk::cairo::RectangleInt::new(
                0,
                0,
                wv.width(),
                wv.height(),
            ));
            let _ = shape.subtract_rectangle(&gtk::cairo::RectangleInt::new(
                va.x() - wv.x(),
                va.y() - wv.y(),
                va.width(),
                va.height(),
            ));
            // A player card is on the page and shows through the video.
            if let Some((x, y, w, h)) = hole.map(|h| h.bounds()) {
                let _ = shape.union_rectangle(&gtk::cairo::RectangleInt::new(x, y, w, h));
            }
            win.shape_combine_region(Some(&shape), 0, 0);
        } else {
            win.shape_combine_region(None, 0, 0);
        }
    }
    if let Some(top) = overlay.toplevel() {
        let fullscreen = top
            .window()
            .map(|w| w.state().contains(gtk::gdk::WindowState::FULLSCREEN))
            .unwrap_or(false);
        top.set_app_paintable(covering && fullscreen);
    }
}

/// Everything the GLArea backend hooks up beyond the shared widget setup.
fn connect_gl_backend(
    area: &gtk::GLArea,
    overlay: &gtk::Overlay,
    webview: &gtk::Widget,
    video: Rc<RefCell<Video>>,
    layout: &Rc<Layout>,
) {
    connect_render(area, video.clone(), layout.clone());

    // Free everything GL-shaped while the context that made it still
    // exists. `unrealize` is RUN_LAST, so this runs before GtkGLArea's own
    // handler drops the GdkGLContext — the last moment `make_current` can
    // succeed. Without it, quitting mid-playback aborted the process:
    // the window is torn down first, `RunEvent::Exit` stops the player
    // after, and freeing the render context then has libmpv issue GL
    // calls that libepoxy can't resolve without a current context
    // (`epoxy_get_proc_address: Assertion ... Couldn't find current GLX
    // or EGL context`). Also covers the picture-in-picture moves, which
    // reparent the widget and unrealize it on the way.
    {
        let video = video.clone();
        area.connect_unrealize(move |a| {
            let Ok(mut v) = video.try_borrow_mut() else { return };
            if v.slots.is_empty() && v.off.is_none() {
                return;
            }
            a.make_current();
            v.release_gl();
        });
    }

    // Keep the webview from painting under the video — see
    // `sync_webview_clip`. Every allocation pass of the video widget, its
    // unmap (hide, or being lifted out for picture-in-picture), and the
    // toplevel going in or out of fullscreen are the moments the answer
    // can change.
    {
        let overlay = overlay.clone();
        let layout = layout.clone();
        area.connect_size_allocate(move |a, _| sync_webview_clip(&overlay, a, layout.hole.get()));
    }
    {
        let overlay = overlay.clone();
        let layout = layout.clone();
        area.connect_unmap(move |a| sync_webview_clip(&overlay, a, layout.hole.get()));
    }
    if let Some(top) = overlay.toplevel() {
        let overlay = overlay.clone();
        let area = area.clone();
        let layout = layout.clone();
        top.connect_window_state_event(move |_, _| {
            sync_webview_clip(&overlay, &area, layout.hole.get());
            glib::Propagation::Proceed
        });
    }
    // The shape above narrows what GDK considers visible; this is the
    // guarantee. GTK's draw pass clips a child window to its rectangle,
    // not its shape, so WebKit can still be handed the video rectangle
    // and composite its whole frame into it. A user handler on `draw`
    // runs before WebKit's own, and returning Stop is the one thing that
    // keeps that composite from happening at all. Refuse only a clip
    // that lies entirely under the video, and let one paint a second
    // through even then: WebKit acknowledges a web frame to its render
    // process from inside its draw handler, and a page never painted is a
    // page whose frames are never released.
    {
        let overlay = overlay.clone();
        let area = area.clone();
        let layout = layout.clone();
        let last_paint = Cell::new(std::time::Instant::now() - std::time::Duration::from_secs(10));
        webview.connect_draw(move |wv, cr| {
            // With a player card open the page shows through the video.
            if layout.hole.get().is_some() || !video_covers(&overlay, &area) {
                return glib::Propagation::Proceed;
            }
            let Ok((x1, y1, x2, y2)) = cr.clip_extents() else {
                return glib::Propagation::Proceed;
            };
            let wa = wv.allocation();
            let va = area.allocation();
            let (vx, vy) = ((va.x() - wa.x()) as f64, (va.y() - wa.y()) as f64);
            let (vw, vh) = (va.width() as f64, va.height() as f64);
            let under_video = x1 >= vx && y1 >= vy && x2 <= vx + vw && y2 <= vy + vh;
            if !under_video {
                return glib::Propagation::Proceed;
            }
            if last_paint.get().elapsed() < std::time::Duration::from_secs(1) {
                return glib::Propagation::Stop;
            }
            last_paint.set(std::time::Instant::now());
            glib::Propagation::Proceed
        });
    }
}

/// Everything the subsurface backend hooks up beyond the shared widget
/// setup: the placeholder's paint, and geometry to the video thread.
/// The geometry the video should have right now: the widget's own allocation
/// in picture-in-picture (it fills that window), else the overlay's minus the
/// trim `Layout::apply` asks for — which is what the widget's allocation *will*
/// be once GTK's layout catches up. After a state change it has not: a hidden
/// widget keeps its last session's allocation (a full fullscreen window's,
/// say), GTK re-allocates it at that stale size on show, and the pass that
/// would shrink it runs from an idle a frame later — a frame that a video
/// covering the whole toplevel can stall indefinitely (see `Cmd::Clip`). So
/// the stale allocation is never what the video thread is told; the second
/// element is the widget whose (0, 0) is the video's origin in the toplevel.
fn intended_alloc<'a>(
    layout: &Layout,
    widget: &'a gtk::Widget,
    overlay: &'a gtk::Overlay,
    alloc: &gtk::Allocation,
) -> (&'a gtk::Widget, gtk::Allocation) {
    let ov = overlay.allocation();
    match intended_rect(layout, ov.width(), ov.height()) {
        None => (widget, *alloc),
        Some((x, y, w, h)) => (overlay.upcast_ref(), gtk::Allocation::new(x, y, w, h)),
    }
}

/// The arithmetic of [`intended_alloc`], without GTK: `None` in
/// picture-in-picture (the widget's own allocation stands), otherwise the
/// rectangle in the overlay's coordinates, `trim` off the bottom.
fn intended_rect(layout: &Layout, overlay_w: i32, overlay_h: i32) -> Option<(i32, i32, i32, i32)> {
    if layout.pip.get() {
        return None;
    }
    Some((0, 0, overlay_w, (overlay_h - layout.trim.get()).max(1)))
}

fn connect_wl_backend(w: &Wl, layout: &Rc<Layout>, overlay: &gtk::Overlay) {
    // The placeholder paints the app background — what shows through before
    // the first frame, and what the subsurface covers after. Nothing
    // invalidates it during playback, so this runs once per layout change.
    // Around an open player card, that is: the page behind shows there.
    {
        let layout = layout.clone();
        w.area.connect_draw(move |a, cr| {
            cr.set_source_rgb(BG.0 as f64, BG.1 as f64, BG.2 as f64);
            cr.rectangle(0.0, 0.0, a.allocated_width() as f64, a.allocated_height() as f64);
            if let Some(hole) = layout.hole.get() {
                for (x, y, w, h) in hole.rects(1) {
                    cr.rectangle(x as f64, y as f64, w as f64, h as f64);
                }
                cr.set_fill_rule(gtk::cairo::FillRule::EvenOdd);
            }
            let _ = cr.fill();
            glib::Propagation::Stop
        });
    }

    {
        let w2 = Wl {
            area: w.area.clone(),
            thread: w.thread.clone(),
            globals: w.globals.clone(),
            sub: w.sub.clone(),
            parent: w.parent.clone(),
            last_pos: w.last_pos.clone(),
        };
        let layout = layout.clone();
        let overlay = overlay.clone();
        w.area.connect_size_allocate(move |a, alloc| {
            // The allocation is the trigger, not the size — see `intended_alloc`.
            let (origin, alloc) = intended_alloc(&layout, a.upcast_ref(), &overlay, alloc);
            wl_geometry_changed(&w2, &layout, a.upcast_ref(), origin, &alloc);
        });
    }
    // A monitor with a different scale: same allocation, different buffer.
    {
        let w2 = Wl {
            area: w.area.clone(),
            thread: w.thread.clone(),
            globals: w.globals.clone(),
            sub: w.sub.clone(),
            parent: w.parent.clone(),
            last_pos: w.last_pos.clone(),
        };
        let layout = layout.clone();
        let overlay = overlay.clone();
        w.area.connect_scale_factor_notify(move |a| {
            let (origin, alloc) = intended_alloc(&layout, a.upcast_ref(), &overlay, &a.allocation());
            if alloc.width() >= 1 && alloc.height() >= 1 {
                wl_geometry_changed(&w2, &layout, a.upcast_ref(), origin, &alloc);
            }
        });
    }
}

/// Size the video widget against the *overlay*, never the toplevel — see
/// [`Layout`].
fn apply_geom(ui: &Ui, geom: Geom) {
    let scale = ui.widget.scale_factor().max(1);
    // Everything the video must leave clear: the player-bar reserve the caller
    // asked for, plus the strip the revealed fullscreen bar sits in. Physical
    // px in, logical px out — the render callback works in physical pixels off
    // the allocation it actually gets, so rounding here cannot desync them.
    let (trim_css, bar_css) = geom.trims(scale);
    // `geom.h` is the true unclipped height regardless of bar-reveal state —
    // in fullscreen it's always the whole window (the bar is cut from it by
    // blitting, not by shrinking what mpv fits to); in windowed mode it's the
    // window minus the permanent reserve, where clip is always zero anyway.
    ui.video.borrow_mut().full = geom.h as i32;
    ui.layout.trim.set(trim_css);
    ui.layout.bar_css.set(bar_css);
    ui.layout.apply(&ui.widget, ui.overlay.allocated_height());
    match &ui.backend {
        Backend::Gl { area } => area.queue_render(),
        // The target size goes to the video thread now rather than after
        // GTK's next layout pass — which, with the video covering the whole
        // toplevel, may never come (see `wl_push_geometry`).
        Backend::Wl(_) => {
            if !ui.layout.pip.get() {
                ui.wl_push_geometry();
            }
        }
    }
    set_video_cursor(&ui.widget, geom.hides_cursor());
}

/// See [`Surface::set_hole`]. The hole is where the card is on the page, and
/// the video's top-left is the page's, so the numbers need no translating.
fn apply_hole(ui: &Ui, hole: Option<Hole>) {
    if ui.layout.hole.replace(hole) == hole {
        return;
    }
    if debug_enabled() {
        eprintln!("aquarium: card hole {hole:?}");
    }
    // The pointer goes through to the page there: past the widget's own window,
    // and past the one GtkOverlay wraps it in, which would catch it instead.
    ui.overlay.set_overlay_pass_through(&ui.widget, hole.is_some());
    if let Some(win) = event_window(&ui.widget) {
        // Bigger than any window, so a resize never outgrows it.
        let far = i16::MAX as i32;
        let region = gtk::cairo::Region::create_rectangle(&gtk::cairo::RectangleInt::new(0, 0, far, far));
        if let Some((x, y, w, h)) = hole.map(|h| h.bounds()) {
            let _ = region.subtract_rectangle(&gtk::cairo::RectangleInt::new(x, y, w, h));
        }
        win.input_shape_combine_region(&region, 0, 0);
    }
    match &ui.backend {
        Backend::Gl { area } => {
            if area.is_realized() {
                // Changing it frees the area's buffers.
                area.make_current();
            }
            area.set_has_alpha(hole.is_some());
            sync_webview_clip(&ui.overlay, area, hole);
            area.queue_render();
        }
        Backend::Wl(w) => w.thread.send(Cmd::Hole(hole)),
    }
    ui.overlay.queue_draw();
}

/// The `GdkWindow` a widget gets its events on: its own, or for one that
/// draws into its parent's (a GLArea) the input-only child it made there.
fn event_window(widget: &gtk::Widget) -> Option<gdk::Window> {
    let win = widget.window()?;
    if widget.has_window() {
        return Some(win);
    }
    let me = widget.as_ptr() as *mut c_void;
    win.children().into_iter().find(|child| {
        let mut owner: *mut c_void = std::ptr::null_mut();
        unsafe { gdk::ffi::gdk_window_get_user_data(child.as_ptr(), &mut owner as *mut _ as *mut _) };
        owner == me
    })
}

/// Fullscreen with the controls hidden is the one state where the pointer has
/// nothing to point at: it goes away until it moves, when the bar comes back
/// and it with it. The widget's own GdkWindow is what is under the pointer
/// there (it covers the window), so the cursor is set on that; everywhere
/// else — windowed, the bar revealed, picture-in-picture — it is the plain
/// arrow `Surface::new` gave it.
fn set_video_cursor(widget: &gtk::Widget, blank: bool) {
    let (Some(win), Some(display)) = (widget.window(), gdk::Display::default()) else { return };
    let cursor = if blank {
        gdk::Cursor::for_display(&display, gdk::CursorType::BlankCursor)
    } else {
        gdk::Cursor::from_name(&display, "default")
    };
    win.set_cursor(cursor.as_ref());
    if debug_enabled() {
        eprintln!("aquarium: video cursor {}", if blank { "hidden" } else { "shown" });
    }
}

/// Put the widget back under the overlay and dispose of the floating window.
/// `destroy` rather than `close`: `close` emits `delete-event`, which is the
/// handler that calls this, and re-entering it would deadlock the borrow.
fn restore_from_pip(ui: &mut Ui) {
    ui.release_gl();
    let win = ui.pip_win.take();
    if let Some(win) = &win {
        win.remove(&ui.widget);
    }
    ui.widget.set_valign(gtk::Align::Start);
    ui.widget.set_vexpand(false);
    ui.layout.pip.set(false);
    ui.overlay.add_overlay(&ui.widget);
    ui.widget.show();
    // Back on the main window's surface. The video thread drops the floating
    // window's subsurface, which can outlive the window it hung off.
    ui.wl_ensure_subsurface();
    if let Some(win) = win {
        // Safety: the widget was removed above, so nothing we keep a handle to
        // is a descendant of the window being destroyed.
        unsafe { win.destroy() };
    }
}

/// The `delete-event` path. Already on the main thread, and the UI borrow the
/// caller might hold is GTK's, not ours, so this can touch it directly.
fn leave_pip_on_main(app: &AppHandle) {
    if let Some(shared) = app.try_state::<SurfaceShared>() {
        if let Some(s) = shared.0.clone() {
            s.pip.store(false, Ordering::SeqCst);
            let geom = *s.geom.lock().unwrap();
            let hole = *s.hole.lock().unwrap();
            UI.with(|ui| {
                if let Some(ui) = ui.borrow_mut().as_mut() {
                    restore_from_pip(ui);
                    apply_geom(ui, geom);
                    apply_hole(ui, hole);
                }
            });
        }
    }
}

// -------------------------------------------------------------- render signal
//
// GLArea backend only.

fn connect_render(area: &gtk::GLArea, video: Rc<RefCell<Video>>, layout: Rc<Layout>) {
    area.connect_render(move |area, _ctx| {
        if let Some(e) = area.error() {
            eprintln!("aquarium: GLArea failed to realize: {e}");
            return glib::Propagation::Proceed;
        }
        let Some(g) = gl::api() else {
            return glib::Propagation::Proceed;
        };
        // GTK leaves GL_INVALID_FRAMEBUFFER_OPERATION pending on the first
        // frame; mpv reads it back as its own and warns. Drain it so mpv's
        // diagnostics mean something.
        gl::drain_errors(g);

        let mut v = video.borrow_mut();
        if let Some(ms) = v.asked.take().map(|t| t.elapsed().as_millis()).filter(|ms| *ms > 50) {
            // Its frame clock stands still while the compositor holds back
            // frame callbacks: on GNOME some 100 ms every 10 s, whatever plays.
            eprintln!("aquarium: GLArea: GTK took {ms} ms to draw a frame (at {})", crate::now_ms());
        }
        let scale = area.scale_factor().max(1);
        let (w, visible, full) = v.frame_dims(area);
        let clip = (full - visible).max(0);

        let mut target = 0i32;
        unsafe { (g.get_integerv)(gl::DRAW_FRAMEBUFFER_BINDING, &mut target) };

        if debug_enabled() {
            // Every geometry change, then one line a couple of seconds: enough
            // to see the clip take effect without drowning the log at 60fps.
            static N: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
            static LAST: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
            let n = N.fetch_add(1, Ordering::Relaxed);
            let shape = ((w as u64) << 40) | ((visible as u64) << 20) | (clip.max(0) as u64);
            if LAST.swap(shape, Ordering::Relaxed) != shape || n.is_multiple_of(120) {
                eprintln!(
                    "aquarium: render #{n} widget={}x{} scale={scale} \
                     phys={w}x{visible} clip={clip} full={full} mpv={}",
                    area.allocated_width(),
                    area.allocated_height(),
                    v.mpv.is_some()
                );
            }
        }

        // No mpv attached yet: paint the app background, so the rectangle reads
        // as part of the window rather than as uninitialised memory.
        if v.mpv.is_none() {
            unsafe {
                (g.viewport)(0, 0, w, visible);
                (g.clear_color)(BG.0, BG.1, BG.2, 1.0);
                (g.clear)(gl::COLOR_BUFFER_BIT);
            }
            return glib::Propagation::Stop;
        }

        if !build_render_ctx(area, &mut v) {
            return glib::Propagation::Proceed;
        }
        if clip == 0 {
            // Nothing to hide: render straight into the widget.
            let _ = v.slots.playing.as_ref().unwrap().ctx.render(target, w, visible, true);
        } else {
            let off = Offscreen::ensure(&mut v.off, g, w, full);
            let (fbo, ow, oh) = (off.fbo, off.w, off.h);
            let _ = v.slots.playing.as_ref().unwrap().ctx.render(fbo as i32, ow, oh, true);
            unsafe {
                (g.bind_framebuffer)(gl::READ_FRAMEBUFFER, fbo);
                (g.bind_framebuffer)(gl::DRAW_FRAMEBUFFER, target as u32);
                // Keep the picture pinned: take the top `visible` rows of a
                // full-height render rather than re-rendering smaller.
                (g.blit_framebuffer)(
                    0,
                    clip,
                    w,
                    full,
                    0,
                    0,
                    w,
                    visible,
                    gl::COLOR_BUFFER_BIT,
                    gl::NEAREST as u32,
                );
                (g.bind_framebuffer)(gl::FRAMEBUFFER, target as u32);
            }
        }
        if let Some(hole) = layout.hole.get().and_then(|h| h.within(w / scale, visible / scale)) {
            gl::punch(g, target as u32, &hole, scale, visible);
        }
        v.drawn(area);
        glib::Propagation::Stop
    });
}

/// Build the render context if there is a handle to build one on and it isn't
/// built yet. Returns whether it exists afterwards. The caller must be on the
/// GTK main thread with the GLArea's context current.
fn build_render_ctx(area: &gtk::GLArea, v: &mut Video) -> bool {
    if v.slots.playing.is_some() {
        return true;
    }
    let Some(mpv) = v.mpv.clone() else {
        return false;
    };
    match new_slot(area, &mut v.slots, mpv) {
        Ok(slot) => {
            v.slots.playing = Some(slot);
            true
        }
        Err(e) => {
            eprintln!("aquarium: {e}");
            false
        }
    }
}

/// A render context for this core, for whichever display connection GDK is on.
/// The GLArea's context must be current.
/// Passing it is what makes hardware decode interop work — miss it and `hwdec`
/// silently resolves to `no`, which looks exactly like the problem this
/// migration set out to fix.
fn new_slot(area: &gtk::GLArea, slots: &mut Slots<RenderCtx>, mpv: Arc<Mpv>) -> Result<Slot<RenderCtx>, String> {
    let display = gtk::gdk::Display::default().ok_or("no GDK display")?;
    let backend = display.type_().name().to_string();
    let dpy: *mut c_void =
        ToGlibPtr::<*mut gtk::gdk::ffi::GdkDisplay>::to_glib_none(&display).0 as *mut c_void;
    let native = if backend.contains("Wayland") {
        NativeDisplay::Wayland(unsafe { gdk_wayland_display_get_wl_display(dpy) })
    } else {
        NativeDisplay::X11(unsafe { gdk_x11_display_get_xdisplay(dpy) })
    };
    if let Some(g) = gl::api() {
        let name = |e: u32| unsafe {
            let p = (g.get_string)(e);
            if p.is_null() {
                "?".to_string()
            } else {
                std::ffi::CStr::from_ptr(p as *const _)
                    .to_string_lossy()
                    .into_owned()
            }
        };
        // GL_VENDOR / GL_RENDERER.
        eprintln!(
            "aquarium: video surface on {backend}, GL vendor={} renderer={}",
            name(0x1F00),
            name(0x1F01)
        );
    }
    let mut ctx = RenderCtx::new(mpv, native, false)?;

    let id = slots.new_id();
    let dirty = Arc::new(AtomicBool::new(false));
    let weak: glib::SendWeakRef<gtk::GLArea> = area.downgrade().into();
    let flag = dirty.clone();
    ctx.set_update_callback(move || {
        // Fires on mpv's render thread: it must not touch GL or the mpv API,
        // only ask the main loop to find out what it meant. Once per burst.
        if flag.swap(true, Ordering::AcqRel) {
            return;
        }
        let (weak, flag) = (weak.clone(), flag.clone());
        glib::idle_add_once(move || {
            flag.store(false, Ordering::Release);
            let Some(a) = weak.upgrade() else { return };
            // mpv raises the callback for more than new frames, and a redraw
            // for anything else is a full-resolution re-render of the same
            // picture. `update()` is render-thread only, hence here and not
            // in the callback above. `None` — the cell is busy — falls back
            // to redrawing, never to dropping a frame.
            let due = UI.with(|ui| {
                let ui = ui.try_borrow().ok()?;
                let mut v = ui.as_ref()?.video.try_borrow_mut().ok()?;
                Some(v.update(&a, id))
            });
            if due.unwrap_or(true) {
                a.queue_render();
            }
        });
    });
    Ok(Slot { id, ctx, dirty, warmed: false })
}

// -------------------------------------------------------------- input events
//
// Under X11 the embedded child window had keyboard and mouse input for free,
// because it was mpv's own window as far as the display server was concerned.
// A GTK widget gets plain GTK input signals instead, which carry GDK's shape
// (keyvals, `ModifierType`, widget-relative coordinates) rather than mpv's.
// This translates one into the other by calling `mpv_command_string` with the
// same key/mouse command syntax a real mpv window's input driver would issue.
// See WAYLAND-MIGRATION.md Phase 4. On the subsurface backend the video
// surface itself has an empty input region, so every event over the video
// lands on this widget underneath it, exactly as on the GLArea.

/// Run one mpv input command (`"keydown MBTN_LEFT"`, `"mouse 12 34"`, ...) on
/// whatever core is currently attached. Silently a no-op with nothing
/// attached — the widget still receives events before playback starts and
/// briefly during a session handoff.
fn send_input(video: &Rc<RefCell<Video>>, cmd: &str) {
    let mpv = video.borrow().mpv.clone();
    let Some(mpv) = mpv else { return };
    let Ok(c) = std::ffi::CString::new(cmd) else { return };
    let err = unsafe { libmpv2_sys::mpv_command_string(mpv.ctx.as_ptr(), c.as_ptr()) };
    if err < 0 && debug_enabled() {
        eprintln!(
            "aquarium: input {cmd:?} failed: {}",
            libmpv2_sys::mpv_error_str(err)
        );
    }
}

/// mpv's name for a GDK button number, or `None` for a button mpv has no
/// input.conf-relevant name for (mpv still names buttons past this with
/// `MBTN9`.. but the bundled config has nothing to bind them to).
fn mbtn_name(button: u32) -> Option<&'static str> {
    match button {
        1 => Some("MBTN_LEFT"),
        2 => Some("MBTN_MID"),
        3 => Some("MBTN_RIGHT"),
        8 => Some("MBTN_BACK"),
        9 => Some("MBTN_FORWARD"),
        _ => None,
    }
}

/// The base mpv key name for a GDK keyval, and whether it is a *named* key
/// (`LEFT`, `ESC`, ...) rather than a literal character key (`a`, `[`, ...).
///
/// Only named keys take a `Shift+` prefix. For character keys GDK's keyval
/// already reflects the shifted glyph (`man mpv`: "the actual produced text
/// key name when shift is pressed should be used" — e.g. Shift+2 is `@`, not
/// `Shift+2`), so prefixing those too would be redundant at best.
fn mpv_key_name(keyval: gtk::gdk::keys::Key) -> Option<(String, bool)> {
    use gtk::gdk::keys::constants as k;
    let named = if keyval == k::Escape {
        "ESC"
    } else if keyval == k::Return {
        "ENTER"
    } else if keyval == k::KP_Enter {
        "KP_ENTER"
    } else if keyval == k::BackSpace {
        "BS"
    } else if keyval == k::Tab || keyval == k::ISO_Left_Tab {
        "TAB"
    } else if keyval == k::Delete {
        "DEL"
    } else if keyval == k::Insert {
        "INS"
    } else if keyval == k::Home {
        "HOME"
    } else if keyval == k::End {
        "END"
    } else if keyval == k::Page_Up {
        "PGUP"
    } else if keyval == k::Page_Down {
        "PGDWN"
    } else if keyval == k::Left {
        "LEFT"
    } else if keyval == k::Right {
        "RIGHT"
    } else if keyval == k::Up {
        "UP"
    } else if keyval == k::Down {
        "DOWN"
    } else if keyval == k::space {
        "SPACE"
    } else {
        ""
    };
    if !named.is_empty() {
        return Some((named.to_string(), true));
    }
    // F1..F24 are contiguous keysyms; every other named key mpv defines
    // (KP_*, MOUSE_*, ...) is either unreachable from a keyboard or not worth
    // the table entry for what input.conf actually binds.
    let (v, f1, f24) = (*keyval, *k::F1, *k::F24);
    if (f1..=f24).contains(&v) {
        return Some((format!("F{}", v - f1 + 1), true));
    }
    // Everything else: the literal UTF-8 codepoint GDK resolved from the
    // keyval, which is what mpv's text key names are (`man mpv`: "Unicode
    // code points encoded as UTF-8 ... what keyboard input would normally
    // produce").
    keyval.to_unicode().map(|c| (c.to_string(), false))
}

/// The full `keypress` argument for a key event: modifiers plus base name.
fn build_key_command(keyval: gtk::gdk::keys::Key, state: gtk::gdk::ModifierType) -> Option<String> {
    use gtk::gdk::ModifierType as M;
    let (base, is_named) = mpv_key_name(keyval)?;
    let mut prefix = String::new();
    if state.contains(M::CONTROL_MASK) {
        prefix.push_str("Ctrl+");
    }
    if state.contains(M::MOD1_MASK) {
        prefix.push_str("Alt+");
    }
    if state.contains(M::SUPER_MASK) || state.contains(M::META_MASK) {
        prefix.push_str("Meta+");
    }
    if is_named && state.contains(M::SHIFT_MASK) {
        prefix.push_str("Shift+");
    }
    Some(format!("{prefix}{base}"))
}

/// Wire up the video widget's input signals. Must run once, at widget
/// construction.
fn connect_input(area: &gtk::Widget, video: Rc<RefCell<Video>>) {
    // Accumulated fractional scroll units from a touchpad's smooth-scroll
    // events, carried across calls until they add up to a whole `WHEEL_*`.
    let smooth: Rc<Cell<(f64, f64)>> = Rc::new(Cell::new((0.0, 0.0)));

    area.connect_motion_notify_event({
        let video = video.clone();
        move |area, ev| {
            // Physical pixels, matching what the render callback computes the
            // widget's surface at — and what keeps mpv's `mouse-pos` property
            // (which the frontend observes for its fullscreen bar, and uosc
            // reads for hover) in the same coordinate space video pixels are.
            let scale = area.scale_factor().max(1) as f64;
            let (x, y) = ev.position();
            send_input(
                &video,
                &format!("mouse {} {}", (x * scale).round() as i64, (y * scale).round() as i64),
            );
            glib::Propagation::Stop
        }
    });

    area.connect_button_press_event({
        let video = video.clone();
        move |area, ev| {
            // Only the plain press matters here. mpv runs its own click timer
            // over the keydown/keyup MBTN_LEFT pairs below exactly as it would
            // over real hardware input, and synthesizes MBTN_LEFT_DBL itself —
            // confirmed against a real double click (see WAYLAND-MIGRATION.md
            // Phase 4); GTK's own `GDK_DOUBLE_BUTTON_PRESS`/`GDK_TRIPLE_BUTTON_PRESS`
            // events need no handling of their own, and synthesizing `_DBL`
            // here too double-fired `input.conf`'s fullscreen binding.
            if ev.event_type() == gtk::gdk::EventType::ButtonPress {
                area.grab_focus();
                if let Some(name) = mbtn_name(ev.button()) {
                    // keydown/keyup rather than the one-shot `mouse ...
                    // MBTN_LEFT`, so uosc can tell a press from a release and
                    // drag the timeline between them.
                    send_input(&video, &format!("keydown {name}"));
                }
            }
            glib::Propagation::Stop
        }
    });

    area.connect_button_release_event({
        let video = video.clone();
        move |_area, ev| {
            if let Some(name) = mbtn_name(ev.button()) {
                send_input(&video, &format!("keyup {name}"));
            }
            glib::Propagation::Stop
        }
    });

    area.connect_scroll_event({
        let video = video.clone();
        let smooth = smooth.clone();
        move |_area, ev| {
            use gtk::gdk::ScrollDirection as D;
            match ev.direction() {
                D::Up => send_input(&video, "keypress WHEEL_UP"),
                D::Down => send_input(&video, "keypress WHEEL_DOWN"),
                D::Left => send_input(&video, "keypress WHEEL_LEFT"),
                D::Right => send_input(&video, "keypress WHEEL_RIGHT"),
                D::Smooth => {
                    let (dx, dy) = ev.delta();
                    let (ax, ay) = smooth.get();
                    let (wheels, left) = wheel_steps((ax + dx, ay + dy));
                    for w in wheels {
                        send_input(&video, &format!("keypress {w}"));
                    }
                    smooth.set(left);
                }
                _ => {}
            }
            glib::Propagation::Stop
        }
    });

    connect_touch_gestures(area, video.clone());

    area.connect_key_press_event({
        let video = video.clone();
        move |_area, ev| {
            // A bare modifier (Shift alone, etc.) has no mpv key name of its
            // own; GDK already knows which keyvals those are.
            if !ev.is_modifier() {
                if let Some(cmd) = build_key_command(ev.keyval(), ev.state()) {
                    send_input(&video, &format!("keypress {cmd}"));
                }
            }
            glib::Propagation::Stop
        }
    });
}

/// Whole wheel clicks out of accumulated smooth-scroll units `(x, y)`, in the
/// order they are sent, and the fraction carried over to the next event.
fn wheel_steps(acc: (f64, f64)) -> (Vec<&'static str>, (f64, f64)) {
    let (mut ax, mut ay) = acc;
    let mut out = Vec::new();
    while ay >= 1.0 {
        out.push("WHEEL_DOWN");
        ay -= 1.0;
    }
    while ay <= -1.0 {
        out.push("WHEEL_UP");
        ay += 1.0;
    }
    while ax >= 1.0 {
        out.push("WHEEL_RIGHT");
        ax -= 1.0;
    }
    while ax <= -1.0 {
        out.push("WHEEL_LEFT");
        ax += 1.0;
    }
    (out, (ax, ay))
}

/// Which third of the picture a double-tap at `x` landed in.
fn tap_side(x: f64, width: f64) -> &'static str {
    if x < width / 3.0 {
        "left"
    } else if x > width * 2.0 / 3.0 {
        "right"
    } else {
        "middle"
    }
}

/// A finished pinch at `scale`: out past 1.15, in under 0.87, else nothing.
fn pinch_gesture(scale: f64) -> Option<&'static str> {
    if scale > 1.15 {
        Some("pinch-out")
    } else if scale < 0.87 {
        Some("pinch-in")
    } else {
        None
    }
}

/// Touchscreen gestures over the picture: double-tap the left or right third
/// to skip back or forward, pinch to switch between Fit and Fill, and hold to
/// play at 2× for as long as the finger stays down. A single tap shows the
/// controls. Each one goes to the page as a `script-message aquarium-gesture
/// …`, the same road input.conf's bindings take, so the skip interval and the
/// speed handling live in one place there.
///
/// These are on the video widget, not the webview: wry's own touch handler
/// sits on the webview (see the note in `Surface::new`), and the picture is
/// where a finger lands while something plays. Asking for touch events means
/// GTK stops turning touches into emulated clicks here, which is also what
/// keeps a double-tap from reaching mpv as MBTN_LEFT_DBL (fullscreen).
fn connect_touch_gestures(area: &gtk::Widget, video: Rc<RefCell<Video>>) {
    area.add_events(gdk::EventMask::TOUCH_MASK);
    // A hold is under way; the tap the same touch ends in isn't a tap.
    let holding = Rc::new(Cell::new(false));

    let taps = gtk::GestureMultiPress::new(area);
    taps.set_touch_only(true);
    taps.connect_released({
        let video = video.clone();
        let holding = holding.clone();
        move |g, n_press, x, _y| {
            if holding.get() {
                return;
            }
            let width = g.widget().map(|w| w.allocated_width()).unwrap_or(0) as f64;
            if n_press >= 2 && width > 0.0 {
                let side = tap_side(x, width);
                send_input(&video, &format!("script-message aquarium-gesture doubletap {side}"));
            } else if n_press == 1 {
                send_input(&video, "script-message aquarium-gesture tap");
            }
        }
    });

    let hold = gtk::GestureLongPress::new(area);
    hold.set_touch_only(true);
    hold.connect_pressed({
        let video = video.clone();
        let holding = holding.clone();
        move |_g, _x, _y| {
            holding.set(true);
            send_input(&video, "script-message aquarium-gesture hold-start");
        }
    });
    hold.connect_end({
        let video = video.clone();
        let holding = holding.clone();
        move |_g, _seq| {
            if holding.replace(false) {
                send_input(&video, "script-message aquarium-gesture hold-end");
            }
        }
    });

    let pinch = gtk::GestureZoom::new(area);
    let last_scale = Rc::new(Cell::new(1.0f64));
    pinch.connect_scale_changed({
        let last_scale = last_scale.clone();
        move |_g, scale| last_scale.set(scale)
    });
    pinch.connect_end({
        let video = video.clone();
        move |_g, _seq| {
            if let Some(g) = pinch_gesture(last_scale.replace(1.0)) {
                send_input(&video, &format!("script-message aquarium-gesture {g}"));
            }
        }
    });

    // GTK3 gestures aren't owned by their widget; the widget lives as long as
    // the window does, so these are kept alive for the life of the process.
    std::mem::forget(taps);
    std::mem::forget(hold);
    std::mem::forget(pinch);
}


/// `test_pointer_click` (lib.rs): a left press and release, as GDK events on
/// the webview at CSS px `(x, y)` from the page's top-left corner, the way a
/// mouse's arrive. Test builds of the page only; see that command.
pub fn test_pointer_click(window: &tauri::WebviewWindow, x: f64, y: f64) -> Result<(), String> {
    let gtk_win = window.gtk_window().map_err(|e| format!("no GTK window: {e}"))?;
    let overlay = gtk_win
        .child()
        .and_then(|c| c.downcast::<gtk::Overlay>().ok())
        .ok_or("window child is not the overlay")?;
    let webview = overlay.child().ok_or("overlay has no webview")?;
    let gdk_win = webview.window().ok_or("webview not realized")?;
    // Without a window of its own the widget's events are in its parent
    // window's coordinates.
    let (ox, oy) = if webview.has_window() {
        (0.0, 0.0)
    } else {
        let a = webview.allocation();
        (a.x() as f64, a.y() as f64)
    };
    let pointer = gdk_win
        .display()
        .default_seat()
        .and_then(|s| s.pointer())
        .ok_or("no pointer device")?;
    let time = gtk::current_event_time();
    let motion = {
        let ev = gdk::Event::new(gdk::EventType::MotionNotify);
        unsafe {
            let m = ev.as_ptr() as *mut gdk::ffi::GdkEventMotion;
            (*m).window = gdk_win.to_glib_full();
            (*m).send_event = 1;
            (*m).time = time;
            (*m).x = x + ox;
            (*m).y = y + oy;
        }
        ev
    };
    let mut events = vec![motion];
    for (ty, state) in [
        (gdk::EventType::ButtonPress, 0),
        (gdk::EventType::ButtonRelease, gdk::ffi::GDK_BUTTON1_MASK),
    ] {
        let ev = gdk::Event::new(ty);
        unsafe {
            let b = ev.as_ptr() as *mut gdk::ffi::GdkEventButton;
            (*b).window = gdk_win.to_glib_full();
            (*b).send_event = 1;
            (*b).time = time;
            (*b).x = x + ox;
            (*b).y = y + oy;
            (*b).button = 1;
            (*b).state = state;
        }
        events.push(ev);
    }
    for mut ev in events {
        ev.set_device(Some(&pointer));
        webview.event(&ev);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use gtk::gdk::keys::constants as k;
    use gtk::gdk::ModifierType as M;

    fn layout(trim: i32, pip: bool) -> Layout {
        Layout { trim: Cell::new(trim), bar_css: Cell::new(0), requested: Cell::new(0), pip: Cell::new(pip), hole: Cell::new(None) }
    }

    #[test]
    fn windowed_geometry_leaves_the_player_bar_clear() {
        let size = |w, h| tauri::PhysicalSize { width: w, height: h };
        assert_eq!(BAR_HEIGHT_CSS, 72.0);
        assert_eq!(geometry(size(1280, 800), 1.0, true), (0, 0, 1280, 728));
        assert_eq!(geometry(size(2880, 1920), 2.0, true), (0, 0, 2880, 1776));
        // Fractional scales round the reserve up, never into the bar.
        assert_eq!(geometry(size(1600, 1000), 1.25, true), (0, 0, 1600, 910));
        assert_eq!(geometry(size(1280, 800), 1.0, false), (0, 0, 1280, 800));
        // A window smaller than the bar still gets a 1px surface, not zero.
        assert_eq!(geometry(size(0, 50), 1.0, true), (0, 0, 1, 1));
    }

    /// After a hand-over the old core's supervisor ends like any other, and
    /// must not take the new core's picture down.
    #[test]
    fn an_adopted_surface_is_not_hidden_by_the_session_before() {
        let (next, owner) = (AtomicU64::new(0), AtomicU64::new(0));
        let old = claim_session(&next, &owner);
        let new = claim_session(&next, &owner);
        assert_ne!(old, new);
        assert!(!release_session(&owner, old));
        assert_eq!(owner.load(Ordering::SeqCst), new);
        assert!(release_session(&owner, new));
        assert_eq!(owner.load(Ordering::SeqCst), 0);
    }

    /// Size comes from the overlay, never from the widget's own (possibly
    /// stale) allocation (CLAUDE.md invariant: any video geometry path goes
    /// through `intended_alloc`).
    #[test]
    fn the_intended_rectangle_is_the_overlay_less_the_trim() {
        assert_eq!(intended_rect(&layout(36, false), 1440, 900), Some((0, 0, 1440, 864)));
        assert_eq!(intended_rect(&layout(0, false), 1440, 900), Some((0, 0, 1440, 900)));
        // Never zero or negative, which would be no buffer at all.
        assert_eq!(intended_rect(&layout(1000, false), 1440, 900), Some((0, 0, 1440, 1)));
        // In picture-in-picture the widget fills its own window.
        assert_eq!(intended_rect(&layout(36, true), 1440, 900), None);
    }

    #[test]
    fn the_layout_asks_for_the_overlay_less_the_trim() {
        assert_eq!(layout(36, false).want(900), 864);
        assert_eq!(layout(0, false).want(900), 900);
        assert_eq!(layout(950, false).want(900), 1);
    }

    #[test]
    fn trims_are_physical_in_and_logical_out() {
        // Windowed at scale 2: the 144 px reserve is 72 logical px.
        let windowed = Geom { win_h: 1920, h: 1776, bar: 0 };
        assert_eq!(windowed.trims(2), (72, 0));
        assert!(!windowed.hides_cursor());
        // Fullscreen with the bar revealed: the strip is cut out of the video.
        let revealed = Geom { win_h: 1920, h: 1920, bar: 144 };
        assert_eq!(revealed.trims(2), (72, 72));
        assert!(!revealed.hides_cursor(), "the bar is there to point at");
        // Fullscreen, controls tucked away: nothing to point at.
        let tucked = Geom { win_h: 1920, h: 1920, bar: 0 };
        assert_eq!(tucked.trims(2), (0, 0));
        assert!(tucked.hides_cursor());
        // A caller height above the window (a resize between two reads) is
        // no trim, not a negative one.
        assert_eq!(Geom { win_h: 800, h: 900, bar: 0 }.trims(1), (0, 0));
    }

    #[test]
    fn mouse_buttons_map_to_mpv_names() {
        assert_eq!(mbtn_name(1), Some("MBTN_LEFT"));
        assert_eq!(mbtn_name(2), Some("MBTN_MID"));
        assert_eq!(mbtn_name(3), Some("MBTN_RIGHT"));
        assert_eq!(mbtn_name(8), Some("MBTN_BACK"));
        assert_eq!(mbtn_name(9), Some("MBTN_FORWARD"));
        for b in [0, 4, 5, 6, 7, 10] {
            assert_eq!(mbtn_name(b), None, "button {b}");
        }
    }

    #[test]
    fn named_keys_use_mpv_spellings() {
        for (key, name) in [
            (k::Escape, "ESC"),
            (k::Return, "ENTER"),
            (k::KP_Enter, "KP_ENTER"),
            (k::BackSpace, "BS"),
            (k::Tab, "TAB"),
            (k::ISO_Left_Tab, "TAB"),
            (k::Delete, "DEL"),
            (k::Insert, "INS"),
            (k::Home, "HOME"),
            (k::End, "END"),
            (k::Page_Up, "PGUP"),
            (k::Page_Down, "PGDWN"),
            (k::Left, "LEFT"),
            (k::Right, "RIGHT"),
            (k::Up, "UP"),
            (k::Down, "DOWN"),
            (k::space, "SPACE"),
            (k::F1, "F1"),
            (k::F12, "F12"),
            (k::F24, "F24"),
        ] {
            assert_eq!(mpv_key_name(key), Some((name.to_string(), true)), "{name}");
        }
    }

    /// Character keys are the produced text: Shift+2 is `@`, not `Shift+2`.
    #[test]
    fn character_keys_are_their_text() {
        assert_eq!(mpv_key_name(k::a), Some(("a".to_string(), false)));
        assert_eq!(mpv_key_name(k::A), Some(("A".to_string(), false)));
        assert_eq!(mpv_key_name(k::at), Some(("@".to_string(), false)));
        assert_eq!(mpv_key_name(k::bracketleft), Some(("[".to_string(), false)));
        assert_eq!(mpv_key_name(k::Shift_L), None, "a bare modifier has no name");
    }

    #[test]
    fn modifiers_prefix_in_mpv_order_and_shift_only_named_keys() {
        assert_eq!(build_key_command(k::a, M::empty()).as_deref(), Some("a"));
        assert_eq!(build_key_command(k::a, M::CONTROL_MASK).as_deref(), Some("Ctrl+a"));
        assert_eq!(
            build_key_command(k::Left, M::CONTROL_MASK | M::MOD1_MASK | M::SUPER_MASK | M::SHIFT_MASK).as_deref(),
            Some("Ctrl+Alt+Meta+Shift+LEFT")
        );
        assert_eq!(build_key_command(k::Right, M::META_MASK).as_deref(), Some("Meta+RIGHT"));
        // The shifted glyph already says Shift.
        assert_eq!(build_key_command(k::A, M::SHIFT_MASK).as_deref(), Some("A"));
        assert_eq!(build_key_command(k::Shift_L, M::SHIFT_MASK), None);
    }

    /// Touchpad scrolling arrives in fractions; whole clicks go to mpv and the
    /// rest waits for the next event.
    #[test]
    fn smooth_scrolling_adds_up_to_whole_wheel_clicks() {
        assert_eq!(wheel_steps((0.0, 0.4)), (vec![], (0.0, 0.4)));
        let (out, left) = wheel_steps((0.0, 2.25));
        assert_eq!(out, ["WHEEL_DOWN", "WHEEL_DOWN"]);
        assert!((left.1 - 0.25).abs() < 1e-9 && left.0 == 0.0);
        let (out, left) = wheel_steps((-1.5, -1.0));
        assert_eq!(out, ["WHEEL_UP", "WHEEL_LEFT"]);
        assert!((left.0 + 0.5).abs() < 1e-9 && left.1 == 0.0);
        assert_eq!(wheel_steps((1.0, 0.0)).0, ["WHEEL_RIGHT"]);
        // Carried across events: two halves make a click.
        let (_, carry) = wheel_steps((0.0, 0.5));
        assert_eq!(wheel_steps((carry.0, carry.1 + 0.5)).0, ["WHEEL_DOWN"]);
    }

    #[test]
    fn a_double_tap_skips_by_the_third_it_lands_in() {
        assert_eq!(tap_side(10.0, 900.0), "left");
        assert_eq!(tap_side(299.0, 900.0), "left");
        assert_eq!(tap_side(450.0, 900.0), "middle");
        assert_eq!(tap_side(300.0, 900.0), "middle");
        assert_eq!(tap_side(600.0, 900.0), "middle");
        assert_eq!(tap_side(601.0, 900.0), "right");
    }

    #[test]
    fn a_pinch_switches_fit_and_fill_past_a_dead_zone() {
        assert_eq!(pinch_gesture(1.5), Some("pinch-out"));
        assert_eq!(pinch_gesture(0.5), Some("pinch-in"));
        for s in [1.0, 1.15, 0.87, 1.1, 0.9] {
            assert_eq!(pinch_gesture(s), None, "{s}");
        }
    }

    #[test]
    fn diagnostics_follow_the_environment() {
        let want = matches!(std::env::var("AQUARIUM_SURFACE_TEST").as_deref(), Ok("1") | Ok("true"));
        assert_eq!(debug_enabled(), want);
    }

    #[test]
    fn picture_in_picture_opens_at_sixteen_by_nine() {
        assert_eq!(PIP_W * 9, PIP_H * 16);
        assert!(PIP_TITLE.contains("Picture in Picture"));
    }
}
