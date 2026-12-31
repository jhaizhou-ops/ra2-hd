//! One run of the resource pack's import, shared by the platforms that unpack
//! `RA2-HD.zip` themselves: iOS (`ios_pack_import`, from its document picker)
//! and the macOS app (`app::mac_pack_import`, from the open panel). It runs
//! [`resource_pack::install`] on the caller's background thread and posts its
//! progress and outcome through [`import_status`], which the missing-game card
//! drains.
//!
//! ## Dependency rules
//! - Part of util/: no dependencies on game modules.

use std::io;
use std::path::Path;
use std::sync::atomic::AtomicBool;

use crate::util::import_status::{self, ImportEvent};
use crate::util::resource_pack::{self, Installed, PackError};

/// How many bytes pass between two progress events.
const PROGRESS_STEP: u64 = 16 << 20;

/// Unpacks `zip` into `documents`, posting `Sized` and `Progress` events as it
/// goes, and returns the outcome event for the caller to post.
///
/// `then` runs once the folders are in place, for what a platform still has to
/// write (the macOS app's VERA.INI); its error fails the import.
pub fn install(
    zip: &Path,
    documents: &Path,
    stop: &AtomicBool,
    free_space: &dyn Fn(&Path) -> io::Result<u64>,
    then: &dyn Fn(&Installed) -> io::Result<()>,
) -> ImportEvent {
    install_all(&[zip], documents, stop, free_space, then)
}

/// [`install`] for several ZIPs picked together: the game folder's ZIP and
/// the HD pack, as Android's picker takes them.
pub fn install_all(
    zips: &[&Path],
    documents: &Path,
    stop: &AtomicBool,
    free_space: &dyn Fn(&Path) -> io::Result<u64>,
    then: &dyn Fn(&Installed) -> io::Result<()>,
) -> ImportEvent {
    log::info!(
        "pack import: unpacking {:?} into {}",
        zips,
        documents.display()
    );
    let mut reported = 0;
    let mut sized = false;
    let result = resource_pack::install_all(zips, documents, stop, free_space, &mut |done, total| {
        if !sized {
            sized = true;
            import_status::note(ImportEvent::Sized(total));
        }
        if done - reported >= PROGRESS_STEP || done == total {
            reported = done;
            import_status::note(ImportEvent::Progress(done));
        }
    })
    .and_then(|installed| then(&installed).map(|()| installed).map_err(PackError::Io));
    match result {
        Ok(installed) => {
            log::info!("pack import: installed {installed:?}");
            ImportEvent::Done
        }
        Err(PackError::Cancelled) => ImportEvent::Cancelled,
        Err(PackError::NoSpace { needed, free }) => {
            log::error!("pack import: {needed} bytes needed, {free} free");
            ImportEvent::NoSpace { needed, free }
        }
        Err(error) => {
            log::error!("pack import: {error}");
            ImportEvent::Failed(error.to_string())
        }
    }
}
