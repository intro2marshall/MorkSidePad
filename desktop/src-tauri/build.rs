fn main() {
    if cfg!(target_os = "macos") {
        let path = std::env::var("MORK_NATIVE_DIR").unwrap_or_else(|_| "../../build/native".into());
        println!("cargo:rerun-if-env-changed=MORK_NATIVE_DIR");
        println!("cargo:rustc-link-search=native={path}");
        println!("cargo:rustc-link-arg=-Wl,-rpath,@executable_path/../Frameworks");
    }
    tauri_build::build()
}
