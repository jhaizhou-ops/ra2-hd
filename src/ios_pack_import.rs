//! iOS's import of the resource pack, `RA2-HD.zip`, from the missing-game
//! card: the system document picker (`ios/hud/PackPicker.swift`) hands over
//! the picked file in place, and [`resource_pack::install`] unpacks it into
//! Documents on the picker's background queue (`util::pack_import`, shared
//! with the macOS app). The card follows through `util::import_status`, as it
//! follows Android's copy.

use std::ffi::{CStr, CString, OsStr, c_char};
use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

use crate::util::import_status::{self, ImportEvent};
use crate::util::resource_pack;

unsafe extern "C" {
    /// Shows the document picker for one ZIP; false when it did not open.
    fn vera_ios_pick_pack() -> bool;
    /// The bytes the volume holding `path` can take; -1 when unknown.
    fn vera_ios_free_bytes(path: *const c_char) -> i64;
}

/// Set by the card's Cancel, read by the running import.
static STOP: AtomicBool = AtomicBool::new(false);
/// Between the pick and the outcome: a second import must wait.
static RUNNING: AtomicBool = AtomicBool::new(false);

/// Gives the import card its ZIP picker. Once, on the main thread.
pub(crate) fn install_hooks() {
    crate::util::folder_picker::install(crate::util::folder_picker::Hooks {
        folder: || false,
        zip: pick,
        cancel,
    });
}

fn pick() -> bool {
    if RUNNING.load(Ordering::Acquire) {
        return false;
    }
    // SAFETY: no arguments; the card's buttons run on the main thread.
    unsafe { vera_ios_pick_pack() }
}

fn cancel() -> bool {
    if !RUNNING.load(Ordering::Acquire) {
        return false;
    }
    STOP.store(true, Ordering::Relaxed);
    true
}

/// The free space iOS reports for a file the player asked for, which counts
/// the caches it would purge; `statvfs` when it does not say.
fn free_space(path: &Path) -> io::Result<u64> {
    let name = CString::new(path.as_os_str().as_bytes())
        .map_err(|_| io::Error::from(io::ErrorKind::InvalidInput))?;
    // SAFETY: `name` is NUL-terminated and outlives the call.
    let bytes = unsafe { vera_ios_free_bytes(name.as_ptr()) };
    match u64::try_from(bytes) {
        Ok(bytes) => Ok(bytes),
        Err(_) => resource_pack::free_space(path),
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vera_pack_started() {
    STOP.store(false, Ordering::Relaxed);
    RUNNING.store(true, Ordering::Release);
    import_status::note(ImportEvent::Started);
}

/// # Safety
/// `reason` is null or a NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_pack_failed(reason: *const c_char) {
    let reason = if reason.is_null() {
        String::new()
    } else {
        // SAFETY: the caller passes a NUL-terminated string.
        unsafe { CStr::from_ptr(reason) }.to_string_lossy().into_owned()
    };
    log::error!("pack import: {reason}");
    import_status::note(ImportEvent::Failed(reason));
    RUNNING.store(false, Ordering::Release);
}

/// # Safety
/// `path` is a NUL-terminated file-system path.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn vera_pack_install(path: *const c_char) {
    // SAFETY: the caller passes a NUL-terminated string.
    let zip = PathBuf::from(OsStr::from_bytes(unsafe { CStr::from_ptr(path) }.to_bytes()));
    let event = match crate::util::config::default_settings_dir() {
        Ok(documents) => install(&zip, &documents),
        Err(error) => ImportEvent::Failed(error.to_string()),
    };
    import_status::note(event);
    RUNNING.store(false, Ordering::Release);
}

fn install(zip: &Path, documents: &Path) -> ImportEvent {
    crate::util::pack_import::install(zip, documents, &STOP, &free_space, &|_| Ok(()))
}
