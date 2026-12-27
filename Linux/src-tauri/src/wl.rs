//! Hand-written FFI over libwayland-client: the handful of requests the video
//! subsurface needs. No `wayland-client` crate and no generated code —
//! WAYLAND-SUBSURFACE-PLAN.md §4 Phase 0 weighed the crate against ~150
//! lines of FFI over a foreign display, and the spike settled on the FFI.
//!
//! Same discipline as `gl.rs`: `libwayland-client.so.0` is opened at runtime
//! and every entry point resolved by hand, so a build needs neither headers
//! nor the `.so` symlink, and a machine without the library (an X11 session
//! on a box without Wayland at all) gets `available() == false` rather than
//! a load failure.
//!
//! # Queues and threads
//!
//! Everything created here lives on its own `wl_event_queue`, so GDK's main
//! loop never dispatches events for objects it did not create and the video
//! thread never dispatches GDK's (plan §3, "Event queue"). Requests may be
//! issued from any thread — libwayland serialises marshalling on the
//! display's lock — so the GTK thread positions the subsurface while the
//! video thread commits frames to it. The one rule, enforced by the API
//! shape rather than by comment: surface *state* (scale, opaque region,
//! crop) is set from the thread that commits, because it is applied by that
//! thread's next commit and must match the buffer it carries.
//!
//! The `wl_*_interface` descriptors come from libwayland-client itself;
//! `wp_viewporter` and `wp_presentation` are not in the core library, so
//! their interfaces are spelled out here exactly as wayland-scanner would
//! emit them.
#![allow(non_camel_case_types, dead_code)]

use std::ffi::{c_char, c_int, c_void, CStr};
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

#[repr(C)]
pub struct wl_proxy {
    _private: [u8; 0],
}
#[repr(C)]
pub struct wl_display {
    _private: [u8; 0],
}
#[repr(C)]
pub struct wl_event_queue {
    _private: [u8; 0],
}

#[repr(C)]
pub struct wl_message {
    pub name: *const c_char,
    pub signature: *const c_char,
    pub types: *const *const wl_interface,
}

#[repr(C)]
pub struct wl_interface {
    pub name: *const c_char,
    pub version: c_int,
    pub method_count: c_int,
    pub methods: *const wl_message,
    pub event_count: c_int,
    pub events: *const wl_message,
}

// Immutable protocol descriptors; the raw pointers in them point at other
// immutable statics.
unsafe impl Sync for wl_message {}
unsafe impl Sync for wl_interface {}

const WL_MARSHAL_FLAG_DESTROY: u32 = 1;

// Request opcodes, from wayland-client-protocol.h and viewporter.xml.
const WL_DISPLAY_GET_REGISTRY: u32 = 1;
const WL_REGISTRY_BIND: u32 = 0;
const WL_COMPOSITOR_CREATE_SURFACE: u32 = 0;
const WL_COMPOSITOR_CREATE_REGION: u32 = 1;
const WL_SURFACE_DESTROY: u32 = 0;
const WL_SURFACE_ATTACH: u32 = 1;
const WL_SURFACE_FRAME: u32 = 3;
const WL_SURFACE_SET_OPAQUE_REGION: u32 = 4;
const WL_SURFACE_SET_INPUT_REGION: u32 = 5;
const WL_SURFACE_COMMIT: u32 = 6;
const WL_SURFACE_SET_BUFFER_SCALE: u32 = 8;
const WL_REGION_DESTROY: u32 = 0;
const WL_REGION_ADD: u32 = 1;
const WL_REGION_SUBTRACT: u32 = 2;
const WL_SUBCOMPOSITOR_GET_SUBSURFACE: u32 = 1;
const WL_SUBSURFACE_DESTROY: u32 = 0;
const WL_SUBSURFACE_SET_POSITION: u32 = 1;
const WL_SUBSURFACE_PLACE_ABOVE: u32 = 2;
const WL_SUBSURFACE_SET_SYNC: u32 = 4;
const WL_SUBSURFACE_SET_DESYNC: u32 = 5;
const WP_VIEWPORTER_GET_VIEWPORT: u32 = 1;
const WP_VIEWPORT_DESTROY: u32 = 0;
const WP_VIEWPORT_SET_SOURCE: u32 = 1;
const WP_VIEWPORT_SET_DESTINATION: u32 = 2;
const WP_PRESENTATION_FEEDBACK: u32 = 1;

// ------------------------------------------------------------------- loader

static LIB: OnceLock<Option<libloading::Library>> = OnceLock::new();

fn lib() -> Option<&'static libloading::Library> {
    LIB.get_or_init(|| unsafe {
        match libloading::Library::new("libwayland-client.so.0") {
            Ok(l) => Some(l),
            Err(e) => {
                eprintln!("aquarium: libwayland-client.so.0 not loadable: {e}");
                None
            }
        }
    })
    .as_ref()
}

/// The address dlsym returned for `name`: the entry point of a function, or
/// the storage of a data symbol such as `wl_surface_interface`.
fn sym(name: &str) -> *mut c_void {
    let Some(lib) = lib() else {
        return ptr::null_mut();
    };
    let n = format!("{name}\0");
    unsafe {
        match lib.get::<*mut c_void>(n.as_bytes()) {
            // Two `into_raw`s: `Symbol` → the OS symbol → the raw address.
            // Dereferencing the `Symbol` instead would *read* a pointer out
            // of the function's first bytes.
            Ok(s) => s.into_raw().into_raw(),
            Err(_) => ptr::null_mut(),
        }
    }
}

type MarshalFlags = unsafe extern "C" fn(
    *mut wl_proxy,
    u32,
    *const wl_interface,
    u32,
    u32,
    ...
) -> *mut wl_proxy;

