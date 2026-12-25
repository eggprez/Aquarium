//! The video thread: owns the EGL context, the `wl_egl_window` on the video
//! subsurface, and mpv's render context. Frames go from mpv to the compositor
//! without the GTK thread running anything at frame rate — the point of
//! WAYLAND-SUBSURFACE-PLAN.md §3.
//!
//! Two inputs: commands from the GTK thread ([`Cmd`]), and mpv's update
//! callback, which is coalesced into one `dirty` flag per render context so a
//! burst of callbacks costs one `update()`. Everything that touches EGL, GL or the render
//! context happens here; the GTK thread only ever sends.
//!
//! # State machine, briefly
//!
//! - `Surface(sub)` gives the thread a subsurface to render into (a new one on
//!   every reparent: the main window's, then the picture-in-picture window's,
//!   then the main window's again). The EGL window surface is rebuilt on it;
//!   the render context and the EGL context survive, which is what keeps
//!   playback from restarting on a PiP move.
//! - `Attach` builds the render context on the current EGL surface and
//!   replies; if no surface exists yet the reply waits for one.
//! - `Resize` resizes the EGL window and sets the surface's scale, opaque
//!   region and crop in one go, then redraws after a short debounce (GTK
//!   allocates the placeholder twice per window resize).
//! - `Show`/`Hide` gate drawing. A hidden surface is unmapped and forgets its
//!   size, so the first frame after `Show` waits for a fresh `Resize` and
//!   never lands at a stale position.
//! - `Detach` frees the render context with the context current, which is
//!   the teardown order mpv requires and the one that used to trip a
//!   libepoxy assertion on quit when it ran on the GTK thread.
//!
//! # Two cores (AUTO-HANDOVER-PLAN.md §4)
//!
//! Auto quality changes stream by swapping one mpv core for another. Each
//! core's render context sits in a [`Slot`]: the *playing* one is drawn, the
//! *standby* belongs to the core being readied behind the picture, and the
//! *retiring* one to the core just swapped out. All share this thread's one
//! EGL context, so `Promote` is only "draw the other one from now on", and
//! none of them notices the EGL window being rebuilt: a resize, a card hole
//! or a picture-in-picture move needs nothing extra while a standby waits.
//!
//! The old context is not freed at the swap: freeing it while its core still
//! plays blocks this thread for about 240 ms. It is kept, and its update
//! callbacks answered, until the caller has stopped that core and sends
//! `Retire`.
use crate::egl::{EglContext, EglDisplay, EglWindowSurface};
use crate::hole::Hole;
use crate::render::{NativeDisplay, RenderCtx};
use crate::surface::Offscreen;
use crate::wl;
use libmpv2::Mpv;
use std::collections::VecDeque;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc};
use std::time::{Duration, Instant};

/// Logical geometry of the video, as the placeholder widget sees it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Size {
    /// Width of the placeholder.
    pub w_css: i32,
    /// Height mpv fits and letterboxes to: the placeholder plus the strip
    /// cropped off the bottom while the fullscreen bar is revealed.
    pub full_h_css: i32,
    /// Height actually shown (the placeholder's).
    pub vis_h_css: i32,
    /// GDK's integer scale; buffers are `css × scale`.
    pub scale: i32,
}

pub enum Cmd {
    /// Render into this subsurface from now on. Replaces the previous one,
    /// which is destroyed once its EGL window is gone.
    Surface(Arc<wl::Subsurface>),
    /// Build the render context for this core. The reply arrives once it
    /// exists — immediately if there is an EGL surface, otherwise when one
    /// is given — or with an error.
    Attach {
        mpv: Arc<Mpv>,
        reply: AttachReply,
    },
    /// Free the render context, and any standby or retiring one. The surface
    /// keeps its last frame until `Hide`.
    Detach,
    /// Build a second render context, for the core that is to take over, on
    /// the same EGL context. It is drawn nowhere until `Promote`, and the
    /// playing one is not touched. An error if nothing is playing or a
    /// standby is already there.
    Standby {
        mpv: Arc<Mpv>,
        reply: AttachReply,
    },
    /// Draw the standby from now on, starting with this very frame; the old
    /// context becomes the retiring one. `false` if there is no standby.
    Promote {
        reply: mpsc::Sender<bool>,
    },
    /// Free the retiring context. For when its core has stopped its video:
    /// sooner, and this blocks the thread for a quarter of a second.
    Retire,
    /// Free the standby: the move was given up.
    DropStandby,
    /// New geometry, measured against the toplevel whose `wl_surface` is
    /// `parent` (as a pointer). Only applies to a subsurface hanging off that
    /// toplevel; for any other it is held until such a subsurface arrives.
    /// GTK does not order a reparent's allocation and the new subsurface the
    /// same way in both directions (see [`State::pending`]).
    Resize { size: Size, parent: usize },
    /// The fullscreen bar was revealed (`bar_css` > 0) or hidden (0): crop
    /// the current size to `full_h - bar_css` *now*, without waiting for GTK
    /// to allocate the shrunk placeholder. In fullscreen the opaque video
    /// covers GTK's whole surface, Mutter then withholds frame callbacks
    /// from that surface, and GTK 3's frame clock stays frozen — no layout,
    /// no paint — until something exposes it. Cropping the video is that
    /// something: the strip under the bar becomes visible, the compositor
    /// paints it, the pending frame callback fires, and GTK thaws and
    /// allocates the placeholder, whose `Resize` then matches and is a
    /// no-op. Without this the bar toggle was lost whenever GTK's last
    /// fullscreen paint happened after the video went full-size (2 of 3
    /// runs on 4 Sep, `WAYLAND_DEBUG` showing a 16 s wait for `done`).
    Clip { bar_css: i32 },
    /// Leave the picture out of this shape, where a player card is showing,
    /// or draw all of it again. Like `Clip` it doesn't wait for GTK.
    Hole(Option<Hole>),
    Show,
    Hide,
}

