// Copyright (c) 2026 Halvor Nikolai Rusten and VERA20K contributors.
// SPDX-License-Identifier: GPL-3.0-only
// Additional GPLv3 Section 7 terms apply where applicable; see LEGAL.md.

#[path = "src/ice_build.rs"]
mod ice_build;
#[path = "src/app/shell_network_setup/network_build.rs"]
mod network_build;
#[path = "src/util/sha256_hex.rs"]
mod sha256_hex;
#[path = "src/test_group_cfgs.rs"]
mod test_group_cfgs;

fn main() {
    println!("cargo::rerun-if-changed=build.rs");
    test_group_cfgs::emit();
    multiplayer_build_identity();
    source_location();

    // Build scripts run on the host; inspect Cargo's target for cross-builds.
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").expect("Cargo sets target OS");
    let target_env = std::env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    if let Some(argument) = game_stack_link_arg(&target_os, &target_env) {
        // Only the game needs the larger startup stack. Leave resource tools,
        // tests, libraries and non-Windows targets at their existing defaults.
        println!("cargo::rustc-link-arg-bin=vera20k={argument}");
    }
    if target_os == "windows" {
        embed_windows_resources();
    }
    if target_os == "ios" {
        ios_hud();
    }
    // The sprite atlas's picture pages within a byte budget, frames read
    // again when drawn (`render/sprite_atlas_budget.rs`): a browser tab and
    // a phone end the game near a memory limit, and a match keeps showing
    // new types whose pictures would otherwise stay on the GPU for good.
    println!("cargo::rustc-check-cfg=cfg(picture_budget)");
    let browser = std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32")
        && target_os == "unknown"
        && std::env::var_os("CARGO_FEATURE_WASM").is_some();
    if browser
        || target_os == "android"
        || target_os == "ios"
        || target_os == "horizon"
        || target_env == "ohos"
    {
        println!("cargo::rustc-cfg=picture_budget");
    }
}

/// `VERA20K_NETWORK_BUILD`, which decides with the package version which
/// builds play together (docs/en/Networking.md, "Build check"). A package version
/// alone cannot identify two different development builds. Hash portable
/// source inputs (`network_build::add_source`), never paths on the build
/// machine, retail data, credentials or timestamps. `network_build::add_features`
/// counts enabled features except for test selection and specific platform
/// capabilities that leave multiplayer gameplay unchanged.
fn multiplayer_build_identity() {
    use sha2::{Digest, Sha256};
    use std::path::{Path, PathBuf};
    fn sources(directory: &Path, files: &mut Vec<PathBuf>) {
        for entry in std::fs::read_dir(directory).expect("read build source directory") {
            let entry = entry.expect("read build source entry");
            let kind = entry.file_type().expect("read build source type");
            if kind.is_dir() {
                sources(&entry.path(), files);
            } else if kind.is_file() && !entry.file_name().to_string_lossy().starts_with('.') {
                // Compiled lookup tables and shader sources are inputs too.
                // Restricting this walk to Rust misses include_bytes!/include_str!.
                files.push(entry.path());
            }
        }
    }
    let root =
        PathBuf::from(std::env::var_os("CARGO_MANIFEST_DIR").expect("Cargo manifest directory"));
    let mut files = Vec::new();
    for directory in ["src", "services/relay-protocol/src"] {
        println!("cargo::rerun-if-changed={directory}");
        sources(&root.join(directory), &mut files);
    }
    for file in [
        "Cargo.toml",
        "Cargo.lock",
        "src/Cargo.toml",
        "build.rs",
        "services/relay-protocol/Cargo.toml",
    ] {
        println!("cargo::rerun-if-changed={file}");
        files.push(root.join(file));
    }
    files.sort();
    // Keep v1's byte stream, but discard each source as soon as it is hashed.
    let mut input = Sha256::new();
    input.update(b"VERA20k multiplayer build v1\0");
    let mut add = |bytes: &[u8]| input.update(bytes);
    for file in files {
        network_build::add_source(
            &mut add,
            &file
                .strip_prefix(&root)
                .expect("source below root")
                .to_string_lossy(),
            &std::fs::read(&file).expect("read multiplayer build source"),
        );
    }
    // The MIX is binary; hash its raw identity instead of normalizing CRLF
    // as the source walk does. The runtime checks these exact release bytes.
    for (name, _, digest) in ice_build::identities(&root.join("data/Terrain"), |bytes| {
        Sha256::digest(bytes).into()
    }) {
        let hex = sha256_hex::digest_hex(digest);
        network_build::add_source(&mut add, &format!("Terrain/{name}"), hex.as_bytes());
    }
    let variables = std::env::vars().map(|(name, _)| name);
    for feature in network_build::add_features(add, variables) {
        println!("cargo::rerun-if-env-changed={feature}");
    }
    println!(
        "cargo::rustc-env=VERA20K_NETWORK_BUILD={}",
        sha256_hex::digest_hex(input.finalize().into())
    );
}

