//! The render contexts of the two mpv cores there are during a hand-over
//! (AUTO-HANDOVER-PLAN.md §4 and §7), for either video backend: which is which,
//! how each is let go, and how long the picture stood still meanwhile. The
//! drawing is the backend's: `video_thread.rs` on the subsurface, on a thread
//! of its own; `surface.rs` on the GtkGLArea, on the GTK thread.
use crate::render::RenderCtx;
use std::collections::VecDeque;
use std::sync::atomic::AtomicBool;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// How long the standby's first frame waits for one of the playing picture's
/// swaps to be drawn right after. A little over a frame at 24 fps, and well
/// under the 200 ms after which mpv gives a frame up as dropped.
pub const WARM_WAIT: Duration = Duration::from_millis(60);

/// One mpv core's render context. Generic so the bookkeeping in [`Slots`] can
/// be tested without a GL context.
pub struct Slot<C> {
    /// What its update callback signs its messages with.
    pub id: u64,
    pub ctx: C,
    /// Set by the update callback, cleared when its message is handled.
    pub dirty: Arc<AtomicBool>,
    /// It has drawn a frame for real, so its shaders and buffers exist and
    /// the next one is on time.
    pub warmed: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Playing,
    Standby,
    Retiring,
}

/// The render contexts there are, by what they are for. Anything that drops a
/// slot needs the GL context they share current.
pub struct Slots<C> {
    next_id: u64,
    pub playing: Option<Slot<C>>,
    pub standby: Option<Slot<C>>,
    pub retiring: Option<Slot<C>>,
}

impl<C> Slots<C> {
    pub fn new() -> Self {
        Slots { next_id: 1, playing: None, standby: None, retiring: None }
    }

    /// An id no earlier context had, so a late callback can't be taken for
    /// another context's.
    pub fn new_id(&mut self) -> u64 {
        let id = self.next_id;
        self.next_id += 1;
        id
    }