pub struct Api {
    marshal_flags: MarshalFlags,
    create_wrapper: unsafe extern "C" fn(*mut c_void) -> *mut c_void,
    wrapper_destroy: unsafe extern "C" fn(*mut c_void),
    set_queue: unsafe extern "C" fn(*mut wl_proxy, *mut wl_event_queue),
    get_version: unsafe extern "C" fn(*mut wl_proxy) -> u32,
    get_id: unsafe extern "C" fn(*mut wl_proxy) -> u32,
    add_listener: unsafe extern "C" fn(*mut wl_proxy, *const c_void, *mut c_void) -> c_int,
    proxy_destroy: unsafe extern "C" fn(*mut wl_proxy),
    create_queue: unsafe extern "C" fn(*mut wl_display) -> *mut wl_event_queue,
    queue_destroy: unsafe extern "C" fn(*mut wl_event_queue),
    roundtrip_queue: unsafe extern "C" fn(*mut wl_display, *mut wl_event_queue) -> c_int,
    dispatch_queue_pending: unsafe extern "C" fn(*mut wl_display, *mut wl_event_queue) -> c_int,
    flush: unsafe extern "C" fn(*mut wl_display) -> c_int,
    registry_iface: *const wl_interface,
    compositor_iface: *const wl_interface,
    subcompositor_iface: *const wl_interface,
    surface_iface: *const wl_interface,
    subsurface_iface: *const wl_interface,
    region_iface: *const wl_interface,
    callback_iface: *const wl_interface,
}

// Function pointers and pointers to immutable library data.
unsafe impl Sync for Api {}
unsafe impl Send for Api {}

static API: OnceLock<Option<Api>> = OnceLock::new();

/// `None` if the library or any symbol is missing — the caller falls back
/// to the GLArea path rather than dereferencing null.
pub fn api() -> Option<&'static Api> {
    macro_rules! load {
        ($name:literal as $t:ty) => {{
            let p = sym($name);
            if p.is_null() {
                eprintln!(concat!("aquarium: libwayland-client symbol missing: ", $name));
                return None;
            }
            unsafe { std::mem::transmute::<*mut c_void, $t>(p) }
        }};
    }
    API.get_or_init(|| {
        Some(Api {
            marshal_flags: load!("wl_proxy_marshal_flags" as MarshalFlags),
            create_wrapper: load!("wl_proxy_create_wrapper" as unsafe extern "C" fn(*mut c_void) -> *mut c_void),
            wrapper_destroy: load!("wl_proxy_wrapper_destroy" as unsafe extern "C" fn(*mut c_void)),
            set_queue: load!("wl_proxy_set_queue" as unsafe extern "C" fn(*mut wl_proxy, *mut wl_event_queue)),
            get_version: load!("wl_proxy_get_version" as unsafe extern "C" fn(*mut wl_proxy) -> u32),
            get_id: load!("wl_proxy_get_id" as unsafe extern "C" fn(*mut wl_proxy) -> u32),
            add_listener: load!("wl_proxy_add_listener" as unsafe extern "C" fn(*mut wl_proxy, *const c_void, *mut c_void) -> c_int),
            proxy_destroy: load!("wl_proxy_destroy" as unsafe extern "C" fn(*mut wl_proxy)),
            create_queue: load!("wl_display_create_queue" as unsafe extern "C" fn(*mut wl_display) -> *mut wl_event_queue),
            queue_destroy: load!("wl_event_queue_destroy" as unsafe extern "C" fn(*mut wl_event_queue)),
            roundtrip_queue: load!("wl_display_roundtrip_queue" as unsafe extern "C" fn(*mut wl_display, *mut wl_event_queue) -> c_int),
            dispatch_queue_pending: load!("wl_display_dispatch_queue_pending" as unsafe extern "C" fn(*mut wl_display, *mut wl_event_queue) -> c_int),
            flush: load!("wl_display_flush" as unsafe extern "C" fn(*mut wl_display) -> c_int),
            registry_iface: load!("wl_registry_interface" as *const wl_interface),
            compositor_iface: load!("wl_compositor_interface" as *const wl_interface),
            subcompositor_iface: load!("wl_subcompositor_interface" as *const wl_interface),
            surface_iface: load!("wl_surface_interface" as *const wl_interface),
            subsurface_iface: load!("wl_subsurface_interface" as *const wl_interface),
            region_iface: load!("wl_region_interface" as *const wl_interface),
            callback_iface: load!("wl_callback_interface" as *const wl_interface),
        })
    })
    .as_ref()
}

/// True once libwayland-client loaded and every entry point resolved.
pub fn available() -> bool {
    api().is_some()
}

// ------------------------------------------------------------ wp_viewporter
//
// Only the request side matters: neither interface has events, and libwayland
// consults `types` on the sending side only for the `n` (new_id) argument.

macro_rules! cstr {
    ($s:literal) => {
        concat!($s, "\0").as_ptr() as *const c_char
    };
}

struct Types<const N: usize>([*const wl_interface; N]);
unsafe impl<const N: usize> Sync for Types<N> {}

static NULL_TYPES: Types<4> = Types([ptr::null(); 4]);
static GET_VIEWPORT_TYPES: Types<2> = Types([
    &WP_VIEWPORT_INTERFACE as *const wl_interface,
    // The `o` argument's interface is only checked when demarshalling events,
    // which this interface has none of.
    ptr::null(),
]);

static WP_VIEWPORTER_METHODS: [wl_message; 2] = [
    wl_message {
        name: cstr!("destroy"),
        signature: cstr!(""),
        types: NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("get_viewport"),
        signature: cstr!("no"),
        types: GET_VIEWPORT_TYPES.0.as_ptr(),
    },
];

static WP_VIEWPORTER_INTERFACE: wl_interface = wl_interface {
    name: cstr!("wp_viewporter"),
    version: 1,
    method_count: 2,
    methods: WP_VIEWPORTER_METHODS.as_ptr(),
    event_count: 0,
    events: ptr::null(),
};

static WP_VIEWPORT_METHODS: [wl_message; 3] = [
    wl_message {
        name: cstr!("destroy"),
        signature: cstr!(""),
        types: NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("set_source"),
        signature: cstr!("ffff"),
        types: NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("set_destination"),
        signature: cstr!("ii"),
        types: NULL_TYPES.0.as_ptr(),
    },
];

static WP_VIEWPORT_INTERFACE: wl_interface = wl_interface {
    name: cstr!("wp_viewport"),
    version: 1,
    method_count: 3,
    methods: WP_VIEWPORT_METHODS.as_ptr(),
    event_count: 0,
    events: ptr::null(),
};