enum Msg {
    Cmd(Cmd),
    /// mpv's update callback, from the render context with this id.
    Update(u64),
}

/// The GTK thread's end. Cloneable; the thread lives for the process.
#[derive(Clone)]
pub struct Handle {
    tx: mpsc::Sender<Msg>,
    frames: Arc<AtomicU64>,
}

impl Handle {
    /// Start the thread and wait for it to have an EGL context, so a machine
    /// where that fails falls back to the GLArea before anything is built on
    /// the assumption.
    pub fn spawn(globals: Arc<wl::Globals>) -> Result<Handle, String> {
        let (tx, rx) = mpsc::channel();
        let (ready_tx, ready_rx) = mpsc::channel();
        let handle = Handle {
            tx,
            frames: Arc::new(AtomicU64::new(0)),
        };
        let h = handle.clone();
        std::thread::Builder::new()
            .name("aquarium-video".into())
            .spawn(move || run(globals, rx, h, ready_tx))
            .map_err(|e| format!("spawn video thread: {e}"))?;
        match ready_rx.recv() {
            Ok(Ok(desc)) => {
                eprintln!("aquarium: video thread up, EGL {desc}");
                Ok(handle)
            }
            Ok(Err(e)) => Err(e),
            Err(_) => Err("video thread died during startup".into()),
        }
    }

    pub fn send(&self, cmd: Cmd) {
        let _ = self.tx.send(Msg::Cmd(cmd));
    }

}

/// How long after the last `Resize` to redraw at the new size. Long enough
/// to swallow GTK's two allocation passes, short enough not to show.
const RESIZE_DEBOUNCE: Duration = Duration::from_millis(20);

/// How long the standby's first frame waits for one of the playing picture's
/// swaps to be drawn right after. A little over a frame at 24 fps, and well
/// under the 200 ms after which mpv gives a frame up as dropped.
const WARM_WAIT: Duration = Duration::from_millis(60);

type AttachReply = mpsc::Sender<Result<(), String>>;

/// One mpv core's render context. Generic so the bookkeeping in [`Slots`] can
/// be tested without a GL context.
struct Slot<C> {
    /// What its update callback signs its messages with.
    id: u64,
    ctx: C,
    /// Set by the update callback, cleared when its message is handled.
    dirty: Arc<AtomicBool>,
    /// It has drawn a frame for real, so its shaders and buffers exist and
    /// the next one is on time.
    warmed: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Role {
    Playing,
    Standby,
    Retiring,
}

/// The render contexts there are, by what they are for. Anything that drops a
/// slot needs the EGL context current.
struct Slots<C> {
    next_id: u64,
    playing: Option<Slot<C>>,
    standby: Option<Slot<C>>,
    retiring: Option<Slot<C>>,
}

impl<C> Slots<C> {
    fn new() -> Self {
        Slots { next_id: 1, playing: None, standby: None, retiring: None }
    }

    /// An id no earlier context had, so a late callback can't be taken for
    /// another context's.
    fn new_id(&mut self) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        id
    }

    /// Whose update callback this is; `None` for a context already freed.
    fn role_of(&self, id: u64) -> Option<Role> {
        let is = |s: &Option<Slot<C>>| s.as_ref().is_some_and(|s| s.id == id);
        if is(&self.playing) {
            Some(Role::Playing)
        } else if is(&self.standby) {
            Some(Role::Standby)
        } else if is(&self.retiring) {
            Some(Role::Retiring)
        } else {
            None
        }
    }

    /// Whether a standby may be made now, or why not.
    fn standby_allowed(&self) -> Result<(), String> {
        if self.playing.is_none() {
            return Err("nothing is playing to hand over from".into());
        }
        if self.standby.is_some() {
            return Err("a standby is already there".into());
        }
        Ok(())
    }

    /// The standby takes over and the playing slot starts retiring, in place
    /// of (and after freeing) any still there from an earlier swap.
    fn promote(&mut self) -> bool {
        let Some(new) = self.standby.take() else { return false };
        self.retiring = None;
        self.retiring = self.playing.replace(new);
        true
    }

    /// Free the two that aren't on screen.
    fn clear_hidden(&mut self) {
        self.standby = None;
        self.retiring = None;
    }

    fn clear(&mut self) {
        self.clear_hidden();
        self.playing = None;
    }

    fn is_empty(&self) -> bool {
        self.playing.is_none() && self.standby.is_none() && self.retiring.is_none()
    }
}

/// How far either side of a promote [`Gaps`] looks.
const GAP_WINDOW: Duration = Duration::from_secs(1);

/// The time between swaps around a hand-over, for `AQUARIUM_SURFACE_TEST`: a
/// long one is a stutter the viewer saw.
#[derive(Default)]
struct Gaps {
    /// Recent swaps, oldest first, a little over [`GAP_WINDOW`] of them.
    swaps: VecDeque<Instant>,
    /// The longest gap since the standby was asked for, while there is one.
    readying: Option<Duration>,
    /// When the last promote was, until its line has been logged.
    promoted: Option<Instant>,
}

impl Gaps {
    /// A frame was swapped at `now`. Returns the promote's line once
    /// [`GAP_WINDOW`] has passed since it.
    fn swapped(&mut self, now: Instant) -> Option<String> {
        if let (Some(longest), Some(last)) = (self.readying.as_mut(), self.swaps.back()) {
            *longest = (*longest).max(now.duration_since(*last));
        }
        self.swaps.push_back(now);
        // While a promote waits for its line, everything from the second
        // before it is still needed.
        let from = self.promoted.unwrap_or(now);
        while self.swaps.front().is_some_and(|t| from.duration_since(*t) > GAP_WINDOW * 2) {
            self.swaps.pop_front();
        }
        let at = self.promoted.filter(|at| now.duration_since(*at) > GAP_WINDOW)?;
        self.promoted = None;
        let (before, across, after) = gaps_around(self.swaps.make_contiguous(), at);
        let ms = |d: Duration| d.as_secs_f64() * 1e3;
        Some(format!(
            "swap gaps: longest in the second before {:.1} ms, across the change {:.1} ms, in the second after {:.1} ms",
            ms(before),
            ms(across),
            ms(after)
        ))
    }

