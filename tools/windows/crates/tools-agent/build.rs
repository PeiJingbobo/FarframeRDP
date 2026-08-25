use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

fn main() {
    let manifest = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").expect("manifest directory"));
    let assets = manifest.join("../../assets");
    let resource_script = assets.join("farframe-tools.rc");
    let icon = assets.join("farframe-tools.ico");
    println!("cargo:rerun-if-changed={}", resource_script.display());
    println!("cargo:rerun-if-changed={}", icon.display());

    let target = env::var("TARGET").unwrap_or_default();
    let host = env::var("HOST").unwrap_or_default();
    if !target.ends_with("pc-windows-msvc") || !host.ends_with("pc-windows-msvc") {
        return;
    }

    let compiler = find_resource_compiler().expect("Windows SDK resource compiler not found");
    let output = PathBuf::from(env::var_os("OUT_DIR").expect("Cargo output directory"))
        .join("farframe-tools.res");
    let status = Command::new(compiler)
        .current_dir(&assets)
        .arg("/nologo")
        .arg(format!("/fo{}", output.display()))
        .arg(
            resource_script
                .file_name()
                .expect("resource script file name"),
        )
        .status()
        .expect("failed to start Windows resource compiler");
    assert!(status.success(), "Windows resource compilation failed");
    println!(
        "cargo:rustc-link-arg-bin=farframe-tools-agent={}",
        output.display()
    );
}

fn find_resource_compiler() -> Option<PathBuf> {
    let root = PathBuf::from(env::var_os("ProgramFiles(x86)")?)
        .join("Windows Kits")
        .join("10")
        .join("bin");
    let mut versions = fs::read_dir(root)
        .ok()?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| path.is_dir())
        .collect::<Vec<_>>();
    versions.sort();
    versions
        .into_iter()
        .rev()
        .map(|version| version.join(host_resource_architecture()).join("rc.exe"))
        .find(|compiler| compiler.is_file())
}

fn host_resource_architecture() -> &'static Path {
    if cfg!(target_arch = "aarch64") {
        Path::new("arm64")
    } else {
        Path::new("x64")
    }
}