// ---------------------------------------------------------- wp_presentation
//
// Debug instrumentation only (AQUARIUM_SURFACE_TEST): whether the compositor
// put our buffers on a display plane as they are (`ZERO_COPY`) or composited
// them. Event-side `o` arguments may leave their interface null: libwayland
// only compares it when it's set.

static FEEDBACK_TYPES: Types<2> = Types([ptr::null(), &WP_PRESENTATION_FEEDBACK_INTERFACE as *const wl_interface]);

static WP_PRESENTATION_METHODS: [wl_message; 2] = [
    wl_message {
        name: cstr!("destroy"),
        signature: cstr!(""),
        types: NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("feedback"),
        signature: cstr!("on"),
        types: FEEDBACK_TYPES.0.as_ptr(),
    },
];

static WP_PRESENTATION_EVENTS: [wl_message; 1] = [wl_message {
    name: cstr!("clock_id"),
    signature: cstr!("u"),
    types: NULL_TYPES.0.as_ptr(),
}];

static WP_PRESENTATION_INTERFACE: wl_interface = wl_interface {
    name: cstr!("wp_presentation"),
    version: 1,
    method_count: 2,
    methods: WP_PRESENTATION_METHODS.as_ptr(),
    event_count: 1,
    events: WP_PRESENTATION_EVENTS.as_ptr(),
};

static SEVEN_NULL_TYPES: Types<7> = Types([ptr::null(); 7]);

static WP_PRESENTATION_FEEDBACK_EVENTS: [wl_message; 3] = [
    wl_message {
        name: cstr!("sync_output"),
        signature: cstr!("o"),
        types: NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("presented"),
        signature: cstr!("uuuuuuu"),
        types: SEVEN_NULL_TYPES.0.as_ptr(),
    },
    wl_message {
        name: cstr!("discarded"),
        signature: cstr!(""),
        types: NULL_TYPES.0.as_ptr(),
    },
];

static WP_PRESENTATION_FEEDBACK_INTERFACE: wl_interface = wl_interface {
    name: cstr!("wp_presentation_feedback"),
    version: 1,
    method_count: 0,
    methods: ptr::null(),
    event_count: 3,
    events: WP_PRESENTATION_FEEDBACK_EVENTS.as_ptr(),
};

const PRESENTATION_KIND_ZERO_COPY: u32 = 0x8;

static PRESENTED: AtomicU64 = AtomicU64::new(0);
static PRESENTED_ZERO_COPY: AtomicU64 = AtomicU64::new(0);
static DISCARDED: AtomicU64 = AtomicU64::new(0);

/// Frames the compositor reported presented, how many of those went to the
/// screen zero-copy (scanned out straight from our buffer), and how many it
/// discarded unseen — since the process started.
pub fn presentation_stats() -> (u64, u64, u64) {
    (
        PRESENTED.load(Ordering::Relaxed),
        PRESENTED_ZERO_COPY.load(Ordering::Relaxed),
        DISCARDED.load(Ordering::Relaxed),
    )
}

#[repr(C)]
struct FeedbackListener {
    sync_output: unsafe extern "C" fn(*mut c_void, *mut wl_proxy, *mut wl_proxy),
    presented: unsafe extern "C" fn(*mut c_void, *mut wl_proxy, u32, u32, u32, u32, u32, u32, u32),
    discarded: unsafe extern "C" fn(*mut c_void, *mut wl_proxy),
}

unsafe extern "C" fn on_sync_output(_: *mut c_void, _: *mut wl_proxy, _: *mut wl_proxy) {}

#[allow(clippy::too_many_arguments)]
unsafe extern "C" fn on_presented(
    _data: *mut c_void,
    fb: *mut wl_proxy,
    _sec_hi: u32,
    _sec_lo: u32,
    _nsec: u32,
    _refresh: u32,
    _seq_hi: u32,
    _seq_lo: u32,
    flags: u32,
) {
    PRESENTED.fetch_add(1, Ordering::Relaxed);
    if flags & PRESENTATION_KIND_ZERO_COPY != 0 {
        PRESENTED_ZERO_COPY.fetch_add(1, Ordering::Relaxed);
    }
    if let Some(api) = api() {
        unsafe { (api.proxy_destroy)(fb) };
    }
}

unsafe extern "C" fn on_discarded(_data: *mut c_void, fb: *mut wl_proxy) {
    DISCARDED.fetch_add(1, Ordering::Relaxed);
    if let Some(api) = api() {
        unsafe { (api.proxy_destroy)(fb) };
    }
}

static FEEDBACK_LISTENER: FeedbackListener = FeedbackListener {
    sync_output: on_sync_output,
    presented: on_presented,
    discarded: on_discarded,
};

// --------------------------------------------------------------- frame clock

/// Whether the compositor is still showing the video surface, judged by
/// `wl_surface.frame`: a compositor answers the callback once it has drawn a
/// frame with the surface on screen, and holds it for as long as the surface
/// can't be seen — minimised, on another workspace, behind the lock screen.
///
/// At most one callback is outstanding, and a new one is asked for at most
/// every [`REQUEST_EVERY`]: every answer wakes the GTK thread to read the
/// socket, and a few a second say all there is to say. The video thread reads
/// [`FrameClock::overdue`] and [`FrameClock::pending`] around each frame; see
/// `video_thread::State::draw` for what it does with them.
pub struct FrameClock {
    pending: AtomicBool,
    /// Which request is outstanding. An answer to an older one — abandoned by
    /// [`FrameClock::abandon`] and then answered late — changes nothing.
    generation: AtomicU64,
    requested_at: Mutex<Instant>,
}

/// How long an unanswered frame callback means "not on screen" rather than
/// "compositor busy". gnome-shell 50 has been seen stalling ~100 ms; nothing
/// visible has been seen waiting this long.
const OVERDUE_AFTER: Duration = Duration::from_millis(500);

/// The most often a new callback is requested.
const REQUEST_EVERY: Duration = Duration::from_millis(250);

