//! The macOS app's import of the game files from the missing-game card, the
//! same card and words iOS uses (`ui::asset_import`).
//!
//! Choose ZIP opens Finder's open panel on Downloads for the resource pack,
//! `RA2-HD.zip`, and a background thread unpacks it into the app's data folder
//! (`util::pack_import`, shared with iOS): the game folder beside VERA.INI,
//! the HD mod in `Mods/VERA HD`, which plays by default. VERA.INI then names
//! the new game folder. Choose Folder takes an installed Yuri's Revenge
//! folder instead, the first launch's chooser before the pack existed
//! (`app_bundle`), and names it without copying.
//!
//! The card follows both through `util::import_status`; its Restart starts
//! the next copy (`app::restart`), which plays from the new files.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

use objc2::MainThreadMarker;
use objc2_app_kit::{NSModalResponseOK, NSOpenPanel};
use objc2_foundation::{NSArray, NSOperationQueue, NSString, NSURL};

use crate::util::import_status::{self, ImportEvent};

/// Set by the card's Cancel, read by the running import.
static STOP: AtomicBool = AtomicBool::new(false);
/// From the button to the outcome: a second pick or import must wait.
static RUNNING: AtomicBool = AtomicBool::new(false);

/// Gives the missing-game card its pickers. Once, on a launch from the app
/// bundle, before the event loop.
pub(crate) fn install_hooks() {
    crate::util::folder_picker::install(crate::util::folder_picker::Hooks {
        folder: pick_folder,
        zip: pick_zip,
        cancel,
    });
}

fn cancel() -> bool {
    if !RUNNING.load(Ordering::Acquire) {
        return false;
    }
    STOP.store(true, Ordering::Relaxed);
    true
}

/// The open panel, run modally on the main thread from the card's button.
/// None when the player cancelled it or it could not open.
fn open_panel(folders: bool, message: &str) -> Option<PathBuf> {
    let main = MainThreadMarker::new()?;
    let panel = NSOpenPanel::openPanel(main);
    panel.setCanChooseFiles(!folders);
    panel.setCanChooseDirectories(folders);
    panel.setAllowsMultipleSelection(false);
    panel.setMessage(Some(&NSString::from_str(message)));
    if folders {
        // Porting Kit and Wineskin keep the game inside their wrapper app.
        panel.setTreatsFilePackagesAsDirectories(true);
    } else {
        #[expect(
            deprecated,
            reason = "takes extensions; its UTType replacement is not bound here"
        )]
        panel.setAllowedFileTypes(Some(&NSArray::from_retained_slice(&[NSString::from_str(
            "zip",
        )])));
        // Where Safari and the other browsers save the download.
        let downloads = std::env::var_os("HOME").map(|home| PathBuf::from(home).join("Downloads"));
        if let Some(start) = downloads.as_deref().and_then(NSURL::from_directory_path) {
            panel.setDirectoryURL(Some(&start));
        }
    }
    if panel.runModal() != NSModalResponseOK {
        return None;
    }
    panel.URL().and_then(|url| url.to_file_path())
}

/// The data folder the app runs in (`app_bundle::enter_data_folder`).
fn data_folder() -> std::io::Result<PathBuf> {
    crate::util::config::default_settings_dir().map_err(std::io::Error::other)
}

/// Runs `pick` on the main thread once the event being handled now is over.
/// The card's button runs inside winit's event handler, and the open panel's
/// modal loop delivers events of its own: winit refuses those while one is
/// being handled ("tried to handle event while another event is currently
/// being handled").
fn after_this_event(pick: fn()) {
    let block = block2::RcBlock::new(move || pick());
    // SAFETY: the main queue runs the block on the main thread, with nothing
    // borrowed; it only reads statics and opens AppKit's panel there.
    unsafe { NSOperationQueue::mainQueue().addOperationWithBlock(&block) };
}

/// Choose ZIP. A second press while the panel is up, or while an import
/// runs, has nothing to open: the panel's own loop hands the card the rest of
/// the click that opened it. It answers true, so the card reports no missing
/// picker.
fn pick_zip() -> bool {
    if RUNNING.swap(true, Ordering::AcqRel) {
        return true;
    }
    after_this_event(choose_zip);
    true
}

fn choose_zip() {
    let Some(zip) = open_panel(false, &crate::i18n::tr("VERA:ChooseZipMac")) else {
        // Cancelled: the card stays where it was.
        RUNNING.store(false, Ordering::Release);
        return;
    };
    STOP.store(false, Ordering::Relaxed);
    import_status::note(ImportEvent::Started);
    let started = std::thread::Builder::new()
        .name("pack-import".into())
        .spawn(move || {
            let event = match data_folder() {
                Ok(data) => crate::util::pack_import::install(
                    &zip,
                    &data,
                    &STOP,
                    &crate::util::resource_pack::free_space,
                    &|installed| name_game_folder(&data, &installed.game),
                ),
                Err(error) => ImportEvent::Failed(error.to_string()),
            };
            import_status::note(event);
            RUNNING.store(false, Ordering::Release);
        });
    if let Err(error) = started {
        import_status::note(ImportEvent::Failed(error.to_string()));
        RUNNING.store(false, Ordering::Release);
    }
}

/// Choose Folder. A second press while the panel is up, or while an import
/// runs, has nothing to open: the panel's own loop hands the card the rest of
/// the click that opened it. It answers true, so the card reports no missing
/// picker.
fn pick_folder() -> bool {
    if RUNNING.swap(true, Ordering::AcqRel) {
        return true;
    }
    after_this_event(choose_folder);
    true
}

fn choose_folder() {
    let picked = open_panel(true, &crate::i18n::tr("VERA:ChooseGameFolder"));
    if let Some(folder) = picked {
        let event = if !crate::assets::asset_manager::holds_master_archives(&folder) {
            log::info!("No ra2md.mix and ra2.mix in {}", folder.display());
            ImportEvent::Failed(crate::i18n::tr("VERA:ChooseGameFolderAgain"))
        } else {
            match data_folder().and_then(|data| name_game_folder(&data, &folder)) {
                Ok(()) => ImportEvent::Done,
                Err(error) => ImportEvent::Failed(error.to_string()),
            }
        };
        import_status::note(event);
    }
    RUNNING.store(false, Ordering::Release);
}

/// VERA.INI names `game`, so the next launch plays from it.
fn name_game_folder(data: &Path, game: &Path) -> std::io::Result<()> {
    crate::util::config::select_game_folder(data, game)
        .map_err(|error| std::io::Error::other(format!("{error:#}")))
}
