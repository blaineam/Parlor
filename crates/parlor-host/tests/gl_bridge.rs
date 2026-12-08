// SPDX-License-Identifier: AGPL-3.0-or-later
//! The desktop GL bridge (WGL on Windows, EGL on Linux) on its own, without a core: create a context, allocate the FBO,
//! clear it to a known colour through the proc table the cores use, and read it back as top-left BGRA. Needs a GL
//! driver (CI: Mesa llvmpipe); skipped when `PARLOR_REQUIRE_GL` is unset and no context can be made.
#![cfg(any(windows, target_os = "linux"))]
// The bridge is a native library of parlor-host; naming the crate makes the linker take it in.
use parlor_host as _;
use std::ffi::{c_char, c_int, c_uint, c_void, CStr, CString};

extern "C" {
    fn parlor_gl_supports(kind: c_uint, major: c_uint, minor: c_uint) -> c_int;
    fn parlor_gl_create(kind: c_uint, major: c_uint, minor: c_uint, depth: c_int, stencil: c_int) -> c_int;
    fn parlor_gl_make_current();
    fn parlor_gl_release();
    fn parlor_gl_resize(w: c_uint, h: c_uint) -> c_int;
    fn parlor_gl_fbo() -> usize;
    fn parlor_gl_proc(name: *const c_char) -> *mut c_void;
    fn parlor_gl_read_bgra(w: c_uint, h: c_uint, bottom_left: c_int, dst: *mut u8) -> c_int;
    fn parlor_gl_renderer() -> *const c_char;
    fn parlor_gl_destroy();
}

#[test]
fn context_fbo_clear_and_readback() {
    unsafe {
        assert_ne!(parlor_gl_supports(3, 3, 3), 0);
        if parlor_gl_create(3, 3, 3, 1, 1) == 0 {
            assert!(std::env::var_os("PARLOR_REQUIRE_GL").is_none(), "no GL context could be created");
            eprintln!("skip: no GL driver");
            return;
        }
        assert_ne!(parlor_gl_resize(64, 48), 0, "FBO");
        assert_ne!(parlor_gl_fbo(), 0);
        let f = |n: &str| parlor_gl_proc(CString::new(n).unwrap().as_ptr());
        let (clear_color, clear, bind_fb): (extern "system" fn(f32, f32, f32, f32), extern "system" fn(u32), extern "system" fn(u32, u32)) =
            (std::mem::transmute(f("glClearColor")), std::mem::transmute(f("glClear")), std::mem::transmute(f("glBindFramebuffer")));
        bind_fb(0x8D40, parlor_gl_fbo() as u32);
        clear_color(1.0, 0.0, 0.0, 1.0); // red
        clear(0x4000);
        let mut px = vec![0u8; 64 * 48 * 4];
        assert_ne!(parlor_gl_read_bgra(64, 48, 0, px.as_mut_ptr()), 0);
        // BGRA: blue 0, green 0, red 255.
        assert_eq!(&px[0..4], &[0, 0, 255, 255]);
        assert_eq!(&px[(64 * 48 - 1) * 4..], &[0, 0, 255, 255]);
        let r = CStr::from_ptr(parlor_gl_renderer()).to_string_lossy().into_owned();
        eprintln!("renderer: {r}");
        assert!(!r.is_empty());
        // The emulation thread takes the context over: release here, make current on another thread.
        parlor_gl_release();
        std::thread::spawn(|| {
            parlor_gl_make_current();
            let mut px = vec![0u8; 4];
            assert_ne!(parlor_gl_read_bgra(1, 1, 0, px.as_mut_ptr()), 0);
            assert_eq!(&px[..], &[0, 0, 255, 255]);
            parlor_gl_release();
        })
        .join()
        .unwrap();
        parlor_gl_make_current();
        parlor_gl_destroy();
    }
}