impl FrameClock {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            pending: AtomicBool::new(false),
            generation: AtomicU64::new(0),
            requested_at: Mutex::new(Instant::now() - REQUEST_EVERY),
        })
    }

    /// A callback is outstanding.
    pub fn pending(&self) -> bool {
        self.pending.load(Ordering::Acquire)
    }

    /// The compositor has sat on the outstanding callback long enough that
    /// the surface can't be on screen.
    pub fn overdue(&self) -> bool {
        self.pending() && self.requested_at.lock().unwrap().elapsed() > OVERDUE_AFTER
    }

    /// Stop waiting on the outstanding callback, so the next commit asks
    /// afresh. For a compositor that has dropped an answer rather than
    /// holding it: a picture that stays frozen because a callback was lost
    /// is far worse than the occasional frame drawn for nobody.
    pub fn abandon(&self) {
        self.generation.fetch_add(1, Ordering::AcqRel);
        self.pending.store(false, Ordering::Release);
    }
}

#[repr(C)]
struct CallbackListener {
    done: unsafe extern "C" fn(*mut c_void, *mut wl_proxy, u32),
}

/// What travels with a request as its listener's `data`.
struct CallbackTicket {
    clock: Arc<FrameClock>,
    generation: u64,
}

unsafe extern "C" fn on_frame_done(data: *mut c_void, callback: *mut wl_proxy, _time: u32) {
    // Balances the `into_raw` in `request_frame`. A callback that never fires
    // (its surface destroyed first, or a compositor that drops it) leaks one
    // ticket, which is the price of never freeing one that might yet be
    // answered.
    let ticket = unsafe { Box::from_raw(data as *mut CallbackTicket) };
    if ticket.clock.generation.load(Ordering::Acquire) == ticket.generation {
        ticket.clock.pending.store(false, Ordering::Release);
    }
    if let Some(api) = api() {
        unsafe { (api.proxy_destroy)(callback) };
    }
}

static CALLBACK_LISTENER: CallbackListener = CallbackListener { done: on_frame_done };

/// `wl_fixed_t`: 24.8 fixed point.
fn fixed(v: i32) -> i32 {
    v << 8
}

// ------------------------------------------------------------------ registry

#[derive(Default, Debug)]
struct Found {
    compositor: Option<(u32, u32)>,
    subcompositor: Option<(u32, u32)>,
    viewporter: Option<(u32, u32)>,
    presentation: Option<(u32, u32)>,
}

#[repr(C)]
struct RegistryListener {
    global: unsafe extern "C" fn(*mut c_void, *mut wl_proxy, u32, *const c_char, u32),
    global_remove: unsafe extern "C" fn(*mut c_void, *mut wl_proxy, u32),
}

unsafe extern "C" fn on_global(
    data: *mut c_void,
    _registry: *mut wl_proxy,
    name: u32,
    interface: *const c_char,
    version: u32,
) {
    let found = unsafe { &mut *(data as *mut Found) };
    let iface = unsafe { CStr::from_ptr(interface) }.to_bytes();
    match iface {
        b"wl_compositor" => found.compositor = Some((name, version)),
        b"wl_subcompositor" => found.subcompositor = Some((name, version)),
        b"wp_viewporter" => found.viewporter = Some((name, version)),
        b"wp_presentation" => found.presentation = Some((name, version)),
        _ => {}
    }
}

unsafe extern "C" fn on_global_remove(_data: *mut c_void, _registry: *mut wl_proxy, _name: u32) {}

static REGISTRY_LISTENER: RegistryListener = RegistryListener {
    global: on_global,
    global_remove: on_global_remove,
};

/// The globals the video surface needs, bound from a registry of our own on
/// GDK's display, all on our own event queue. One per process, for the life
/// of the process.
pub struct Globals {
    api: &'static Api,
    pub display: *mut wl_display,
    pub queue: *mut wl_event_queue,
    display_wrapper: *mut wl_proxy,
    registry: *mut wl_proxy,
    /// The registry listener writes here; boxed so the address outlives the
    /// constructor (hotplugged globals keep arriving for as long as the
    /// registry proxy exists, and are dispatched by `dispatch()`).
    _found: Box<Found>,
    compositor: *mut wl_proxy,
    subcompositor: *mut wl_proxy,
    /// Null if the compositor does not offer `wp_viewporter`.
    viewporter: *mut wl_proxy,
    /// Null if the compositor does not offer `wp_presentation`.
    presentation: *mut wl_proxy,
}

unsafe impl Send for Globals {}
unsafe impl Sync for Globals {}

impl Globals {
    /// `display` is GDK's `wl_display` (`gdk_wayland_display_get_wl_display`).
    /// Does one round trip on the private queue; safe from any thread. (From
    /// the GTK thread the round trip reads the socket itself; from another
    /// it waits for GDK's poll loop to do the read — either way it returns.)
    pub fn new(display: *mut c_void) -> Result<Self, String> {
        let api = api().ok_or("libwayland-client is not available")?;
        let display = display as *mut wl_display;
        if display.is_null() {
            return Err("no wl_display".into());
        }
        unsafe {
            let queue = (api.create_queue)(display);
            if queue.is_null() {
                return Err("wl_display_create_queue failed".into());
            }
            // A wrapper is how a request on the display object itself is made
            // to create its new object on a chosen queue.
            let display_wrapper = (api.create_wrapper)(display as *mut c_void) as *mut wl_proxy;
            if display_wrapper.is_null() {
                (api.queue_destroy)(queue);
                return Err("wl_proxy_create_wrapper failed".into());
            }
            (api.set_queue)(display_wrapper, queue);
            let registry = (api.marshal_flags)(
                display_wrapper,
                WL_DISPLAY_GET_REGISTRY,
                api.registry_iface,
                (api.get_version)(display_wrapper),
                0,
                ptr::null_mut::<c_void>(),
            );
            if registry.is_null() {
                (api.wrapper_destroy)(display_wrapper as *mut c_void);
                (api.queue_destroy)(queue);
                return Err("wl_display.get_registry failed".into());
            }
            let mut found = Box::new(Found::default());
            (api.add_listener)(
                registry,
                &REGISTRY_LISTENER as *const RegistryListener as *const c_void,
                &mut *found as *mut Found as *mut c_void,
            );
            if (api.roundtrip_queue)(display, queue) < 0 {
                return Err("wl_display_roundtrip_queue failed".into());
            }

            let bind = |name: u32, iface: *const wl_interface, version: u32| -> *mut wl_proxy {
                (api.marshal_flags)(
                    registry,
                    WL_REGISTRY_BIND,
                    iface,
                    version,
                    0,
                    name,
                    (*iface).name,
                    version,
                    ptr::null_mut::<c_void>(),
                )
            };
            let Some((name, v)) = found.compositor else {
                return Err("compositor offers no wl_compositor".into());
            };
            // v3 for set_buffer_scale; ask for no more than is used.
            let compositor = bind(name, api.compositor_iface, v.min(4));
            let Some((name, v)) = found.subcompositor else {
                return Err("compositor offers no wl_subcompositor".into());
            };
            let subcompositor = bind(name, api.subcompositor_iface, v.min(1));
            let viewporter = match found.viewporter {
                Some((name, v)) => bind(name, &WP_VIEWPORTER_INTERFACE, v.min(1)),
                None => ptr::null_mut(),
            };
            let presentation = match found.presentation {
                Some((name, _)) => bind(name, &WP_PRESENTATION_INTERFACE, 1),
                None => ptr::null_mut(),
            };
            if compositor.is_null() || subcompositor.is_null() {
                return Err("wl_registry.bind failed".into());
            }
            Ok(Self {
                api,
                display,
                queue,
                display_wrapper,
                registry,
                _found: found,
                compositor,
                subcompositor,
                viewporter,
                presentation,
            })
        }
    }

