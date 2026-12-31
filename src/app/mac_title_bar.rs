//! The macOS title bar: near black, with the window's own title on it.
//!
//! Not gamemd-derived; gamemd's window keeps the system title bar. The window
//! is created with a transparent title bar (`App::initialize`), so the bar
//! shows the window's background colour, which `style` sets, and the dark
//! appearance keeps the system's buttons and title text light on it.

use objc2::rc::Retained;
use objc2_app_kit::NSColor;
use winit::window::Window;

/// The bar's colour, sRGB 6,6,6.
const BAR_RGB: [f64; 3] = [6.0, 6.0, 6.0];

/// Colours `window`'s title bar.
pub fn style(window: &Window) {
    let Some(ns_window) =
        super::input::mac_pointer::winit_content_view(window).and_then(|view| view.window())
    else {
        return;
    };
    ns_window.setBackgroundColor(Some(&srgb(BAR_RGB)));
}

/// An opaque colour from 0-255 sRGB channels.
fn srgb(rgb: [f64; 3]) -> Retained<NSColor> {
    let [red, green, blue] = rgb.map(|channel| channel / 255.0);
    NSColor::colorWithSRGBRed_green_blue_alpha(red, green, blue, 1.0)
}
