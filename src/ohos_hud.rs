// Copyright (c) 2026 Halvor Nikolai Rusten and VERA20K contributors.
// SPDX-License-Identifier: GPL-3.0-only
// Additional GPLv3 Section 7 terms apply where applicable; see LEGAL.md.

//! HarmonyOS's native overlay (ArkTS, `ohos/app/entry/src/main/ets/hud`):
//! what `src/ios.rs` asks UIKit, answered from flags the overlay keeps.
//!
//! The overlay plays iOS's: the tablet one (TouchHud.ets) from a short side
//! of 600 vp, the phone's white gesture HUD (WhiteHud.ets) below it. ArkTS
//! cannot be called back from the engine during a touch, so the overlay
//! keeps each answer current through `ohos/lib_main/src/touch_hud.rs`
//! instead, and reads back what the engine decided.

use std::sync::atomic::{AtomicBool, Ordering};

/// Whether two fingers may pinch the zoom (not under the phone overlay).
static PINCH: AtomicBool = AtomicBool::new(true);
/// Whether the overlay would take a long press taking hold now.
static LONG_PRESS_READY: AtomicBool = AtomicBool::new(false);
/// A long press the engine handed to the overlay, not yet read.
static LONG_PRESS_TAKEN: AtomicBool = AtomicBool::new(false);
/// A long press took hold: the overlay vibrates once.
static HAPTIC: AtomicBool = AtomicBool::new(false);

/// Whether the screen must stay on now; the page asks (`GamePage.ets`).
static KEEP_AWAKE: AtomicBool = AtomicBool::new(true);

/// A 2-in-1 / PC: it plays as the macOS app does (keyboard and mouse, the
/// macOS import card, a restart after the import), not as iOS.
static DESKTOP: AtomicBool = AtomicBool::new(false);
/// What starts the app again (`ApplicationContext.restartApp`, through the
/// app-control bridge); set by the library.
static RESTART: std::sync::OnceLock<fn()> = std::sync::OnceLock::new();

/// `deviceInfo.deviceType`: `phone` (foldables too), `tablet` or `2in1`.
pub fn set_device_type(device_type: &str) {
    let desktop = device_type == "2in1";
    DESKTOP.store(desktop, Ordering::Relaxed);
    crate::render::frame_handoff::set_ohos_worker(desktop || device_type == "tablet");
    crate::ui::asset_import::set_desktop_app(desktop);
}

/// Whether this HarmonyOS device is a 2-in-1 / PC.
pub fn desktop() -> bool {
    DESKTOP.load(Ordering::Relaxed)
}

pub fn set_restart(restart: fn()) {
    let _ = RESTART.set(restart);
}

/// Start the app again, as the macOS app does after an import. Whether a
/// restart hook was installed.
pub fn restart() -> bool {
    match RESTART.get() {
        Some(restart) => {
            restart();
            true
        }
        None => false,
    }
}

/// Installs the haptic hook. Once, from the library's start.
pub fn install() {
    crate::touch_hud::set_haptic(|| HAPTIC.store(true, Ordering::Relaxed));
}

/// The shares of the window's width its cutouts hide, for the menus' layout.
pub fn set_safe_sides(left: f32, right: f32) {
    vera20k_gui::shell::geom::set_safe_sides(left, right);
}

pub fn set_keep_awake(awake: bool) {
    KEEP_AWAKE.store(awake, Ordering::Relaxed);
}

/// Whether the screen must stay on now.
pub fn keep_awake() -> bool {
    KEEP_AWAKE.load(Ordering::Relaxed)
}

pub fn set_pinch_allowed(allowed: bool) {
    PINCH.store(allowed, Ordering::Relaxed);
}

pub fn set_long_press_ready(ready: bool) {
    LONG_PRESS_READY.store(ready, Ordering::Relaxed);
}

pub fn take_long_press() -> bool {
    LONG_PRESS_TAKEN.swap(false, Ordering::Relaxed)
}

pub fn take_haptic() -> bool {
    HAPTIC.swap(false, Ordering::Relaxed)
}

/// Whether a two-finger gesture may pinch the zoom (`ios::pinch_allowed`).
pub fn pinch_allowed() -> bool {
    PINCH.load(Ordering::Relaxed)
}

/// Whether the overlay takes a long press that rests off the player's own
/// objects (`ios::long_press_claimed`); the rest of that touch is then the
/// overlay's.
pub fn long_press_claimed() -> bool {
    if LONG_PRESS_READY.swap(false, Ordering::Relaxed) {
        LONG_PRESS_TAKEN.store(true, Ordering::Relaxed);
        true
    } else {
        false
    }
}