    pub fn has_viewporter(&self) -> bool {
        !self.viewporter.is_null()
    }

    /// Dispatch whatever has already been read for our queue. Never blocks,
    /// never reads the socket. The video thread calls this after each swap;
    /// events for our objects (surface enter/leave, preferred scale) are
    /// otherwise left to pile up.
    pub fn dispatch(&self) -> c_int {
        unsafe { (self.api.dispatch_queue_pending)(self.display, self.queue) }
    }

    /// Push queued requests to the compositor now rather than at the next
    /// commit. Needed after an `unmap` or `destroy`, which nothing else
    /// follows.
    pub fn flush(&self) {
        unsafe {
            (self.api.flush)(self.display);
        }
    }
}

// ---------------------------------------------------------------- subsurface

/// The video `wl_surface`, attached as a subsurface of a parent we do not own
/// (GDK's toplevel surface).
///
/// Created with an empty input region (the pointer falls through to the GTK
/// surface underneath, where the placeholder widget receives it), desync (our
/// commits present without waiting for GTK's), placed above the parent, and
/// unmapped until the first buffer is committed to it. Shared between the
/// GTK thread, which positions it, and the video thread, which sizes it and
/// commits to it through EGL.
pub struct Subsurface {
    api: &'static Api,
    pub surface: *mut wl_proxy,
    pub subsurface: *mut wl_proxy,
    /// The toplevel `wl_surface` this hangs off. Geometry is only meaningful
    /// against it: a `Resize` measured in another toplevel is not ours.
    pub parent: *mut wl_proxy,
    /// Null without `wp_viewporter`.
    viewport: *mut wl_proxy,
    compositor: *mut wl_proxy,
    /// Null without `wp_presentation`.
    presentation: *mut wl_proxy,
    /// Whether this surface is on screen; see [`FrameClock`].
    pub frames: Arc<FrameClock>,
    destroyed: AtomicBool,
}

unsafe impl Send for Subsurface {}
unsafe impl Sync for Subsurface {}

impl Subsurface {
    /// `parent` is the toplevel's `wl_surface` from
    /// `gdk_wayland_window_get_wl_surface` — the *toplevel's*: on a child
    /// `GdkWindow` that call returns the same surface, and positions are in
    /// its coordinates either way.
    pub fn new(g: &Globals, parent: *mut c_void) -> Result<Self, String> {
        let api = g.api;
        let parent = parent as *mut wl_proxy;
        if parent.is_null() {
            return Err("parent wl_surface is null".into());
        }
        unsafe {
            let surface = (api.marshal_flags)(
                g.compositor,
                WL_COMPOSITOR_CREATE_SURFACE,
                api.surface_iface,
                (api.get_version)(g.compositor),
                0,
                ptr::null_mut::<c_void>(),
            );
            if surface.is_null() {
                return Err("wl_compositor.create_surface failed".into());
            }
            let subsurface = (api.marshal_flags)(
                g.subcompositor,
                WL_SUBCOMPOSITOR_GET_SUBSURFACE,
                api.subsurface_iface,
                (api.get_version)(g.subcompositor),
                0,
                ptr::null_mut::<c_void>(),
                surface,
                parent,
            );
            if subsurface.is_null() {
                (api.marshal_flags)(surface, WL_SURFACE_DESTROY, ptr::null(), 1, WL_MARSHAL_FLAG_DESTROY);
                return Err("wl_subcompositor.get_subsurface failed".into());
            }
            let viewport = if g.viewporter.is_null() {
                ptr::null_mut()
            } else {
                (api.marshal_flags)(
                    g.viewporter,
                    WP_VIEWPORTER_GET_VIEWPORT,
                    &WP_VIEWPORT_INTERFACE,
                    (api.get_version)(g.viewporter),
                    0,
                    ptr::null_mut::<c_void>(),
                    surface,
                )
            };
            let me = Self {
                api,
                surface,
                subsurface,
                parent,
                viewport,
                compositor: g.compositor,
                presentation: g.presentation,
                frames: FrameClock::new(),
                destroyed: AtomicBool::new(false),
            };
            me.set_input_region_empty();
            (api.marshal_flags)(
                subsurface,
                WL_SUBSURFACE_PLACE_ABOVE,
                ptr::null(),
                (api.get_version)(subsurface),
                0,
                parent,
            );
            me.set_desync();
            Ok(me)
        }
    }

    /// Protocol ids, for matching against `WAYLAND_DEBUG=1` output
    /// (`wl_surface#N`).
    pub fn ids(&self) -> (u32, u32) {
        unsafe { ((self.api.get_id)(self.surface), (self.api.get_id)(self.subsurface)) }
    }

