//! The window, taskbar and Dock icon: the game's own red shield with the "2",
//! the same artwork as the iPhone and Android app icons.
//!
//! Not gamemd-derived. Red Alert 2 HD shows one icon everywhere; the retail red
//! star and the upstream artwork are not shown (the user's call). `app_icon.png`
//! is the iOS app icon (`ios/Assets.xcassets`) on macOS's icon grid: an 824 px
//! tile with 185 px corners on a 1024 px canvas, transparent outside, so the
//! Dock shows it at the size of other apps.

use winit::window::{Icon, WindowAttributes};

/// The red shield on macOS's icon grid.
const APP_ICON_PNG: &[u8] = include_bytes!("app_icon.png");

/// The window, taskbar and Dock icon: the red shield.
pub struct WindowIcon {
    /// The icon as a PNG file, which macOS's Dock reads directly.
    #[cfg_attr(
        not(target_os = "macos"),
        expect(dead_code, reason = "only macOS sets the icon from the file")
    )]
    file: Vec<u8>,
    /// The decoded picture, for winit's window icon (Windows and X11).
    rgba: image::RgbaImage,
}

impl WindowIcon {
    /// The red shield. `None` in a browser, which has no window icon (winit
    /// sets none there), and if the bundled picture does not decode.
    pub fn ours() -> Option<Self> {
        if cfg!(all(
            feature = "wasm",
            target_arch = "wasm32",
            target_os = "unknown"
        )) {
            return None;
        }
        Self::decode(APP_ICON_PNG.to_vec())
            .inspect_err(|err| log::warn!("App icon unreadable: {err}"))
            .ok()
    }

    fn decode(file: Vec<u8>) -> image::ImageResult<Self> {
        let rgba = image::load_from_memory_with_format(&file, image::ImageFormat::Png)?.into_rgba8();
        Ok(Self { file, rgba })
    }

    fn icon(&self) -> Option<Icon> {
        Icon::from_rgba(
            self.rgba.as_raw().clone(),
            self.rgba.width(),
            self.rgba.height(),
        )
        .inspect_err(|err| log::warn!("Window icon rejected: {err}"))
        .ok()
    }

    /// The window icon, and on Windows the taskbar icon. winit ignores both on
    /// macOS; see [`Self::set_dock_icon`].
    pub fn apply(&self, attributes: WindowAttributes) -> WindowAttributes {
        let Some(icon) = self.icon() else {
            return attributes;
        };
        #[cfg(windows)]
        let attributes = {
            use winit::platform::windows::WindowAttributesExtWindows;
            attributes.with_taskbar_icon(Some(icon.clone()))
        };
        attributes.with_window_icon(Some(icon))
    }

    /// [`Self::apply`] and [`Self::set_dock_icon`] for a window that is already
    /// open.
    pub fn show_on(&self, window: &crate::app::state::PlatformWindow) {
        if let Some(icon) = self.icon() {
            #[cfg(windows)]
            if let Some(window) = window.as_winit() {
                use winit::platform::windows::WindowExtWindows;
                window.set_taskbar_icon(Some(icon.clone()));
            }
            window.set_window_icon(Some(icon));
        }
        #[cfg(target_os = "macos")]
        self.set_dock_icon();
    }

    /// macOS has no per-window icon: the Dock and app switcher show the
    /// application's icon image. Call on the main thread once the window exists.
    #[cfg(target_os = "macos")]
    pub fn set_dock_icon(&self) {
        use objc2::{AllocAnyThread, MainThreadMarker};
        use objc2_app_kit::{NSApplication, NSImage};
        use objc2_foundation::NSData;

        let Some(mtm) = MainThreadMarker::new() else {
            log::warn!("Dock icon not set: not on the main thread");
            return;
        };
        let data = NSData::with_bytes(&self.file);
        let Some(image) = NSImage::initWithData(NSImage::alloc(), &data) else {
            log::warn!("Dock icon not set: AppKit could not read the icon");
            return;
        };
        // SAFETY: called on the main thread (checked above) with a valid image;
        // the setter's only documented hazard is passing `None`.
        unsafe { NSApplication::sharedApplication(mtm).setApplicationIconImage(Some(&image)) };
    }
}

#[cfg(all(test, tests_app_leaf))]
mod tests {
    use super::WindowIcon;

    #[test]
    fn the_icon_is_the_red_shield_on_the_macos_grid() {
        let icon = WindowIcon::ours().expect("the bundled PNG decodes").rgba;
        assert_eq!(icon.dimensions(), (1024, 1024));
        assert_eq!(icon.get_pixel(0, 0)[3], 0, "transparent outside the tile");
        assert_eq!(icon.get_pixel(512, 512)[3], 255, "opaque tile");
    }
}