/// Where the startup splash's license notice says this build's source is: the
/// commit a release build was made from (`VERA20K_COMMIT`, which the Release
/// workflow and a launcher's engine build set), otherwise the repository. The
/// commit is also `VERA20K_BUILD_COMMIT`, which `--version` reports (empty
/// when unset). Neither is in the network build: the sources are.
fn source_location() {
    println!("cargo::rerun-if-env-changed=VERA20K_COMMIT");
    let commit = std::env::var("VERA20K_COMMIT")
        .unwrap_or_default()
        .trim()
        .to_owned();
    let source = if commit.is_empty() {
        "github.com/YuriPlanet/vera20k".to_owned()
    } else {
        format!("github.com/YuriPlanet/vera20k/tree/{commit}")
    };
    println!("cargo::rustc-env=VERA20K_SOURCE={source}");
    println!("cargo::rustc-env=VERA20K_BUILD_COMMIT={commit}");
}

/// The game's icon and version details, which Explorer, the Start menu and
/// Task Manager show for vera20k.exe. `winresource` compiles them with the
/// Windows SDK's resource compiler, which only a Windows host has; a build on
/// another host leaves them out.
#[cfg(windows)]
fn embed_windows_resources() {
    // Red Alert 2's own icon: the 32-bit images of retail game.exe's icon group.
    const ICON: &str = r".github\release\windows\vera20k.ico";
    println!("cargo::rerun-if-changed={ICON}");
    let mut resource = winresource::WindowsResource::new();
    resource
        .set_icon(ICON)
        .set("ProductName", "VERA20k")
        .set("FileDescription", "VERA20k")
        .set("OriginalFilename", "vera20k.exe")
        .set(
            "LegalCopyright",
            "Copyright © 2026 Halvor Nikolai Rusten and VERA20k contributors. \
             Free software under the GNU GPL version 3. \
             Not affiliated with or endorsed by Electronic Arts.",
        );
    // Only the game, like the stack size. It runs without them, so a missing
    // resource compiler costs a warning rather than the build; the Release
    // workflow checks that the shipped program has them.
    if let Err(error) = resource.compile_for("vera20k") {
        println!("cargo::warning=vera20k.exe has no icon or version details: {error}");
    }
}

#[cfg(not(windows))]
fn embed_windows_resources() {}

