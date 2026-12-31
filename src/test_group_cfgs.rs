//! Build-script half of the test groups (tools/README.md, "Test groups").
//!
//! Every build script of a crate with test groups includes this file. A test module is
//! declared `#[cfg(all(test, tests_<group>))]`; this emits each group's cfg.
//! Every group is on unless the package's `test-focus` feature narrows the
//! build to the groups whose `tests-<group>` feature is on, so a plain
//! `cargo test` always compiles the full suite.
//!
//! It also emits `native_hud`, the Android and iOS touch overlay cfg, so that
//! every crate of the workspace sees the same value.

/// Emit the `tests_<group>` cfgs for the package being built. The groups are
/// the `tests-*` features of its own Cargo.toml.
pub fn emit() {
    native_hud();
    own_audio_output();
    let manifest = std::path::Path::new(
        &std::env::var_os("CARGO_MANIFEST_DIR").expect("Cargo manifest directory"),
    )
    .join("Cargo.toml");
    println!("cargo::rerun-if-changed={}", manifest.display());
    let text = std::fs::read_to_string(&manifest).expect("read package manifest");
    let focus = std::env::var_os("CARGO_FEATURE_TEST_FOCUS").is_some();
    println!("cargo::rustc-check-cfg=cfg(test_focus)");
    if focus {
        println!("cargo::rustc-cfg=test_focus");
    }
    for line in text.lines() {
        let Some((name, _)) = line.split_once('=') else {
            continue;
        };
        let Some(group) = name.trim().strip_prefix("tests-") else {
            continue;
        };
        let cfg = format!("tests_{}", group.replace('-', "_"));
        println!("cargo::rustc-check-cfg=cfg({cfg})");
        let feature = format!("CARGO_FEATURE_{}", cfg.to_uppercase());
        if !focus || std::env::var_os(feature).is_some() {
            println!("cargo::rustc-cfg={cfg}");
        }
    }
}

/// Android's, iOS's and HarmonyOS's own touch overlays (TouchHud.kt, ios/hud,
/// ohos/app): the HUD, pinch, aiming keys and Touch Controls that the browser page lacks.
fn native_hud() {
    println!("cargo::rustc-check-cfg=cfg(native_hud)");
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    // HarmonyOS reports target_os "linux"; its env is "ohos".
    let target_env = std::env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    if target_os == "android" || target_os == "ios" || target_env == "ohos" {
        println!("cargo::rustc-cfg=native_hud");
    }
}

/// Targets without a CPAL host play through VERA's own output (one rodio
/// mixer): the browser (src/audio/web_output.rs) and HarmonyOS
/// (src/audio/ohos_output.rs).
fn own_audio_output() {
    println!("cargo::rustc-check-cfg=cfg(own_audio_output)");
    let browser = std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("wasm32")
        && std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("unknown")
        && std::env::var_os("CARGO_FEATURE_WASM").is_some();
    if browser || std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("ohos") {
        println!("cargo::rustc-cfg=own_audio_output");
    }
}