    fn region(&self, rect: Option<(i32, i32, i32, i32)>) -> *mut wl_proxy {
        unsafe {
            let r = (self.api.marshal_flags)(
                self.compositor,
                WL_COMPOSITOR_CREATE_REGION,
                self.api.region_iface,
                (self.api.get_version)(self.compositor),
                0,
                ptr::null_mut::<c_void>(),
            );
            if let (false, Some((x, y, w, h))) = (r.is_null(), rect) {
                (self.api.marshal_flags)(r, WL_REGION_ADD, ptr::null(), 1, 0, x, y, w, h);
            }
            r
        }
    }

    fn destroy_region(&self, r: *mut wl_proxy) {
        if r.is_null() {
            return;
        }
        unsafe {
            (self.api.marshal_flags)(r, WL_REGION_DESTROY, ptr::null(), 1, WL_MARSHAL_FLAG_DESTROY);
        }
    }

    fn surface_request(&self, opcode: u32, region: *mut wl_proxy) {
        unsafe {
            (self.api.marshal_flags)(
                self.surface,
                opcode,
                ptr::null(),
                (self.api.get_version)(self.surface),
                0,
                region,
            );
        }
    }

    /// No pointer or keyboard focus ever: the one guarantee that keeps GDK
    /// from seeing events for a surface it did not create (plan §6). Set at
    /// construction; public so a caller can re-assert it.
    pub fn set_input_region_empty(&self) {
        let r = self.region(None);
        if r.is_null() {
            return;
        }
        self.surface_request(WL_SURFACE_SET_INPUT_REGION, r);
        self.destroy_region(r);
    }

    /// Everything a resize changes on the surface, in one place so it is
    /// applied by one commit: buffer scale, opaque region, and the
    /// `wp_viewport` crop that hides the bottom `full_h - vis_h` logical
    /// pixels (the fullscreen control strip) without mpv re-fitting.
    ///
    /// **Video-thread only**, immediately after resizing the EGL window and
    /// before the swap that carries the first buffer at the new size: these
    /// are double-buffered surface state applied by that commit, and a
    /// committed buffer whose size is not a multiple of `scale` is a protocol
    /// error, which the compositor answers by disconnecting the client.
    ///
    /// `hole` is the rectangle a player card shows through, left out of the
    /// opaque region so the compositor blends there.
    pub fn set_size(
        &self,
        w_css: i32,
        full_h_css: i32,
        vis_h_css: i32,
        scale: i32,
        hole: Option<(i32, i32, i32, i32)>,
    ) {
        unsafe {
            (self.api.marshal_flags)(
                self.surface,
                WL_SURFACE_SET_BUFFER_SCALE,
                ptr::null(),
                (self.api.get_version)(self.surface),
                0,
                scale.max(1),
            );
        }
        let r = self.region(Some((0, 0, w_css, full_h_css)));
        if !r.is_null() {
            if let Some((x, y, w, h)) = hole {
                unsafe {
                    (self.api.marshal_flags)(r, WL_REGION_SUBTRACT, ptr::null(), 1, 0, x, y, w, h);
                }
            }
            self.surface_request(WL_SURFACE_SET_OPAQUE_REGION, r);
            self.destroy_region(r);
        }
        if vis_h_css < full_h_css {
            self.set_crop(w_css, vis_h_css);
        } else {
            self.clear_crop();
        }
    }

    /// Parent-surface coordinates (logical). Takes effect at the *parent's*
    /// next commit, i.e. when GTK next paints its toplevel — the caller
    /// queues a redraw of the placeholder widget to make that happen.
    /// GTK-thread use is fine (and expected).
    pub fn set_position(&self, x: i32, y: i32) {
        unsafe {
            (self.api.marshal_flags)(
                self.subsurface,
                WL_SUBSURFACE_SET_POSITION,
                ptr::null(),
                (self.api.get_version)(self.subsurface),
                0,
                x,
                y,
            );
        }
    }

    fn subsurface_request(&self, opcode: u32) {
        unsafe {
            (self.api.marshal_flags)(
                self.subsurface,
                opcode,
                ptr::null(),
                (self.api.get_version)(self.subsurface),
                0,
            );
        }
    }

    /// Our commits are held until the parent commits. The switch to flip if a
    /// resize ever shows a frame of disagreement with GTK's surface.
    pub fn set_sync(&self) {
        self.subsurface_request(WL_SUBSURFACE_SET_SYNC);
    }

    /// Our commits present on their own (the default here).
    pub fn set_desync(&self) {
        self.subsurface_request(WL_SUBSURFACE_SET_DESYNC);
    }

    /// Crop to the top `w`×`h` logical pixels of the buffer. No-op without
    /// `wp_viewporter`.
    fn set_crop(&self, w: i32, h: i32) {
        if self.viewport.is_null() {
            return;
        }
        unsafe {
            (self.api.marshal_flags)(
                self.viewport,
                WP_VIEWPORT_SET_SOURCE,
                ptr::null(),
                1,
                0,
                fixed(0),
                fixed(0),
                fixed(w),
                fixed(h),
            );
            (self.api.marshal_flags)(
                self.viewport,
                WP_VIEWPORT_SET_DESTINATION,
                ptr::null(),
                1,
                0,
                w,
                h,
            );
        }
    }

    fn clear_crop(&self) {
        if self.viewport.is_null() {
            return;
        }
        unsafe {
            (self.api.marshal_flags)(
                self.viewport,
                WP_VIEWPORT_SET_SOURCE,
                ptr::null(),
                1,
                0,
                fixed(-1),
                fixed(-1),
                fixed(-1),
                fixed(-1),
            );
            (self.api.marshal_flags)(
                self.viewport,
                WP_VIEWPORT_SET_DESTINATION,
                ptr::null(),
                1,
                0,
                -1,
                -1,
            );
        }
    }

    /// Detach the buffer and commit, which unmaps the subsurface (the video
    /// disappears; the placeholder shows through). The next swap maps it
    /// again. Video-thread only, like every commit. Follow with
    /// `Globals::flush`.
    pub fn unmap(&self) {
        unsafe {
            (self.api.marshal_flags)(
                self.surface,
                WL_SURFACE_ATTACH,
                ptr::null(),
                (self.api.get_version)(self.surface),
                0,
                ptr::null_mut::<c_void>(),
                0i32,
                0i32,
            );
        }
        self.commit();
    }

