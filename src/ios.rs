//! iOS's native layer: the UIKit touch HUD (`ios/hud`, Swift) over the game's
//! view, and the screen's safe area.
//!
//! The overlay speaks the touch HUD protocol (`touch_hud`, docs/en/wasm.md
//! "Touch HUD") through the C functions below, the way Android's activity does
//! through JNI. UIKit and winit's event loop share the main thread, so every
//! call here runs on it.

use std::ffi::{CStr, CString, c_char, c_void};
use std::sync::atomic::{AtomicPtr, AtomicU64, Ordering};

use crate::touch_hud::{self, Picture};
use crate::util::display_insets::{self, Insets};

unsafe extern "C" {
    /// Adds the overlay over the game's `UIView` and attaches it
    /// (`vera_hud_ready`).
    fn vera_ios_install_hud(view: *mut c_void);
    /// Lays the view out over the whole screen; its width in points.
    fn vera_ios_fill_screen(view: *mut c_void) -> f64;
    /// The view's safe area in points.
    fn vera_ios_safe_insets(
        view: *mut c_void,
        left: *mut f64,
        top: *mut f64,
        right: *mut f64,
        bottom: *mut f64,
    );
    /// The cover over the view during startup: a [`StartupCover`].
    fn vera_ios_startup_cover(view: *mut c_void, cover: i32);
    /// One short tap of the Taptic Engine, for a long press that took hold.
    fn vera_ios_haptic();
}

/// The game's `UIView`, for the safe-area hook.
static VIEW: AtomicPtr<c_void> = AtomicPtr::new(std::ptr::null_mut());
/// Pixels per point of the game's view, as `f64` bits.
static SCALE: AtomicU64 = AtomicU64::new(0);

/// Mounts the overlay over `window`'s view and installs the safe-area hook.
/// Once, after the window exists.
pub(crate) fn attach(window: &winit::window::Window) {
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    let Ok(handle) = window.window_handle() else {
        log::warn!("iOS: the window has no handle; no touch HUD");
        return;
    };
    let RawWindowHandle::UiKit(handle) = handle.as_raw() else {
        return;
    };
    let view = handle.ui_view.as_ptr();
    SCALE.store(window.scale_factor().to_bits(), Ordering::Relaxed);
    if VIEW.swap(view, Ordering::Relaxed).is_null() {
        display_insets::install(display_insets::Hooks { insets });
        crate::touch_hud::set_haptic(haptic);
        crate::ios_pack_import::install_hooks();
    }
    // SAFETY: `view` is winit's live UIView, and this runs on the main thread.
    unsafe { vera_ios_install_hud(view) };
}

/// The view fills the screen (`vera_ios_fill_screen`), menus and matches
/// alike: a menu's controls keep clear of the cutout and rounded corners
/// ([`vera20k_gui::shell::geom::set_safe_sides`]) while its backdrop reaches
/// the edges. Called every frame, so a turn or a resized iPad window is
/// followed too; Swift changes the window only when it is off.
pub(crate) fn fill_screen() {
    let view = VIEW.load(Ordering::Relaxed);
    if view.is_null() {
        return;
    }
    // SAFETY: winit's live UIView; main thread.
    let width = unsafe { vera_ios_fill_screen(view) };
    let (mut left, mut top, mut right, mut bottom) = (0.0, 0.0, 0.0, 0.0);
    // SAFETY: as above; the out-pointers are locals.
    unsafe { vera_ios_safe_insets(view, &mut left, &mut top, &mut right, &mut bottom) };
    if width > 0.0 {
        vera20k_gui::shell::geom::set_safe_sides((left / width) as f32, (right / width) as f32);
    }
}

/// What covers the game's view during startup; `ios/hud/StartupCover.swift`
/// reads these numbers.
#[derive(Clone, Copy)]
pub(crate) enum StartupCover {
    Gone = 0,
    /// The launch screen's black, and after a moment a spinner with a line that
    /// the first launch takes a while.
    Waiting = 1,
    /// Startup failed: iOS ends no app by itself, so the player is told to.
    Failed = 2,
}