    /// Whose update callback this is; `None` for a context already freed.
    pub fn role_of(&self, id: u64) -> Option<Role> {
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

    pub fn get(&self, role: Role) -> Option<&Slot<C>> {
        match role {
            Role::Playing => self.playing.as_ref(),
            Role::Standby => self.standby.as_ref(),
            Role::Retiring => self.retiring.as_ref(),
        }
    }

    /// Whether a standby may be made now, or why not.
    pub fn standby_allowed(&self) -> Result<(), String> {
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
    pub fn promote(&mut self) -> bool {
        let Some(new) = self.standby.take() else { return false };
        self.retiring = None;
        self.retiring = self.playing.replace(new);
        true
    }

    /// Free the two that aren't on screen.
    pub fn clear_hidden(&mut self) {
        self.standby = None;
        self.retiring = None;
    }

    pub fn clear(&mut self) {
        self.clear_hidden();
        self.playing = None;
    }

    pub fn is_empty(&self) -> bool {
        self.playing.is_none() && self.standby.is_none() && self.retiring.is_none()
    }
}

/// Work for a hand-over that takes about as long as a frame or longer, on the
/// GtkGLArea backend. Done straight after the playing picture has been drawn,
/// which is when it is noticed least.
#[derive(Debug, PartialEq, Eq)]
pub enum Job<A> {
    /// Make the standby's render context.
    Attach(A),
    /// Draw the standby's first frame off screen, so that its shaders and
    /// buffers are there when it is swapped in.
    Warm,
    /// Free the retiring context.
    Retire,
}

/// Those waiting, in order.
pub struct Jobs<A>(VecDeque<Job<A>>);

impl<A> Jobs<A> {
    pub fn new() -> Self {
        Jobs(VecDeque::new())
    }

    /// `false` if it is a warm-up and one is waiting already: the standby can
    /// report its first frame more than once.
    pub fn add(&mut self, job: Job<A>) -> bool {
        if matches!(job, Job::Warm) && self.0.iter().any(|j| matches!(j, Job::Warm)) {
            return false;
        }
        self.0.push_back(job);
        true
    }

    pub fn next(&mut self) -> Option<Job<A>> {
        self.0.pop_front()
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// The standby was dropped, or is no longer wanted.
    pub fn standby_gone(&mut self) {
        self.0.retain(|j| matches!(j, Job::Retire));
    }

    pub fn clear(&mut self) {
        self.0.clear();
    }
}

/// How far either side of a promote [`Gaps`] looks.
const GAP_WINDOW: Duration = Duration::from_secs(1);

/// The time between swaps around a hand-over, for `AQUARIUM_SURFACE_TEST`: a
/// long one is a stutter the viewer saw.
#[derive(Default)]
pub struct Gaps {
    /// Recent swaps, oldest first, a little over [`GAP_WINDOW`] of them.
    swaps: VecDeque<Instant>,
    /// The longest gap since the standby was asked for, while there is one.
    pub readying: Option<Duration>,
    /// When the last promote was, until its line has been logged.
    pub promoted: Option<Instant>,
}

impl Gaps {
    /// A frame was swapped at `now`. Returns the promote's line once
    /// [`GAP_WINDOW`] has passed since it.
    pub fn swapped(&mut self, now: Instant) -> Option<String> {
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
    pub fn interrupted(&mut self) {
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

/// Free a render context beside the one that is playing; the GL context must
/// be current. If its core is only waiting for this to be destroyed, that is
/// done on a thread of its own: mpv takes 50 to 100 ms over it, which here
/// would be a frame or two of the playing picture.
pub fn free_slot(slot: Slot<RenderCtx>) {
    let core = slot.ctx.core();
    drop(slot);
    destroy_elsewhere(core);
}

/// Let go of `last`, on another thread.
pub fn destroy_elsewhere<T: Send + 'static>(last: T) {
    let thread = std::thread::Builder::new().name("aquarium-core-end".into());
    if let Err(e) = thread.spawn(move || drop(last)) {
        crate::debug_log_line(&format!("hand-over: no thread to end the old core on: {e}"));
    }
}

/// A line about the standby or the swap, for debug.log, and with the time for
/// a run with `AQUARIUM_SURFACE_TEST`.
pub fn hand_over_log(msg: &str) {
    crate::debug_log_line(&format!("hand-over: {msg}"));
    if crate::surface::debug_enabled() {
        eprintln!("aquarium: hand-over: {msg} (at {})", crate::now_ms());
    }
}

/// The line for the longest gap [`Gaps::readying`] saw.
pub fn readying_line(longest: Duration) -> String {
    format!("longest gap between frames while the standby was there: {:.1} ms", longest.as_secs_f64() * 1e3)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    #[test]
    fn a_warm_up_waits_for_a_frame_but_not_until_mpv_drops_one() {
        // Longer than a frame at 24 fps, shorter than mpv waits for one.
        assert!(WARM_WAIT > Duration::from_millis(42) && WARM_WAIT < Duration::from_millis(200));
    }

    /// Destroying a core takes mpv several frames' time.
    #[test]
    fn a_core_is_not_destroyed_on_the_drawing_thread() {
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

    #[test]
    fn a_role_gets_its_own_slot() {
        let mut s = playing_and_standby();
        let id = |s: &Slots<Arc<()>>, r| s.get(r).map(|x| x.id);
        assert_eq!((id(&s, Role::Playing), id(&s, Role::Standby), id(&s, Role::Retiring)), (Some(1), Some(2), None));
        assert!(s.promote());
        assert_eq!((id(&s, Role::Playing), id(&s, Role::Standby), id(&s, Role::Retiring)), (Some(2), None, Some(1)));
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

    #[test]
    fn jobs_are_done_in_order_and_a_warm_up_only_once() {
        let mut jobs = Jobs::new();
        assert!(jobs.is_empty());
        assert!(jobs.add(Job::Retire) && jobs.add(Job::Attach(7)) && jobs.add(Job::Warm));
        assert!(!jobs.add(Job::Warm));
        assert_eq!((jobs.next(), jobs.next()), (Some(Job::Retire), Some(Job::Attach(7))));
        assert_eq!((jobs.next(), jobs.next()), (Some(Job::Warm), None));
    }

    /// Giving a move up must not leave a context to be made for it, nor keep
    /// the old one of the swap before.
    #[test]
    fn a_standby_given_up_takes_its_jobs_with_it() {
        let mut jobs = Jobs::new();
        for job in [Job::Attach(7), Job::Retire, Job::Warm] {
            jobs.add(job);
        }
        jobs.standby_gone();
        assert_eq!((jobs.next(), jobs.next()), (Some(Job::Retire), None));
        jobs.add(Job::Retire);
        jobs.clear();
        assert!(jobs.is_empty());
    }
}