    /// Nothing is being drawn for a while on purpose (out of sight): the time
    /// until the next swap is not a gap.
    fn interrupted(&mut self) {
        self.swaps.clear();
        self.promoted = None;
    }
}

/// The longest gap that ended in the [`GAP_WINDOW`] before `at`, the one `at`
/// falls in, and the longest that ended in the window after that one. `swaps`
/// is oldest first; a gap there is no swap for is zero.
fn gaps_around(swaps: &[Instant], at: Instant) -> (Duration, Duration, Duration) {
    let (mut before, mut across, mut after) = (Duration::ZERO, Duration::ZERO, Duration::ZERO);
    for pair in swaps.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        let gap = b.duration_since(a);
        if b < at {
            if at.duration_since(b) <= GAP_WINDOW {
                before = before.max(gap);
            }
        } else if a < at {
            across = gap;
        } else if b.duration_since(at) <= GAP_WINDOW {
            after = after.max(gap);
        }
    }
    (before, across, after)
}

/// The standby's first frame is waiting to be drawn off screen.
#[derive(Clone, Copy)]
struct Warm {
    /// `Handle::frames` when it arrived: once that has moved on, the playing
    /// picture has just been swapped.
    frames: u64,
    /// Draw it by then anyway (paused, or out of sight).
    by: Instant,
}

/// Free a render context beside the one that is playing; the EGL context must
/// be current. If its core is only waiting for this to be destroyed, that is
/// done on a thread of its own: mpv takes 50 to 100 ms over it, which here
/// would be a frame or two of the playing picture.
fn free_slot(slot: Slot<RenderCtx>) {
    let core = slot.ctx.core();
    drop(slot);
    destroy_elsewhere(core);
}

/// Let go of `last`, on another thread.
fn destroy_elsewhere<T: Send + 'static>(last: T) {
    let thread = std::thread::Builder::new().name("aquarium-core-end".into());
    if let Err(e) = thread.spawn(move || drop(last)) {
        crate::debug_log_line(&format!("hand-over: no thread to end the old core on: {e}"));
    }
}

struct State {
    globals: Arc<wl::Globals>,
    egl: EglContext,
    handle: Handle,
    tx: mpsc::Sender<Msg>,
    sub: Option<Arc<wl::Subsurface>>,
    win: Option<EglWindowSurface>,
    slots: Slots<RenderCtx>,
    warm: Option<Warm>,
    gaps: Gaps,
    /// Geometry for `sub`, i.e. measured in the toplevel `sub` hangs off.
    /// `None` means nothing may be drawn: a frame at a stale size, or at a
    /// position meant for another toplevel, is worse than no frame.
    size: Option<Size>,
    /// A `Resize` for a toplevel `sub` does not (yet) hang off. Entering
    /// picture-in-picture, `show_all` on the floating window allocates the
    /// placeholder before the GTK thread has made the new subsurface, so the
    /// size arrives first; leaving, the subsurface is made first and the
    /// allocation follows a frame later. Either way the size is applied when
    /// both halves are here, and the old toplevel's size is never drawn on
    /// the new one.
    pending: Option<(usize, Size)>,
    visible: bool,
    /// Where a player card shows through. The EGL surface has an alpha
    /// channel only while there is one.
    hole: Option<Hole>,
    pending_attach: Option<(Arc<Mpv>, AttachReply)>,
    redraw_at: Option<Instant>,
    /// The size changed since the EGL window surface was created, so the
    /// next draw rebuilds it at the new size instead of drawing into it.
    ///
    /// `wl_egl_window_resize` is not enough. Mesa allocates the back buffer
    /// the first time anything validates the drawable — `eglMakeCurrent`,
    /// mpv setting up its render context, any draw — and a resize after that
    /// only takes effect once that buffer has been swapped out. Between the
    /// EGL surface's creation and its first swap, and after any GL activity
    /// while a frame is not being drawn, a resize is therefore ignored and
    /// the next swap attaches a buffer at the *old* size. The first run did
    /// exactly that: a 1×1 buffer under `set_buffer_scale(2)`, which is a
    /// protocol error, which is a disconnect. Recreating the surface at the
    /// new size sidesteps the whole question.
    win_stale: bool,
    /// When the last frame was swapped, for the stutter diagnostic in
    /// `draw` (debug builds of the log only).
    last_draw: Option<Instant>,
    /// The compositor has stopped answering frame callbacks: the surface is
    /// out of sight, and frames are consumed without being drawn (`draw`).
    hidden: bool,
    /// Frames consumed without drawing since it went out of sight.
    skipped: u64,
    /// When a real frame was last drawn while hidden, to find out whether the
    /// surface is still hidden or the compositor lost an answer.
    last_probe: Instant,
}

/// The EGL buffer for a size: logical × scale, at the height mpv fits to;
/// 1×1 with no size yet.
fn buffer_dims_of(size: Option<Size>) -> (i32, i32) {
    match size {
        Some(s) => (s.w_css * s.scale, s.full_h_css * s.scale),
        None => (1, 1),
    }
}

/// `size` cropped for a fullscreen bar `bar_css` tall: only the visible height
/// changes, and never below 1.
fn clipped(mut size: Size, bar_css: i32) -> Size {
    size.vis_h_css = (size.full_h_css - bar_css.max(0)).max(1);
    size
}

/// A redraw already due earlier than `at` stands; otherwise `at`.
fn earliest(due: Option<Instant>, at: Instant) -> Instant {
    match due {
        Some(t) if t < at => t,
        _ => at,
    }
}

/// While hidden, draw one real frame this often anyway, with a fresh frame
/// callback. Costs nothing worth measuring; guarantees a lost callback can
/// freeze the picture for at most this long.
const HIDDEN_PROBE_EVERY: Duration = Duration::from_secs(2);

