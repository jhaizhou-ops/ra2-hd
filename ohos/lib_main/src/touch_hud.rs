//! The touch overlay's NAPI side, as `android/lib_main/src/touch_hud.rs` is
//! its JNI side: the ArkTS overlay (`ohos/app/.../hud/TouchHud.ets`) reads
//! the engine's published state, queues its buttons and asks for cameos.
//! ArkTS calls these on the UI thread, which also runs the winit loop.

use std::sync::OnceLock;

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::Uint8Array;
use vera20k::touch_hud::{self, Picture};

/// Wakes an idle event loop so a queued button is applied at once.
static WAKE: OnceLock<winit::event_loop::EventLoopProxy<()>> = OnceLock::new();

pub(crate) fn set_wake(proxy: winit::event_loop::EventLoopProxy<()>) {
    let _ = WAKE.set(proxy);
}

/// The overlay is mounted: the engine publishes for it from now on.
#[napi]
pub fn hud_ready() {
    touch_hud::set_active(true);
}

/// The overlay was taken down (the page left).
#[napi]
pub fn hud_detach() {
    touch_hud::set_active(false);
}

/// The last published state, as the `touch_hud` protocol's JSON; empty while
/// none is published.
#[napi]
pub fn hud_state() -> String {
    touch_hud::state()
}

/// Queue one overlay command (`{"c": ...}`).
#[napi]
pub fn hud_command(json: String) {
    if touch_hud::queue(json)
        && let Some(proxy) = WAKE.get()
    {
        let _ = proxy.send_event(());
    }
}

/// A cameo: `null` while it is being drawn, an empty array when there is
/// none, else 8 bytes of little-endian width and height and then RGBA rows.
#[napi]
pub fn hud_picture(id: String) -> Option<Uint8Array> {
    let bytes = match touch_hud::picture(id, |width, height, rgba| {
        let mut data = Vec::with_capacity(8 + rgba.len());
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.extend_from_slice(rgba);
        data
    }) {
        Picture::Pending => return None,
        Picture::Missing => Vec::new(),
        Picture::Ready(bytes) => bytes,
    };
    Some(Uint8Array::new(bytes))
}

/// The screen's top-left cutout and corner, in screen pixels, as the page
/// measures them (`util::display_insets`): the message lane moves in by them.
static INSET_LEFT: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);
static INSET_TOP: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

pub(crate) fn install_display_insets() {
    vera20k::util::display_insets::install(vera20k::util::display_insets::Hooks {
        insets: || vera20k::util::display_insets::Insets {
            left: INSET_LEFT.load(std::sync::atomic::Ordering::Relaxed),
            top: INSET_TOP.load(std::sync::atomic::Ordering::Relaxed),
        },
    });
}

#[napi]
pub fn set_display_insets(left: i32, top: i32) {
    INSET_LEFT.store(left.max(0), std::sync::atomic::Ordering::Relaxed);
    INSET_TOP.store(top.max(0), std::sync::atomic::Ordering::Relaxed);
}

/// The shares of the window's width its cutouts hide at the left and right:
/// the menus keep clear of them, as on iOS.
#[napi]
pub fn set_safe_sides(left: f64, right: f64) {
    vera20k::ohos_hud::set_safe_sides(left as f32, right as f32);
}

/// Whether a match is up: the page turns the system's edge swipe for Back off
/// then, or a select box drawn from the edge would open the menu.
#[napi]
pub fn match_shows() -> bool {
    vera20k::app::android_back::in_match()
}

/// Whether the screen must stay on now.
#[napi]
pub fn keep_awake() -> bool {
    vera20k::ohos_hud::keep_awake()
}

/// Whether two fingers may pinch the zoom: not under the phone overlay,
/// which zooms from its view distance strip (`vera20k::ohos_hud`).
#[napi]
pub fn hud_set_pinch(allowed: bool) {
    vera20k::ohos_hud::set_pinch_allowed(allowed);
}

/// Whether the overlay would take a battlefield long press taking hold now
/// (the phone overlay's order wheel).
#[napi]
pub fn hud_set_long_press_ready(ready: bool) {
    vera20k::ohos_hud::set_long_press_ready(ready);
}

/// True once after the engine handed a long press to the overlay.
#[napi]
pub fn hud_take_long_press() -> bool {
    vera20k::ohos_hud::take_long_press()
}

/// True once after a long press took hold: the overlay vibrates.
#[napi]
pub fn hud_take_haptic() -> bool {
    vera20k::ohos_hud::take_haptic()
}

/// The Ability's device type (`deviceInfo.deviceType`): a `2in1` plays as
/// the macOS app does (`vera20k::ohos_hud::desktop`).
#[napi]
pub fn set_device_type(device_type: String) {
    vera20k::ohos_hud::set_device_type(&device_type);
}

/// The system's language as a POSIX locale (`zh_CN`), from the Ability before
/// the engine starts: the engine follows the system language through
/// `sys_locale`, which reads `LANGUAGE`, then `LANG`, on a Linux target.
#[napi]
pub fn set_system_language(locale: String) {
    ohos_hilog_binding::hilog_info!(
        format!("system language {locale:?}, inherited LANG {:?}", std::env::var("LANG")).as_str()
    );
    if locale.is_empty() {
        return;
    }
    // The app process inherits a LANG of its own (English on a Chinese
    // PC), so the system's language goes in LANGUAGE, which `sys_locale`
    // reads first, and LANG.
    // SAFETY: called on the UI thread from the Ability's window setup,
    // before the engine starts and before any thread of it reads the
    // environment.
    unsafe {
        std::env::set_var("LANGUAGE", &locale);
        std::env::set_var("LANG", format!("{locale}.UTF-8"));
    }
}