    pub fn commit(&self) {
        self.surface_request_noarg(WL_SURFACE_COMMIT);
    }

    /// Ask for a `wl_surface.frame` callback with the next commit, unless one
    /// is already outstanding or the last was asked for under
    /// [`REQUEST_EVERY`] ago. Video-thread only, immediately before the swap
    /// that commits: the request is surface state applied by that commit.
    pub fn request_frame(&self) {
        let clock = &self.frames;
        if clock.pending() || clock.requested_at.lock().unwrap().elapsed() < REQUEST_EVERY {
            return;
        }
        let generation = clock.generation.load(Ordering::Acquire);
        unsafe {
            let cb = (self.api.marshal_flags)(
                self.surface,
                WL_SURFACE_FRAME,
                self.api.callback_iface,
                1,
                0,
                ptr::null_mut::<c_void>(),
            );
            if cb.is_null() {
                return;
            }
            *clock.requested_at.lock().unwrap() = Instant::now();
            clock.pending.store(true, Ordering::Release);
            let ticket = Box::new(CallbackTicket { clock: clock.clone(), generation });
            (self.api.add_listener)(
                cb,
                &CALLBACK_LISTENER as *const CallbackListener as *const c_void,
                Box::into_raw(ticket) as *mut c_void,
            );
        }
    }

    /// Ask the compositor how the next commit reaches the screen (see
    /// [`presentation_stats`]). Diagnostics only; same thread rule as
    /// [`Self::request_frame`]. No-op without `wp_presentation`.
    pub fn request_presentation_feedback(&self) {
        if self.presentation.is_null() {
            return;
        }
        unsafe {
            let fb = (self.api.marshal_flags)(
                self.presentation,
                WP_PRESENTATION_FEEDBACK,
                &WP_PRESENTATION_FEEDBACK_INTERFACE,
                1,
                0,
                self.surface,
                ptr::null_mut::<c_void>(),
            );
            if !fb.is_null() {
                (self.api.add_listener)(
                    fb,
                    &FEEDBACK_LISTENER as *const FeedbackListener as *const c_void,
                    ptr::null_mut(),
                );
            }
        }
    }

    fn surface_request_noarg(&self, opcode: u32) {
        unsafe {
            (self.api.marshal_flags)(
                self.surface,
                opcode,
                ptr::null(),
                (self.api.get_version)(self.surface),
                0,
            );
        }
    }

    /// Tear down the protocol objects. Idempotent. Must run after the EGL
    /// window on this surface is gone, from the thread that owned it.
    pub fn destroy(&self) {
        if self.destroyed.swap(true, Ordering::SeqCst) {
            return;
        }
        unsafe {
            if !self.viewport.is_null() {
                (self.api.marshal_flags)(
                    self.viewport,
                    WP_VIEWPORT_DESTROY,
                    ptr::null(),
                    1,
                    WL_MARSHAL_FLAG_DESTROY,
                );
            }
            (self.api.marshal_flags)(
                self.subsurface,
                WL_SUBSURFACE_DESTROY,
                ptr::null(),
                (self.api.get_version)(self.subsurface),
                WL_MARSHAL_FLAG_DESTROY,
            );
            (self.api.marshal_flags)(
                self.surface,
                WL_SURFACE_DESTROY,
                ptr::null(),
                (self.api.get_version)(self.surface),
                WL_MARSHAL_FLAG_DESTROY,
            );
        }
    }
}