impl State {
    fn debug(&self) -> bool {
        crate::surface::debug_enabled()
    }

    fn buffer_dims(&self) -> (i32, i32) {
        buffer_dims_of(self.size)
    }

    /// (Re)build the EGL window surface on the current subsurface at the
    /// current size and make it current. The previous one is dropped only
    /// after the new one is current, so the render context never has a
    /// moment without a surface to be current on.
    fn recreate_win(&mut self) -> bool {
        let Some(sub) = self.sub.clone() else {
            return false;
        };
        let (w, h) = self.buffer_dims();
        let win = match EglWindowSurface::new(&self.egl, sub.surface as *mut c_void, w, h, self.hole.is_some()) {
            Ok(w) => w,
            Err(e) => {
                eprintln!("aquarium: video thread: {e}");
                return false;
            }
        };
        if !self.egl.make_current(&win) {
            eprintln!("aquarium: video thread: eglMakeCurrent failed");
            return false;
        }
        // mpv paces frames itself; a swap that waited for the compositor's
        // frame callback would stall forever on an occluded subsurface.
        self.egl.set_swap_interval(0);
        if self.debug() {
            let (sid, ssid) = sub.ids();
            eprintln!(
                "aquarium: video thread: EGL window on wl_surface#{sid} (wl_subsurface#{ssid}), buffer {}x{}",
                win.w, win.h
            );
        }
        self.win = Some(win);
        self.win_stale = false;
        true
    }

    fn set_surface(&mut self, sub: Arc<wl::Subsurface>) {
        // The size that was for the previous toplevel is not for this one.
        // A size that arrived ahead of us for this toplevel is.
        let parent = sub.parent as usize;
        let size = match self.pending {
            Some((p, s)) if p == parent => Some(s),
            _ => None,
        };
        let old_sub = self.sub.replace(sub.clone());
        self.hidden = false;
        let old_size = self.size;
        self.size = size;
        if !self.recreate_win() {
            // Keep whatever was there; the old subsurface may still work.
            self.sub = old_sub;
            self.size = old_size;
            return;
        }
        if size.is_some() {
            self.pending = None;
        }
        if let Some(old) = old_sub {
            old.destroy();
            self.globals.flush();
        }
        self.apply_size();
        if self.debug() && self.size.is_none() {
            eprintln!("aquarium: video thread: waiting for the new toplevel's size before drawing");
        }
        self.try_attach();
        self.schedule_redraw(Duration::ZERO);
    }

    fn try_attach(&mut self) {
        if self.win.is_none() || self.pending_attach.is_none() {
            return;
        }
        let (mpv, reply) = self.pending_attach.take().unwrap();
        match self.new_slot(mpv) {
            Ok(slot) => {
                if self.debug() {
                    if let Some(g) = crate::gl::api() {
                        let name = |e: u32| unsafe {
                            let p = (g.get_string)(e);
                            if p.is_null() {
                                "?".to_string()
                            } else {
                                std::ffi::CStr::from_ptr(p as *const _).to_string_lossy().into_owned()
                            }
                        };
                        eprintln!(
                            "aquarium: video thread: render context up, GL vendor={} renderer={}",
                            name(0x1F00),
                            name(0x1F01)
                        );
                    }
                }
                self.slots.playing = Some(slot);
                let _ = reply.send(Ok(()));
            }
            Err(e) => {
                let _ = reply.send(Err(e));
            }
        }
    }

    /// A render context for this core, with its updates signed. The EGL
    /// context must be current.
    fn new_slot(&mut self, mpv: Arc<Mpv>) -> Result<Slot<RenderCtx>, String> {
        let native = NativeDisplay::Wayland(self.globals.display as *mut c_void);
        let mut ctx = RenderCtx::new(mpv, native, true)?;
        let id = self.slots.new_id();
        let dirty = Arc::new(AtomicBool::new(false));
        let (tx, flag) = (self.tx.clone(), dirty.clone());
        ctx.set_update_callback(move || {
            // mpv's thread. One message per burst of callbacks.
            if !flag.swap(true, Ordering::AcqRel) {
                let _ = tx.send(Msg::Update(id));
            }
        });
        Ok(Slot { id, ctx, dirty, warmed: false })
    }

    fn make_current(&self) {
        if let Some(win) = &self.win {
            self.egl.make_current(win);
        }
    }

    fn detach(&mut self) {
        if !self.slots.is_empty() {
            self.make_current();
            self.slots.clear();
        }
        self.standby_gone();
        self.pending_attach = None;
    }

