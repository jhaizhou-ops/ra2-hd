//! The macOS app's application menu in the player's language.
//!
//! winit builds the menu from the executable's name with English words
//! ("About …", "Hide …", "Quit …"). The app retitles those items from VERA's
//! language files with the name macOS shows for the app, its localized
//! `CFBundleDisplayName` (Info.plist and `zh-Hans.lproj/InfoPlist.strings`).

use objc2::rc::Retained;
use objc2::{MainThreadMarker, sel};
use objc2_app_kit::NSApplication;
use objc2_foundation::{NSBundle, NSString, ns_string};

/// Retitle the application menu. On the main thread, once AppKit has built
/// it (winit's `applicationDidFinishLaunching`, before the first `resumed`).
pub(crate) fn localize() {
    let Some(main) = MainThreadMarker::new() else {
        return;
    };
    let Some(name) = app_name() else {
        return;
    };
    let app = NSApplication::sharedApplication(main);
    let Some(app_menu) = app
        .mainMenu()
        .and_then(|menu| menu.itemAtIndex(0))
        .and_then(|item| item.submenu())
    else {
        return;
    };
    for item in app_menu.itemArray().iter() {
        let action = item.action();
        let key = if action == Some(sel!(orderFrontStandardAboutPanel:)) {
            "VERA:MacMenuAbout"
        } else if action == Some(sel!(hide:)) {
            "VERA:MacMenuHide"
        } else if action == Some(sel!(hideOtherApplications:)) {
            "VERA:MacMenuHideOthers"
        } else if action == Some(sel!(unhideAllApplications:)) {
            "VERA:MacMenuShowAll"
        } else if action == Some(sel!(terminate:)) {
            "VERA:MacMenuQuit"
        } else if item.hasSubmenu() {
            "VERA:MacMenuServices"
        } else {
            continue;
        };
        let title = crate::i18n::tr_fill(key, &[("app", &name)]);
        item.setTitle(&NSString::from_str(&title));
    }
}

/// The app's name as macOS shows it, in the language macOS picked for the
/// bundle.
fn app_name() -> Option<String> {
    let bundle = NSBundle::mainBundle();
    [
        ns_string!("CFBundleDisplayName"),
        ns_string!("CFBundleName"),
    ]
    .into_iter()
    .find_map(|key| {
        let value = bundle.objectForInfoDictionaryKey(key)?;
        let name: Retained<NSString> = value.downcast().ok()?;
        Some(name.to_string()).filter(|name| !name.is_empty())
    })
}
