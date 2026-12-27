//! An owning wrapper around `mpv_render_context`, ported from the app's
//! `render.rs` with two additions for a render thread of our own:
//! `MPV_RENDER_PARAM_ADVANCED_CONTROL` and `report_swap`.
//!
//! Everything in here must be called on the thread that owns the GL context,
//! with that context current — except [`RenderCtx::set_update_callback`]'s
//! callback, which fires on mpv's own thread and must not touch GL or mpv.
use libmpv2::Mpv;
use std::ffi::{c_char, c_int, c_void};

unsafe extern "C" fn get_proc_address(_ctx: *mut c_void, name: *const c_char) -> *mut c_void {
    let Ok(name) = (unsafe { std::ffi::CStr::from_ptr(name) }).to_str() else {
        return std::ptr::null_mut();
    };
    crate::gl::proc_addr(name)
}

unsafe extern "C" fn update_thunk(ctx: *mut c_void) {
    if ctx.is_null() {
        return;
    }
    unsafe { (*(ctx as *mut Box<dyn Fn() + Send>))() };
}

pub enum NativeDisplay {
    Wayland(*mut c_void),
    X11(*mut c_void),
}

pub struct RenderCtx {
    ctx: *mut libmpv2_sys::mpv_render_context,
    update: Option<*mut Box<dyn Fn() + Send>>,
}

impl RenderCtx {
    pub const UPDATE_FRAME: u64 = 1 << 0;

    /// `advanced` sets `MPV_RENDER_PARAM_ADVANCED_CONTROL`: the caller
    /// promises to call [`RenderCtx::update`] on every update callback and
    /// [`RenderCtx::report_swap`] after every swap, and in return mpv does
    /// decoder texture uploads on this thread eagerly rather than inside
    /// `render`.
    pub fn new(mpv: &Mpv, native: NativeDisplay, advanced: bool) -> Result<Self, String> {
        let api = libmpv2_sys::MPV_RENDER_API_TYPE_OPENGL.as_ptr() as *mut c_void;
        let mut init = libmpv2_sys::mpv_opengl_init_params {
            get_proc_address: Some(get_proc_address),
            get_proc_address_ctx: std::ptr::null_mut(),
        };
        let (native_type, native_ptr) = match native {
            NativeDisplay::Wayland(p) => (
                libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_WL_DISPLAY,
                p,
            ),
            NativeDisplay::X11(p) => (
                libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_X11_DISPLAY,
                p,
            ),
        };
        let mut adv: c_int = if advanced { 1 } else { 0 };
        let mut params = [
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_API_TYPE,
                data: api,
            },
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_OPENGL_INIT_PARAMS,
                data: &mut init as *mut _ as *mut c_void,
            },
            libmpv2_sys::mpv_render_param {
                type_: native_type,
                data: native_ptr,
            },
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_ADVANCED_CONTROL,
                data: &mut adv as *mut _ as *mut c_void,
            },
            libmpv2_sys::mpv_render_param {
                type_: 0,
                data: std::ptr::null_mut(),
            },
        ];
        let mut ctx: *mut libmpv2_sys::mpv_render_context = std::ptr::null_mut();
        let err = unsafe {
            libmpv2_sys::mpv_render_context_create(&mut ctx, mpv.ctx.as_ptr(), params.as_mut_ptr())
        };
        if err < 0 || ctx.is_null() {
            return Err(format!("mpv_render_context_create failed: {err}"));
        }
        Ok(Self { ctx, update: None })
    }

    pub fn set_update_callback<F: Fn() + Send + 'static>(&mut self, f: F) {
        let boxed: *mut Box<dyn Fn() + Send> = Box::into_raw(Box::new(Box::new(f)));
        unsafe {
            libmpv2_sys::mpv_render_context_set_update_callback(
                self.ctx,
                Some(update_thunk),
                boxed as *mut c_void,
            );
        }
        if let Some(old) = self.update.replace(boxed) {
            drop(unsafe { Box::from_raw(old) });
        }
    }

    /// What the last update callback meant. Render-thread only.
    pub fn update(&self) -> u64 {
        unsafe { libmpv2_sys::mpv_render_context_update(self.ctx) }
    }

    pub fn render(&self, fbo: i32, w: i32, h: i32, flip: bool) -> Result<(), String> {
        let mut target = libmpv2_sys::mpv_opengl_fbo {
            fbo,
            w,
            h,
            internal_format: 0,
        };
        let mut flip_y: c_int = if flip { 1 } else { 0 };
        let mut params = [
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_OPENGL_FBO,
                data: &mut target as *mut _ as *mut c_void,
            },
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_FLIP_Y,
                data: &mut flip_y as *mut _ as *mut c_void,
            },
            libmpv2_sys::mpv_render_param {
                type_: 0,
                data: std::ptr::null_mut(),
            },
        ];
        let err = unsafe { libmpv2_sys::mpv_render_context_render(self.ctx, params.as_mut_ptr()) };
        if err < 0 {
            return Err(format!("mpv_render_context_render failed: {err}"));
        }
        Ok(())
    }

    /// Take the pending frame without drawing it (the hidden standby).
    pub fn render_skip(&self) -> Result<(), String> {
        let mut skip: c_int = 1;
        let mut params = [
            libmpv2_sys::mpv_render_param {
                type_: libmpv2_sys::mpv_render_param_type_MPV_RENDER_PARAM_SKIP_RENDERING,
                data: &mut skip as *mut _ as *mut c_void,
            },
            libmpv2_sys::mpv_render_param {
                type_: 0,
                data: std::ptr::null_mut(),
            },
        ];
        let err = unsafe { libmpv2_sys::mpv_render_context_render(self.ctx, params.as_mut_ptr()) };
        if err < 0 {
            return Err(format!("mpv_render_context_render (skip) failed: {err}"));
        }
        Ok(())
    }

    /// Tell mpv the frame it last rendered has been handed to the display;
    /// it uses the timing for its own vsync estimate.
    pub fn report_swap(&self) {
        unsafe { libmpv2_sys::mpv_render_context_report_swap(self.ctx) }
    }
}

impl Drop for RenderCtx {
    /// Must run with the GL context current.
    fn drop(&mut self) {
        unsafe {
            libmpv2_sys::mpv_render_context_set_update_callback(
                self.ctx,
                None,
                std::ptr::null_mut(),
            );
            libmpv2_sys::mpv_render_context_free(self.ctx);
        }
        if let Some(cb) = self.update.take() {
            drop(unsafe { Box::from_raw(cb) });
        }
    }
}
