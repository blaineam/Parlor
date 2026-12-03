// Compiles Bumper Bash (Cores/bumperbash/bumperbash.c, unmodified) to wasm32 with clang's wasm backend.
fn main() {
    if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() != Ok("wasm32") {
        return;
    }
    let clang = std::env::var("WASM_CLANG").unwrap_or_else(|_| "/opt/homebrew/opt/llvm/bin/clang".into());
    cc::Build::new()
        .compiler(clang)
        .file("../../Cores/bumperbash/bumperbash.c")
        .include("c/include")
        .include("../../Cores/bumperbash")
        .flag("-ffreestanding")
        .flag("-fno-builtin-strlen")
        .flag("-std=c99")
        .opt_level(2)
        .warnings_into_errors(true)
        .flag("-Wall")
        .compile("bumperbash");
    println!("cargo:rerun-if-changed=../../Cores/bumperbash/bumperbash.c");
}