pub(crate) fn startup_cover(cover: StartupCover) {
    let view = VIEW.load(Ordering::Relaxed);
    if !view.is_null() {
        // SAFETY: winit's live UIView; main thread.
        unsafe { vera_ios_startup_cover(view, cover as i32) };
    }
}

/// A long press took hold: the finger feels it as the info card or the select
/// box starts.
pub(crate) fn haptic() {
    // SAFETY: no arguments; the touch handlers that call this run on the main thread.
    unsafe { vera_ios_haptic() };
}

/// The safe area's left and top, in screen pixels.
fn insets() -> Insets {
    let view = VIEW.load(Ordering::Relaxed);
    if view.is_null() {
        return Insets::default();
    }
    let (mut left, mut top, mut right, mut bottom) = (0.0, 0.0, 0.0, 0.0);
    // SAFETY: the view outlives the app's one window; main thread.
    unsafe { vera_ios_safe_insets(view, &mut left, &mut top, &mut right, &mut bottom) };
    let scale = f64::from_bits(SCALE.load(Ordering::Relaxed)).max(1.0);
    Insets {
        left: (left * scale).round() as i32,
        top: (top * scale).round() as i32,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vera_hud_ready() {
    touch_hud::set_active(true);
}

/// The HUD state as JSON, null while there is none. Free with
/// [`vera_hud_free_string`].
#[unsafe(no_mangle)]
pub extern "C" fn vera_hud_state() -> *mut c_char {
    let state = touch_hud::state();
    if state.is_empty() {
        return std::ptr::null_mut();
    }
    CString::new(state).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// `text` is null or came from [`vera_hud_state`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_hud_free_string(text: *mut c_char) {
    if !text.is_null() {
        // SAFETY: the caller hands back a `CString::into_raw` pointer once.
        drop(unsafe { CString::from_raw(text) });
    }
}

/// # Safety
/// `json` is null or a NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_hud_command(json: *const c_char) {
    if json.is_null() {
        return;
    }
    // SAFETY: the caller passes a NUL-terminated string.
    let json = unsafe { CStr::from_ptr(json) };
    if let Ok(json) = json.to_str() {
        touch_hud::queue(json.to_owned());
    }
}

/// A cameo for the overlay: 0 while it is not drawn yet, 1 with its RGBA in
/// `rgba` (free with [`vera_hud_free_pixels`]), 2 when it has none.
///
/// # Safety
/// `id` is a NUL-terminated string and the out-pointers are writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_hud_picture(
    id: *const c_char,
    width: *mut u32,
    height: *mut u32,
    rgba: *mut *mut u8,
    len: *mut usize,
) -> i32 {
    if id.is_null() {
        return 2;
    }
    // SAFETY: the caller passes a NUL-terminated string.
    let Ok(id) = unsafe { CStr::from_ptr(id) }.to_str() else {
        return 2;
    };
    match touch_hud::picture(id.to_owned(), |w, h, pixels| (w, h, pixels.to_vec())) {
        Picture::Pending => 0,
        Picture::Missing => 2,
        Picture::Ready((w, h, pixels)) => {
            let pixels = pixels.into_boxed_slice();
            // SAFETY: the caller's out-pointers are writable.
            unsafe {
                *width = w;
                *height = h;
                *len = pixels.len();
                *rgba = Box::into_raw(pixels).cast::<u8>();
            }
            1
        }
    }
}

/// # Safety
/// `rgba` and `len` came from one [`vera_hud_picture`].
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_hud_free_pixels(rgba: *mut u8, len: usize) {
    if !rgba.is_null() {
        // SAFETY: the pointer and length are a leaked boxed slice's.
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(rgba, len)) });
    }
}