fn game_stack_link_arg(target_os: &str, target_env: &str) -> Option<String> {
    // Startup retains large App/AppState values across the event-loop and
    // rules-loading calls. Reserve 8 MiB without raising initial commitment:
    // Windows and iOS devices give the main thread 1 MiB otherwise.
    const RESERVE_BYTES: usize = 8 * 1024 * 1024;
    match (target_os, target_env) {
        ("windows", "msvc") => Some(format!("/STACK:{RESERVE_BYTES}")),
        ("windows", "gnu") => Some(format!("-Wl,--stack,{RESERVE_BYTES}")),
        ("ios", _) => Some(format!("-Wl,-stack_size,{RESERVE_BYTES:#x}")),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::game_stack_link_arg;

    #[test]
    fn msvc_reserves_eight_mib_without_overriding_commit() {
        assert_eq!(
            game_stack_link_arg("windows", "msvc").as_deref(),
            Some("/STACK:8388608")
        );
    }

    #[test]
    fn gnu_windows_uses_the_pe_linker_option() {
        assert_eq!(
            game_stack_link_arg("windows", "gnu").as_deref(),
            Some("-Wl,--stack,8388608")
        );
    }

    #[test]
    fn ios_devices_get_the_same_reserve_as_desktop() {
        assert_eq!(
            game_stack_link_arg("ios", "").as_deref(),
            Some("-Wl,-stack_size,0x800000")
        );
    }

    #[test]
    fn other_targets_do_not_receive_windows_linker_options() {
        for (os, environment) in [("linux", "gnu"), ("macos", ""), ("windows", "")] {
            assert_eq!(game_stack_link_arg(os, environment), None);
        }
    }
}

/// iOS's touch HUD is UIKit in Swift (`ios/hud`): compile it into a static
/// library for this target and link it, with the Swift runtime the OS ships.
fn ios_hud() {
    const DIRECTORY: &str = "ios/hud";
    println!("cargo::rerun-if-changed={DIRECTORY}");
    println!("cargo::rerun-if-env-changed=IPHONEOS_DEPLOYMENT_TARGET");
    // The SDK the HUD is built against follows the chosen Xcode (tools/ios_app.py).
    println!("cargo::rerun-if-env-changed=DEVELOPER_DIR");
    let target = std::env::var("TARGET").expect("Cargo sets TARGET");
    let simulator = target.ends_with("-sim");
    let sdk = if simulator { "iphonesimulator" } else { "iphoneos" };
    let min_os = std::env::var("IPHONEOS_DEPLOYMENT_TARGET").unwrap_or_else(|_| "16.0".into());
    let swift_target = format!(
        "arm64-apple-ios{min_os}{}",
        if simulator { "-simulator" } else { "" }
    );
    let mut sources: Vec<_> = std::fs::read_dir(DIRECTORY)
        .expect("read ios/hud")
        .map(|entry| entry.expect("read ios/hud entry").path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "swift"))
        .collect();
    sources.sort();
    let out = std::path::PathBuf::from(std::env::var("OUT_DIR").expect("Cargo sets OUT_DIR"));
    let status = std::process::Command::new("xcrun")
        .args(["-sdk", sdk, "swiftc", "-emit-library", "-static", "-parse-as-library"])
        .args(["-module-name", "VeraHud", "-O", "-target", &swift_target])
        .args(["-import-objc-header", &format!("{DIRECTORY}/VeraBridge.h")])
        .args(&sources)
        .arg("-o")
        .arg(out.join("libVeraHud.a"))
        .status()
        .expect("run swiftc");
    assert!(status.success(), "swiftc failed for {DIRECTORY}");
    let sdk_path = std::process::Command::new("xcrun")
        .args(["-sdk", sdk, "--show-sdk-path"])
        .output()
        .expect("run xcrun --show-sdk-path");
    let sdk_path = String::from_utf8(sdk_path.stdout).expect("SDK path is UTF-8");
    let toolchain = std::process::Command::new("xcrun")
        .args(["-sdk", sdk, "--find", "swiftc"])
        .output()
        .expect("run xcrun --find swiftc");
    let swiftc = std::path::PathBuf::from(String::from_utf8(toolchain.stdout).expect("UTF-8").trim());
    // The compatibility shims sit beside the toolchain; the runtime is the OS's.
    let shims = swiftc.parent().and_then(|bin| bin.parent()).map(|usr| usr.join("lib/swift").join(sdk));
    println!("cargo::rustc-link-search=native={}", out.display());
    println!("cargo::rustc-link-search=native={}/usr/lib/swift", sdk_path.trim());
    if let Some(shims) = shims {
        println!("cargo::rustc-link-search=native={}", shims.display());
    }
    println!("cargo::rustc-link-lib=static=VeraHud");
}