    /// See [`Cmd::Standby`].
    fn standby(&mut self, mpv: Arc<Mpv>) -> Result<(), String> {
        if self.win.is_none() {
            return Err("no video surface".into());
        }
        self.slots.standby_allowed()?;
        self.make_current();
        let started = Instant::now();
        if self.debug() {
            self.gaps.readying = Some(Duration::ZERO);
        }
        match self.new_slot(mpv) {
            Ok(slot) => {
                self.hand_over_log(&format!(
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

    /// See [`Cmd::Promote`].
    fn promote(&mut self) -> bool {
        self.make_current();
        let at = Instant::now();
        if !self.slots.promote() {
            return false;
        }
        self.standby_gone();
        if self.debug() {
            self.gaps.promoted = Some(at);
        }
        self.draw();
        let warmed = self.slots.playing.as_ref().is_some_and(|s| s.warmed);
        self.hand_over_log(&format!(
            "swapped to the standby, first frame in {} ms (warmed up: {warmed})",
            at.elapsed().as_millis()
        ));
        true
    }

    /// See [`Cmd::Retire`].
    fn retire(&mut self) {
        if self.slots.retiring.is_none() {
            return;
        }
        self.make_current();
        let started = Instant::now();
        if let Some(slot) = self.slots.retiring.take() {
            free_slot(slot);
        }
        self.hand_over_log(&format!("old render context freed in {} ms", started.elapsed().as_millis()));
    }

    /// See [`Cmd::DropStandby`].
    fn drop_standby(&mut self) {
        if self.slots.standby.is_none() {
            return;
        }
        self.make_current();
        if let Some(slot) = self.slots.standby.take() {
            free_slot(slot);
        }
        self.standby_gone();
        self.hand_over_log("standby dropped");
    }

    /// There is no standby any more, whatever became of it.
    fn standby_gone(&mut self) {
        self.warm = None;
        if let Some(longest) = self.gaps.readying.take() {
            self.hand_over_log(&format!(
                "longest gap between frames while the standby was there: {:.1} ms",
                longest.as_secs_f64() * 1e3
            ));
        }
    }

    fn hand_over_log(&self, msg: &str) {
        crate::debug_log_line(&format!("hand-over: {msg}"));
        if self.debug() {
            eprintln!("aquarium: hand-over: {msg} (at {})", crate::now_ms());
        }
    }

    /// An update callback from render context `id`. `update()` must be called
    /// for every one under advanced control, rendered or not.
    fn update(&mut self, id: u64) {
        let role = self.slots.role_of(id);
        let slot = match role {
            Some(Role::Playing) => self.slots.playing.as_ref(),
            Some(Role::Standby) => self.slots.standby.as_ref(),
            Some(Role::Retiring) => self.slots.retiring.as_ref(),
            // Sent by a context that has been freed since.
            None => None,
        };
        let Some(slot) = slot else { return };
        slot.dirty.store(false, Ordering::Release);
        if slot.ctx.update() & RenderCtx::UPDATE_FRAME == 0 {
            return;
        }
        match role {
            // A hidden frame is simply dropped.
            Some(Role::Playing) => self.draw(),
            // Its first frame is drawn for real, off screen: without that the
            // first one on screen would be the one to compile the shaders,
            // some 80 ms. That holds this thread up, so it is left until the
            // playing picture has just been swapped and has the longest to
            // wait for its next frame.
            Some(Role::Standby) if !slot.warmed && self.size.is_some() => {
                if self.warm.is_none() {
                    self.warm = Some(Warm {
                        frames: self.handle.frames.load(Ordering::Relaxed),
                        by: Instant::now() + WARM_WAIT,
                    });
                }
            }
            // Frames nobody sees. For the retiring one, taking them is what
            // lets the old core's video wind down.
            _ => {
                if let Err(e) = slot.ctx.render_skip() {
                    eprintln!("aquarium: video thread: {e}");
                }
                slot.ctx.report_swap();
            }
        }
    }

    /// Whether the standby's waiting first frame should be drawn now.
    fn warm_due(&self) -> bool {
        self.warm.is_some_and(|w| {
            self.handle.frames.load(Ordering::Relaxed) != w.frames || Instant::now() >= w.by
        })
    }

    /// Draw the standby's first frame into a buffer nobody sees.
    fn warm_up(&mut self) {
        self.warm = None;
        self.make_current();
        let (w, h) = self.buffer_dims();
        let (Some(slot), Some(g)) = (self.slots.standby.as_mut(), crate::gl::api()) else { return };
        let started = Instant::now();
        let mut off = None;
        let fbo = Offscreen::ensure(&mut off, g, w, h).fbo;
        if let Err(e) = slot.ctx.render(fbo as i32, w, h, true) {
            eprintln!("aquarium: video thread: {e}");
        }
        slot.ctx.report_swap();
        slot.warmed = true;
        if let Some(off) = off {
            off.destroy(g);
        }
        self.hand_over_log(&format!("standby warmed up at {w}x{h} in {} ms", started.elapsed().as_millis()));
    }

    fn resize(&mut self, size: Size, parent: usize) {
        let ours = self.sub.as_ref().is_some_and(|s| s.parent as usize == parent);
        if !ours {
            if self.debug() {
                eprintln!(
                    "aquarium: video thread: size {}x{} css is for toplevel {parent:#x}, not the current one; holding",
                    size.w_css, size.full_h_css
                );
            }
            self.pending = Some((parent, size));
            return;
        }
        if self.size == Some(size) {
            return;
        }
        let dims_before = self.buffer_dims();
        self.size = Some(size);
        // Surface state for the new size; applied by the next commit, which
        // is the swap of the first frame drawn at that size.
        self.apply_size();
        // The fullscreen bar reveal changes only the visible height, i.e. the
        // viewport crop: the buffer stays the same size, so the EGL window is
        // fine as it is and the crop lands with the next swap. Only a change
        // of buffer dimensions needs the rebuild.
        if self.buffer_dims() != dims_before {
            self.win_stale = true;
        }
        if self.debug() {
            eprintln!(
                "aquarium: video thread: size {}x{} css, shown {} css, scale {}",
                size.w_css, size.full_h_css, size.vis_h_css, size.scale
            );
        }
        self.schedule_redraw(RESIZE_DEBOUNCE);
    }

    /// See [`Cmd::Clip`]. Nothing to do before the first size: the `Resize`
    /// that brings it already carries the visible height.
    fn clip(&mut self, bar_css: i32) {
        let Some(size) = self.size else { return };
        let size = clipped(size, bar_css);
        let parent = self.sub.as_ref().map(|s| s.parent as usize).unwrap_or(0);
        self.resize(size, parent);
    }

    /// The hole as it falls on the picture at its current size.
    fn shown_hole(&self) -> Option<Hole> {
        let s = self.size?;
        self.hole?.within(s.w_css, s.vis_h_css)
    }

    /// Tell the subsurface about the current size and hole; the next swap
    /// commits it.
    fn apply_size(&self) {
        if let (Some(sub), Some(s)) = (self.sub.as_ref(), self.size) {
            sub.set_size(s.w_css, s.full_h_css, s.vis_h_css, s.scale, self.shown_hole().map(|h| h.bounds()));
        }
    }

    /// See [`Cmd::Hole`].
    fn set_hole(&mut self, hole: Option<Hole>) {
        if self.hole == hole {
            return;
        }
        // An alpha channel comes and goes with the hole, and is a property
        // of the EGL surface.
        if self.hole.is_some() != hole.is_some() {
            self.win_stale = true;
        }
        self.hole = hole;
        self.apply_size();
        self.schedule_redraw(Duration::ZERO);
    }

    fn schedule_redraw(&mut self, after: Duration) {
        if self.can_draw() {
            let at = Instant::now() + after;
            self.redraw_at = Some(earliest(self.redraw_at, at));
        }
    }

    fn can_draw(&self) -> bool {
        self.visible && self.size.is_some() && self.slots.playing.is_some() && self.win.is_some()
    }

    fn draw(&mut self) {
        self.redraw_at = None;
        if !self.can_draw() {
            return;
        }
        // Frame-callback answers and presentation feedback for our surface
        // are only delivered from here. Never blocks, never reads the socket.
        self.globals.dispatch();
        // Nobody can see the picture (minimised, another workspace, the lock
        // screen): hand mpv its frame back undrawn. It counts as rendered, so
        // timing and the dropped-frame counters the adaptive-quality policy
        // watches are untouched — only the scaling passes, the swap and the
        // compositor's share of it are saved. Nothing is committed, so the
        // compositor's answer to the last callback is what brings us back —
        // or, should that answer never come, the probe below.
        if let Some(clock) = self.sub.as_ref().map(|s| s.frames.clone()) {
            if !self.hidden && clock.overdue() {
                self.hidden = true;
                self.skipped = 0;
                self.last_probe = Instant::now();
                if self.debug() {
                    eprintln!("aquarium: video thread: surface out of sight, skipping rendering (at {})", crate::now_ms());
                }
            } else if self.hidden && !clock.pending() {
                self.hidden = false;
                if self.debug() {
                    eprintln!(
                        "aquarium: video thread: surface back in sight after {} skipped frames (at {})",
                        self.skipped,
                        crate::now_ms()
                    );
                }
            }
            if self.hidden {
                if self.last_probe.elapsed() < HIDDEN_PROBE_EVERY {
                    let ctx = &self.slots.playing.as_ref().unwrap().ctx;
                    if let Err(e) = ctx.render_skip() {
                        eprintln!("aquarium: video thread: {e}");
                    }
                    ctx.report_swap();
                    self.skipped += 1;
                    self.last_draw = None;
                    self.gaps.interrupted();
                    return;
                }
                // Draw this one for real, with a callback of its own.
                clock.abandon();
                self.last_probe = Instant::now();
            }
        }
        if self.win_stale && !self.recreate_win() {
            return;
        }
        let (w, h) = self.buffer_dims();
        let ctx = &self.slots.playing.as_ref().unwrap().ctx;
        let win = self.win.as_ref().unwrap();
        if let Err(e) = ctx.render(0, w, h, true) {
            eprintln!("aquarium: video thread: {e}");
        }
        if let (Some(hole), Some(s), Some(g)) = (self.shown_hole(), self.size, crate::gl::api()) {
            crate::gl::punch(g, 0, &hole, s.scale, h);
        }
        // Both are surface state carried by the commit the swap makes.
        if let Some(sub) = self.sub.as_ref() {
            sub.request_frame();
            if self.debug() {
                sub.request_presentation_feedback();
            }
        }
        let swap_started = Instant::now();
        if !self.egl.swap(win) {
            eprintln!("aquarium: video thread: eglSwapBuffers failed");
        }
        if self.debug() && swap_started.elapsed() > Duration::from_millis(30) {
            // Mesa's Wayland EGL blocks in the swap when the compositor has
            // not released a buffer to draw the next frame into. Seen on
            // 2026-09-06 lining up with gnome-shell's main loop pausing
            // ~100 ms every 10 s (its own per-repaint SetBacklight stream
            // stops for the same interval): the periodic stutter reported
            // for local playback was the compositor, not the player.
            eprintln!(
                "aquarium: video thread: swap took {} ms (at {})",
                swap_started.elapsed().as_millis(),
                crate::now_ms()
            );
        }
        ctx.report_swap();
        let n = self.handle.frames.fetch_add(1, Ordering::Relaxed);
        if self.debug() {
            // A frame that took more than two of its predecessors' intervals
            // to arrive is a stutter the viewer saw; log it with the time so
            // it can be lined up against whatever else the app was doing.
            let now = Instant::now();
            if let Some(last) = self.last_draw {
                let gap = now.duration_since(last);
                if gap > Duration::from_millis(80) {
                    eprintln!(
                        "aquarium: video thread: frame #{n} came {} ms after the previous one (at {})",
                        gap.as_millis(),
                        crate::now_ms()
                    );
                }
            }
            self.last_draw = Some(now);
            if let Some(line) = self.gaps.swapped(now) {
                self.hand_over_log(&line);
            }
        }
        if self.debug() && n.is_multiple_of(240) {
            // How the compositor has been showing our frames: `zero-copy` is
            // a display plane scanning out mpv's buffer directly, the rest
            // were composited by the GPU first.
            let (presented, zero_copy, discarded) = crate::wl::presentation_stats();
            eprintln!(
                "aquarium: video thread: frame #{n} at {w}x{h}; presented {presented}, zero-copy {zero_copy}, discarded {discarded}"
            );
        }
    }

    fn hide(&mut self) {
        self.visible = false;
        self.size = None;
        self.pending = None;
        self.redraw_at = None;
        if let Some(sub) = &self.sub {
            sub.unmap();
            self.globals.flush();
        }
        // The hand-over was for a picture that is no longer there.
        if self.slots.standby.is_some() || self.slots.retiring.is_some() {
            self.make_current();
            self.slots.clear_hidden();
        }
        self.standby_gone();
        self.gaps.interrupted();
    }
}

fn run(
    globals: Arc<wl::Globals>,
    rx: mpsc::Receiver<Msg>,
    handle: Handle,
    ready: mpsc::Sender<Result<String, String>>,
) {
    let display = match EglDisplay::new(globals.display as *mut c_void) {
        Ok(d) => d,
        Err(e) => {
            let _ = ready.send(Err(e));
            return;
        }
    };
    let egl = match EglContext::new(&display) {
        Ok(c) => c,
        Err(e) => {
            let _ = ready.send(Err(e));
            return;
        }
    };
    let _ = ready.send(Ok(display.describe()));

    let tx = handle.tx.clone();
    let mut st = State {
        globals,
        egl,
        handle,
        tx,
        sub: None,
        win: None,
        slots: Slots::new(),
        warm: None,
        gaps: Gaps::default(),
        size: None,
        pending: None,
        visible: false,
        hole: None,
        pending_attach: None,
        redraw_at: None,
        win_stale: false,
        last_draw: None,
        hidden: false,
        skipped: 0,
        last_probe: Instant::now(),
    };

    loop {
        if st.warm_due() {
            st.warm_up();
        }
        let wake_at = match (st.redraw_at, st.warm) {
            (Some(at), Some(w)) => Some(at.min(w.by)),
            (at, w) => at.or(w.map(|w| w.by)),
        };
        let msg = match wake_at {
            Some(at) => match rx.recv_timeout(at.saturating_duration_since(Instant::now())) {
                Ok(m) => m,
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    if st.redraw_at.is_some_and(|at| at <= Instant::now()) {
                        st.draw();
                    }
                    continue;
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            },
            None => match rx.recv() {
                Ok(m) => m,
                Err(_) => break,
            },
        };
        match msg {
            Msg::Cmd(Cmd::Surface(sub)) => st.set_surface(sub),
            Msg::Cmd(Cmd::Attach { mpv, reply }) => {
                st.detach();
                st.pending_attach = Some((mpv, reply));
                st.try_attach();
                st.schedule_redraw(Duration::ZERO);
            }
            Msg::Cmd(Cmd::Detach) => st.detach(),
            Msg::Cmd(Cmd::Standby { mpv, reply }) => {
                let _ = reply.send(st.standby(mpv));
            }
            Msg::Cmd(Cmd::Promote { reply }) => {
                let _ = reply.send(st.promote());
            }
            Msg::Cmd(Cmd::Retire) => st.retire(),
            Msg::Cmd(Cmd::DropStandby) => st.drop_standby(),
            Msg::Cmd(Cmd::Resize { size, parent }) => st.resize(size, parent),
            Msg::Cmd(Cmd::Clip { bar_css }) => st.clip(bar_css),
            Msg::Cmd(Cmd::Hole(hole)) => st.set_hole(hole),
            Msg::Cmd(Cmd::Show) => {
                st.visible = true;
                st.schedule_redraw(Duration::ZERO);
            }
            Msg::Cmd(Cmd::Hide) => st.hide(),
            Msg::Update(id) => st.update(id),
        }
    }

    // The GTK side is gone (channel closed): free what needs the context.
    st.detach();
    st.win = None;
    if let Some(sub) = st.sub.take() {
        sub.destroy();
        st.globals.flush();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn size(w: i32, full: i32, vis: i32, scale: i32) -> Size {
        Size { w_css: w, full_h_css: full, vis_h_css: vis, scale }
    }

    /// The buffer is a whole multiple of the scale (a buffer that isn't is a
    /// protocol error and a disconnect), at the height mpv fits to.
    #[test]
    fn buffers_are_logical_size_times_scale() {
        assert_eq!(buffer_dims_of(None), (1, 1));
        assert_eq!(buffer_dims_of(Some(size(1440, 960, 888, 2))), (2880, 1920));
        assert_eq!(buffer_dims_of(Some(size(640, 360, 360, 1))), (640, 360));
    }

    /// The bar reveal crops the visible height only; the buffer, and so the
    /// picture, stays put.
    #[test]
    fn a_clip_changes_only_the_visible_height() {
        let full = size(1440, 960, 960, 2);
        let c = clipped(full, 72);
        assert_eq!(c, size(1440, 960, 888, 2));
        assert_eq!(buffer_dims_of(Some(c)), buffer_dims_of(Some(full)));
        assert_eq!(clipped(c, 0), full, "hiding the bar uncrops");
        assert_eq!(clipped(full, -5), full, "a negative bar is no bar");
        assert_eq!(clipped(full, 5000).vis_h_css, 1, "never below one pixel");
    }

    /// GTK allocates twice per window resize; the earlier deadline wins so a
    /// burst of resizes still redraws on time.
    #[test]
    fn the_earliest_redraw_wins() {
        let now = Instant::now();
        let later = now + Duration::from_millis(20);
        assert_eq!(earliest(None, later), later);
        assert_eq!(earliest(Some(now), later), now);
        assert_eq!(earliest(Some(later), now), now);
        assert_eq!(earliest(Some(now), now), now);
    }

    #[test]
    fn timing_constants_are_what_the_comments_promise() {
        assert_eq!(RESIZE_DEBOUNCE, Duration::from_millis(20));
        assert_eq!(HIDDEN_PROBE_EVERY, Duration::from_secs(2));
        // Longer than a frame at 24 fps, shorter than mpv waits for one.
        assert!(WARM_WAIT > Duration::from_millis(42) && WARM_WAIT < Duration::from_millis(200));
    }

    /// Destroying a core takes mpv several frames' time.
    #[test]
    fn a_core_is_not_destroyed_on_the_video_thread() {
        struct Core(mpsc::Sender<std::thread::ThreadId>);
        impl Drop for Core {
            fn drop(&mut self) {
                let _ = self.0.send(std::thread::current().id());
            }
        }
        let (tx, rx) = mpsc::channel();
        destroy_elsewhere(Arc::new(Core(tx)));
        let on = rx.recv_timeout(Duration::from_secs(5)).expect("never destroyed");
        assert_ne!(on, std::thread::current().id());
    }

    fn slot(slots: &mut Slots<Arc<()>>) -> Slot<Arc<()>> {
        Slot { id: slots.new_id(), ctx: Arc::new(()), dirty: Arc::new(AtomicBool::new(false)), warmed: false }
    }

    /// Playing (id 1) and a standby (id 2).
    fn playing_and_standby() -> Slots<Arc<()>> {
        let mut s = Slots::new();
        s.playing = Some(slot(&mut s));
        s.standby = Some(slot(&mut s));
        s
    }

    #[test]
    fn an_update_goes_to_the_context_it_came_from() {
        let mut s = playing_and_standby();
        assert_eq!((s.role_of(1), s.role_of(2)), (Some(Role::Playing), Some(Role::Standby)));
        assert!(s.promote());
        assert_eq!((s.role_of(1), s.role_of(2)), (Some(Role::Retiring), Some(Role::Playing)));
    }

    /// A callback can still be in the queue when its context is freed, and
    /// must not be taken for the next one's.
    #[test]
    fn an_update_from_a_freed_context_is_ignored() {
        let mut s = playing_and_standby();
        s.standby = None;
        assert_eq!(s.role_of(2), None);
        s.standby = Some(slot(&mut s));
        assert_eq!(s.role_of(2), None);
        assert_eq!(s.role_of(3), Some(Role::Standby));
        assert_eq!(s.role_of(99), None);
    }

    #[test]
    fn a_standby_needs_a_playing_context_and_no_other_standby() {
        let mut s = Slots::new();
        assert!(s.standby_allowed().is_err(), "nothing playing");
        s.playing = Some(slot(&mut s));
        assert!(s.standby_allowed().is_ok());
        s.standby = Some(slot(&mut s));
        assert!(s.standby_allowed().is_err(), "one is there");
        assert!(s.promote());
        assert!(s.standby_allowed().is_ok(), "a retiring one is no obstacle");
    }

    #[test]
    fn a_promote_with_no_standby_changes_nothing() {
        let mut s = Slots::new();
        assert!(!s.promote());
        s.playing = Some(slot(&mut s));
        assert!(!s.promote());
        assert_eq!(s.role_of(1), Some(Role::Playing));
        assert!(s.retiring.is_none());
    }

    /// The old context is kept (freeing it at the swap stalls the picture),
    /// and one still there from the swap before goes.
    #[test]
    fn a_promote_retires_the_playing_context() {
        let mut s = playing_and_standby();
        let first = Arc::downgrade(&s.playing.as_ref().unwrap().ctx);
        assert!(s.promote());
        assert!(first.upgrade().is_some(), "kept until it is retired");
        assert!(s.standby.is_none());
        s.standby = Some(slot(&mut s));
        assert!(s.promote());
        assert!(first.upgrade().is_none(), "freed by the next swap");
        assert_eq!((s.role_of(2), s.role_of(3)), (Some(Role::Retiring), Some(Role::Playing)));
    }

    /// `Detach` frees all three; `Hide` the two that aren't on screen, as it
    /// has always left the playing one for the `Detach` or `Attach` to come.
    #[test]
    fn detach_and_hide_free_the_hidden_contexts() {
        let full = || {
            let mut s = playing_and_standby();
            s.promote();
            s.standby = Some(slot(&mut s));
            s
        };
        let mut s = full();
        s.clear_hidden();
        assert!(s.standby.is_none() && s.retiring.is_none());
        assert!(s.playing.is_some() && !s.is_empty());
        let mut s = full();
        s.clear();
        assert!(s.is_empty());
    }

    #[test]
    fn gaps_are_sorted_into_before_across_and_after() {
        let t = Instant::now();
        let ms = Duration::from_millis;
        let swaps: Vec<_> = [0, 500, 1500, 1540, 1610, 1650, 1700, 2600, 4000].map(|m| t + ms(m)).into();
        // The change at 1600: 500 → 1500 ended within the second before it,
        // 2600 → 4000 too long after it.
        assert_eq!(gaps_around(&swaps, t + ms(1600)), (ms(1000), ms(70), ms(900)));
        assert_eq!(gaps_around(&[], t), (Duration::ZERO, Duration::ZERO, Duration::ZERO));
    }

    #[test]
    fn the_gap_log_covers_the_readying_and_reports_a_promote_once() {
        let t = Instant::now();
        let ms = Duration::from_millis;
        let mut g = Gaps::default();
        assert_eq!(g.swapped(t), None);
        g.swapped(t + ms(300));
        assert_eq!(g.readying, None, "no standby, nothing measured");
        g.readying = Some(Duration::ZERO);
        g.swapped(t + ms(340));
        g.swapped(t + ms(410));
        g.swapped(t + ms(450));
        assert_eq!(g.readying, Some(ms(70)));
        g.promoted = Some(t + ms(455));
        assert_eq!(g.swapped(t + ms(462)), None);
        assert_eq!(g.swapped(t + ms(1400)), None, "the second isn't over");
        let line = g.swapped(t + ms(1460)).unwrap();
        assert!(line.contains("before 300.0 ms, across the change 12.0 ms, in the second after 938.0 ms"), "{line}");
        assert_eq!(g.swapped(t + ms(1500)), None);
        // Out of sight: the time away is not a gap.
        g.readying = Some(Duration::ZERO);
        g.interrupted();
        g.swapped(t + ms(9000));
        assert_eq!(g.readying, Some(Duration::ZERO));
    }

    /// The list stays a couple of seconds long however long the film.
    #[test]
    fn the_gap_log_forgets_old_swaps() {
        let t = Instant::now();
        let mut g = Gaps::default();
        for i in 0..1000 {
            g.swapped(t + Duration::from_millis(i * 42));
        }
        assert!(g.swaps.len() < 60, "{}", g.swaps.len());
    }
}