impl Drop for Subsurface {
    fn drop(&mut self) {
        self.destroy();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Every entry point and interface descriptor resolves out of the
    /// installed libwayland-client. Needs no display.
    #[test]
    fn symbols_resolve() {
        let api = api().expect("libwayland-client loads");
        unsafe {
            let name = CStr::from_ptr((*api.surface_iface).name).to_str().unwrap();
            assert_eq!(name, "wl_surface");
            assert!((*api.surface_iface).version >= 3, "wl_surface v3 for set_buffer_scale");
            let name = CStr::from_ptr((*api.subsurface_iface).name).to_str().unwrap();
            assert_eq!(name, "wl_subsurface");
        }
    }

    #[test]
    fn viewporter_descriptors_are_well_formed() {
        unsafe {
            assert_eq!(CStr::from_ptr(WP_VIEWPORTER_INTERFACE.name).to_str().unwrap(), "wp_viewporter");
            let get_viewport = &*WP_VIEWPORTER_INTERFACE.methods.add(1);
            assert_eq!(CStr::from_ptr(get_viewport.signature).to_str().unwrap(), "no");
            assert_eq!(*get_viewport.types, &WP_VIEWPORT_INTERFACE as *const _);
            let set_source = &*WP_VIEWPORT_INTERFACE.methods.add(1);
            assert_eq!(CStr::from_ptr(set_source.signature).to_str().unwrap(), "ffff");
        }
        assert_eq!(fixed(1), 256);
        assert_eq!(fixed(-1), -256);
    }

    #[test]
    fn presentation_descriptors_are_well_formed() {
        unsafe {
            let feedback = &*WP_PRESENTATION_INTERFACE.methods.add(1);
            assert_eq!(CStr::from_ptr(feedback.name).to_str().unwrap(), "feedback");
            assert_eq!(CStr::from_ptr(feedback.signature).to_str().unwrap(), "on");
            assert_eq!(*feedback.types.add(1), &WP_PRESENTATION_FEEDBACK_INTERFACE as *const _);
            let presented = &*WP_PRESENTATION_FEEDBACK_INTERFACE.events.add(1);
            assert_eq!(CStr::from_ptr(presented.signature).to_str().unwrap(), "uuuuuuu");
        }
        let api = api().expect("libwayland-client loads");
        let name = unsafe { CStr::from_ptr((*api.callback_iface).name) }.to_str().unwrap();
        assert_eq!(name, "wl_callback");
    }

    #[test]
    fn frame_clock_reads_overdue_only_when_overdue() {
        let clock = FrameClock::new();
        assert!(!clock.overdue(), "nothing requested yet");
        clock.pending.store(true, Ordering::Release);
        *clock.requested_at.lock().unwrap() = Instant::now();
        assert!(!clock.overdue(), "just requested");
        *clock.requested_at.lock().unwrap() = Instant::now() - OVERDUE_AFTER - Duration::from_millis(1);
        assert!(clock.overdue(), "overdue");
        clock.abandon();
        assert!(!clock.overdue() && !clock.pending(), "abandoned");
    }

    /// A late answer to an abandoned request must not clear the flag for the
    /// request that replaced it.
    #[test]
    fn a_stale_answer_changes_nothing() {
        let clock = FrameClock::new();
        let stale = Box::into_raw(Box::new(CallbackTicket {
            clock: clock.clone(),
            generation: clock.generation.load(Ordering::Acquire),
        }));
        clock.abandon();
        clock.pending.store(true, Ordering::Release);
        // What `on_frame_done` does with the ticket, minus destroying a proxy.
        let ticket = unsafe { Box::from_raw(stale) };
        if ticket.clock.generation.load(Ordering::Acquire) == ticket.generation {
            ticket.clock.pending.store(false, Ordering::Release);
        }
        assert!(clock.pending(), "stale answer cleared the live request");
    }

    // ------------------------------------------------------------------
    // Added with the test suite.

    fn name(p: *const c_char) -> String {
        unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_string()
    }

    /// Every hand-written descriptor: the counts match the arrays, and each
    /// message's `types` has an entry for every argument in its signature,
    /// which libwayland indexes per argument.
    #[test]
    fn hand_written_interfaces_are_self_consistent() {
        let ifaces: [(&wl_interface, &[wl_message], &[wl_message]); 4] = [
            (&WP_VIEWPORTER_INTERFACE, &WP_VIEWPORTER_METHODS, &[]),
            (&WP_VIEWPORT_INTERFACE, &WP_VIEWPORT_METHODS, &[]),
            (&WP_PRESENTATION_INTERFACE, &WP_PRESENTATION_METHODS, &WP_PRESENTATION_EVENTS),
            (&WP_PRESENTATION_FEEDBACK_INTERFACE, &[], &WP_PRESENTATION_FEEDBACK_EVENTS),
        ];
        let type_slots = |m: &wl_message| -> usize {
            let t = m.types;
            [
                (NULL_TYPES.0.as_ptr(), 4),
                (SEVEN_NULL_TYPES.0.as_ptr(), 7),
                (GET_VIEWPORT_TYPES.0.as_ptr(), 2),
                (FEEDBACK_TYPES.0.as_ptr(), 2),
            ]
            .iter()
            .find(|(p, _)| *p == t)
            .map(|(_, n)| *n)
            .unwrap_or_else(|| panic!("{} uses an unknown types array", name(m.name)))
        };
        for (iface, methods, events) in ifaces {
            assert_eq!(iface.method_count as usize, methods.len(), "{}", name(iface.name));
            assert_eq!(iface.event_count as usize, events.len(), "{}", name(iface.name));
            if !methods.is_empty() {
                assert_eq!(iface.methods, methods.as_ptr());
            }
            if !events.is_empty() {
                assert_eq!(iface.events, events.as_ptr());
            }
            assert_eq!(iface.version, 1);
            for m in methods.iter().chain(events.iter()) {
                let args = name(m.signature).chars().filter(|c| c.is_ascii_alphabetic()).count();
                assert!(type_slots(m) >= args, "{}.{}", name(iface.name), name(m.name));
            }
        }
        assert_eq!(name(WP_VIEWPORT_METHODS[2].name), "set_destination");
        assert_eq!(name(WP_VIEWPORT_METHODS[2].signature), "ii");
        assert_eq!(name(WP_PRESENTATION_FEEDBACK_INTERFACE.name), "wp_presentation_feedback");
    }

    /// The listener structs are read by libwayland as arrays of function
    /// pointers, one per event, in protocol order.
    #[test]
    fn listeners_have_one_slot_per_event() {
        let fp = std::mem::size_of::<usize>();
        assert_eq!(std::mem::size_of::<FeedbackListener>(), 3 * fp);
        assert_eq!(std::mem::size_of::<CallbackListener>(), fp);
        assert_eq!(std::mem::size_of::<RegistryListener>(), 2 * fp);
    }

    /// The registry listener keeps the four globals the video surface needs
    /// and ignores the rest.
    #[test]
    fn the_registry_listener_records_what_it_needs() {
        let mut found = Found::default();
        let data = &mut found as *mut Found as *mut c_void;
        let announce = |iface: &str, n: u32, v: u32| {
            let c = std::ffi::CString::new(iface).unwrap();
            unsafe { on_global(data, ptr::null_mut(), n, c.as_ptr(), v) };
        };
        announce("wl_compositor", 1, 6);
        announce("wl_seat", 2, 9);
        announce("wl_subcompositor", 3, 1);
        announce("wp_viewporter", 4, 1);
        announce("wp_presentation", 5, 2);
        announce("wl_compositorX", 6, 1);
        unsafe { on_global_remove(data, ptr::null_mut(), 2) };
        assert_eq!(found.compositor, Some((1, 6)));
        assert_eq!(found.subcompositor, Some((3, 1)));
        assert_eq!(found.viewporter, Some((4, 1)));
        assert_eq!(found.presentation, Some((5, 2)));
    }

    #[test]
    fn a_null_display_is_refused() {
        let err = Globals::new(ptr::null_mut()).err().expect("no globals without a display");
        assert!(err == "no wl_display" || err == "libwayland-client is not available", "{err}");
    }

    #[test]
    fn a_fresh_clock_may_ask_at_once() {
        let clock = FrameClock::new();
        assert!(!clock.pending());
        assert!(clock.requested_at.lock().unwrap().elapsed() >= REQUEST_EVERY);
        assert!(OVERDUE_AFTER > REQUEST_EVERY);
    }

    #[test]
    fn presentation_counters_only_go_up() {
        let (a, b, c) = presentation_stats();
        let (a2, b2, c2) = presentation_stats();
        assert!(a2 >= a && b2 >= b && c2 >= c);
        assert!(b <= a, "zero-copy frames are a subset of presented ones");
        assert_eq!(PRESENTATION_KIND_ZERO_COPY, 0x8);
    }

    #[test]
    fn available_is_api_loaded() {
        assert_eq!(available(), api().is_some());
    }
}
