// SPDX-License-Identifier: AGPL-3.0-or-later
//! Compiles rcheevos (MIT, vendored) and our thin RetroAchievements shim into the host library.
use std::path::PathBuf;

fn main() {
    let root = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").unwrap());
    let rc = root.join("vendor/rcheevos");
    let mut vendor = cc::Build::new();
    vendor
        .warnings(false) // third-party code: not ours to gate on
        .define("RC_CLIENT_SUPPORTS_HASH", None)
        .define("RC_DISABLE_LUA", None)
        .include(rc.join("include"))
        .include(rc.join("src"))
        .include(root.join("vendor/libretro"));
    let mut files = vec![rc.join("src/rc_client.c"), rc.join("src/rc_compat.c"), rc.join("src/rc_libretro.c"), rc.join("src/rc_util.c"), rc.join("src/rc_version.c")];
    for dir in ["src/rapi", "src/rcheevos", "src/rhash", "src/rurl"] {
        for e in std::fs::read_dir(rc.join(dir)).unwrap() {
            let p = e.unwrap().path();
            if p.extension().is_some_and(|x| x == "c") {
                files.push(p);
            }
        }
    }
    files.sort();
    for f in &files {
        vendor.file(f);
    }
    vendor.compile("rcheevos");

    // Our shim: strict (GNU-style flags; MSVC gets its own warning level and /WX).
    let strict = |b: &mut cc::Build| {
        if b.get_compiler().is_like_msvc() {
            b.define("_CRT_SECURE_NO_WARNINGS", None).flag("/W3").flag("/WX");
        } else {
            b.flag("-Wall").flag("-Wextra").flag("-Werror");
        }
    };
    let mut ra = cc::Build::new();
    ra.file(root.join("csrc/parlor_ra.c"))
        .define("RC_CLIENT_SUPPORTS_HASH", None)
        .include(rc.join("include"))
        .include(rc.join("src"))
        .include(root.join("vendor/libretro"));
    strict(&mut ra);
    ra.compile("parlor_ra");

    let mut log = cc::Build::new();
    log.file(root.join("csrc/parlor_log.c"));
    strict(&mut log);
    log.compile("parlor_log");
    println!("cargo:rerun-if-changed=csrc/parlor_log.c");

    // Offscreen GL for the 3D cores (N64, DS, PSP). GL is deprecated on Apple platforms, hence the warning waiver.
    if std::env::var("CARGO_CFG_TARGET_VENDOR").as_deref() == Ok("apple") {
        cc::Build::new()
            .file(root.join("csrc/parlor_gl.m"))
            .flag("-fobjc-arc")
            .flag("-Wall")
            .flag("-Wextra")
            .flag("-Werror")
            .flag("-Wno-deprecated-declarations")
            .compile("parlor_gl");
        let os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
        println!("cargo:rustc-link-lib=framework={}", if os == "macos" { "OpenGL" } else { "OpenGLES" });
        println!("cargo:rustc-link-lib=framework=Foundation");
    }
    // Windows (WGL) and Linux (EGL): same bridge, no GL headers or link-time GL needed (everything is loaded at run time).
    if matches!(std::env::var("CARGO_CFG_TARGET_OS").as_deref(), Ok("windows") | Ok("linux")) {
        let mut gl = cc::Build::new();
        gl.file(root.join("csrc/parlor_gl_desktop.c"));
        strict(&mut gl);
        gl.compile("parlor_gl_desktop");
        if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("linux") {
            println!("cargo:rustc-link-lib=dl");
        } else {
            println!("cargo:rustc-link-lib=user32");
            println!("cargo:rustc-link-lib=gdi32");
        }
    }
    println!("cargo:rerun-if-changed=csrc/parlor_gl_desktop.c");
    println!("cargo:rerun-if-changed=csrc/parlor_gl.m");
    println!("cargo:rerun-if-changed=csrc/parlor_gl.h");
    println!("cargo:rerun-if-changed=csrc/parlor_ra.c");
    println!("cargo:rerun-if-changed=csrc/parlor_ra.h");
    println!("cargo:rerun-if-changed=vendor");
}
