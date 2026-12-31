//! Game-file import on HarmonyOS: the startup card's "Import game files"
//! (`ui::asset_import`), as Android's `AssetImportJob.kt` does it.
//!
//! The engine asks for a picker through `util::folder_picker`; the ArkTS page
//! polls [`picker_request`], opens the system `DocumentViewPicker` and answers
//! through [`picker_result`] with the picked folder's or ZIP's path, which the
//! picker grants this process read access to. A ZIP, the resource pack
//! RA2-HD.zip, unpacks as on iOS and the macOS app (`util::pack_import`): the
//! game folder, and the HD mod in Mods/VERA HD. A folder is copied here on
//! its own thread into a staging folder, renamed into an installation. Either
//! is only made visible by atomically replacing `VERA.INI`, so a failed or
//! cancelled import leaves a working installation alone.

use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use napi_derive_ohos::napi;
use vera20k::util::folder_picker::{self, Hooks};
use vera20k::util::import_status::{self, ImportEvent};

/// What the engine opens directly; a folder without these is not RA2 / YR.
const REQUIRED_ARCHIVES: [&str; 2] = ["ra2md.mix", "ra2.mix"];
/// A folder an import is still filling.
const STAGING_PREFIX: &str = "ra2-staging-";
/// A published installation; VERA.INI names one of these.
const INSTALLED_PREFIX: &str = "ra2-import-";
/// The free space a retail installation needs.
const REQUIRED_BYTES: u64 = 1700 << 20;
/// Progress is reported in steps: the card only draws text.
const PROGRESS_STEP_BYTES: u64 = 16 << 20;

const NONE: u32 = 0;
const FOLDER: u32 = 1;
const ZIP: u32 = 2;

/// The picker the page should open next ([`picker_request`] takes it).
static REQUEST: AtomicU32 = AtomicU32::new(NONE);
/// What the open picker picks, for [`picker_result`].
static PICKING: AtomicU32 = AtomicU32::new(NONE);
static RUNNING: AtomicBool = AtomicBool::new(false);
static CANCEL: AtomicBool = AtomicBool::new(false);
/// Set once VERA.INI names the new copy: too late to cancel.
static PUBLISHED: AtomicBool = AtomicBool::new(false);

pub(crate) fn install() {
    folder_picker::install(Hooks {
        folder: || request(FOLDER),
        zip: || request(ZIP),
        cancel,
    });
}

fn request(kind: u32) -> bool {
    if RUNNING.load(Ordering::SeqCst) {
        return false;
    }
    REQUEST.store(kind, Ordering::SeqCst);
    true
}

/// Held while cancel decides and while the import commits to publishing, so a
/// cancel the card accepted is never followed by a published import.
static COMMIT: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn cancel() -> bool {
    let _commit = COMMIT.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    if !RUNNING.load(Ordering::SeqCst) || PUBLISHED.load(Ordering::SeqCst) {
        return false;
    }
    CANCEL.store(true, Ordering::SeqCst);
    true
}

/// The picker the page should open now: 0 none, 1 a folder, 2 a ZIP file.
#[napi]
pub fn picker_request() -> u32 {
    let kind = REQUEST.swap(NONE, Ordering::SeqCst);
    if kind != NONE {
        PICKING.store(kind, Ordering::SeqCst);
    }
    kind
}

/// The picker's answer: the picked folder's path, or the picked ZIPs' paths
/// one per line, or an empty string when the player cancelled (or the picker
/// could not open).
#[napi]
pub fn picker_result(path: String) {
    let kind = PICKING.swap(NONE, Ordering::SeqCst);
    let picked = Some(path).filter(|path| !path.is_empty());
    match &picked {
        Some(path) if !RUNNING.swap(true, Ordering::SeqCst) => {
            log::info!("asset import: picked {path}");
            CANCEL.store(false, Ordering::SeqCst);
            PUBLISHED.store(false, Ordering::SeqCst);
            // The card switches to its copying step before the first progress.
            import_status::note(ImportEvent::Started);
            let source = PathBuf::from(path);
            let spawned = std::thread::Builder::new()
                .name("asset-import".into())
                .spawn(move || {
                    // The resource pack, RA2-HD.zip, unpacks as iOS and the
                    // macOS app unpack it (`util::pack_import`): the game
                    // folder, and the HD mod in Mods/VERA HD, which then plays.
                    if kind == ZIP {
                        // The picker allows two: the game's ZIP and the HD
                        // pack, one path per line.
                        let zips: Vec<PathBuf> = path_list(&source);
                        import_status::note(install_pack(&zips));
                        RUNNING.store(false, Ordering::SeqCst);
                        return;
                    }
                    let event = match run(&source) {
                        Ok(game) => {
                            log::info!("asset import: copied into {}; VERA.INI written", game.display());
                            ImportEvent::Done
                        }
                        Err(Stop::Cancelled) => ImportEvent::Cancelled,
                        Err(Stop::Failed(reason)) => {
                            log::error!("asset import: {reason}");
                            ImportEvent::Failed(reason)
                        }
                    };
                    import_status::note(event);
                    RUNNING.store(false, Ordering::SeqCst);
                });
            if let Err(error) = spawned {
                RUNNING.store(false, Ordering::SeqCst);
                import_status::note(ImportEvent::Failed(format!("Could not start the copy: {error}")));
            }
        }
        Some(_) => log::warn!("asset import: a copy is already running"),
        None => log::info!("asset import: picker cancelled"),
    }
    folder_picker::deliver(picked);
}

/// The picked paths, one per line.
fn path_list(picked: &Path) -> Vec<PathBuf> {
    picked
        .to_string_lossy()
        .lines()
        .filter(|line| !line.is_empty())
        .map(PathBuf::from)
        .collect()
}

enum Stop {
    Cancelled,
    Failed(String),
}

impl From<io::Error> for Stop {
    fn from(error: io::Error) -> Self {
        Stop::Failed(error.to_string())
    }
}

fn check_cancelled() -> Result<(), Stop> {
    if CANCEL.load(Ordering::SeqCst) { Err(Stop::Cancelled) } else { Ok(()) }
}

fn failed(reason: impl Into<String>) -> Stop {
    Stop::Failed(reason.into())
}

struct Progress {
    copied: u64,
    reported: u64,
}

impl Progress {
    fn add(&mut self, bytes: u64) {
        self.copied += bytes;
        if self.copied - self.reported >= PROGRESS_STEP_BYTES {
            self.reported = self.copied;
            import_status::note(ImportEvent::Progress(self.copied));
        }
    }
}

fn run(source: &Path) -> Result<PathBuf, Stop> {
    let files = vera20k::util::platform_dir::get()
        .ok_or_else(|| failed("The app data directory is unavailable"))?
        .to_path_buf();
    remove_abandoned(&files);
    let free = free_bytes(&files);
    if free < REQUIRED_BYTES {
        return Err(failed(format!(
            "not enough free space: {} MB free, {} MB needed",
            free >> 20,
            REQUIRED_BYTES >> 20
        )));
    }
    // Refuse a folder that is not an installation before copying anything.
    let missing = missing_archives(&names_in(source)?);
    if !missing.is_empty() {
        return Err(failed(format!("that folder has no {}", missing.join(" or "))));
    }
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
    let staging = files.join(format!("{STAGING_PREFIX}{stamp}"));
    fs::create_dir(&staging)?;
    let mut current = staging.clone();
    let result = (|| {
        let mut progress = Progress { copied: 0, reported: 0 };
        copy_tree(source, &staging, &mut progress)?;
        let game = staging.clone();
        check_cancelled()?;
        let installed = files.join(format!("{INSTALLED_PREFIX}{stamp}"));
        fs::rename(&staging, &installed)?;
        current = installed.clone();
        let relative = game.strip_prefix(&staging).map_err(|_| failed("the copy named a folder outside the import"))?;
        let installed_game = installed.join(relative);
        publish_config(&files, &installed_game)?;
        Ok(installed_game)
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(&current);
    }
    result
}

/// Unpack the resource pack, or a game folder's ZIP and the HD pack picked
/// together, into the app's files folder, then name its game folder in
/// VERA.INI.
fn install_pack(zips: &[PathBuf]) -> ImportEvent {
    let Some(files) = vera20k::util::platform_dir::get().map(Path::to_path_buf) else {
        return ImportEvent::Failed("The app data directory is unavailable".into());
    };
    let zips: Vec<&Path> = zips.iter().map(PathBuf::as_path).collect();
    vera20k::util::pack_import::install_all(
        &zips,
        &files,
        &CANCEL,
        &vera20k::util::resource_pack::free_space,
        &|installed| {
            publish_config(&files, &installed.game).map_err(|stop| match stop {
                Stop::Cancelled => io::Error::new(io::ErrorKind::Interrupted, "cancelled"),
                Stop::Failed(reason) => io::Error::other(reason),
            })
        },
    )
}

/// Point VERA.INI at the new installation: the engine owns the profile's
/// location and its atomic write.
fn publish_config(files: &Path, game: &Path) -> Result<(), Stop> {
    let _commit = COMMIT.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    check_cancelled()?;
    vera20k::util::config::select_game_folder(files, game)
        .map_err(|error| failed(&format!("{error:#}")))?;
    PUBLISHED.store(true, Ordering::SeqCst);
    Ok(())
}

/// Staging folders an import the process died in left behind.
fn remove_abandoned(files: &Path) {
    let Ok(entries) = fs::read_dir(files) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_name().to_string_lossy().starts_with(STAGING_PREFIX) && entry.path().is_dir() {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
}

fn free_bytes(path: &Path) -> u64 {
    let Ok(c_path) = std::ffi::CString::new(path.as_os_str().as_encoded_bytes()) else {
        return u64::MAX;
    };
    let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
    // SAFETY: `c_path` is a valid C string and `stat` a writable statvfs.
    if unsafe { libc::statvfs(c_path.as_ptr(), &mut stat) } != 0 {
        return u64::MAX;
    }
    (stat.f_bavail as u64).saturating_mul(stat.f_frsize as u64)
}

fn names_in(dir: &Path) -> Result<Vec<String>, Stop> {
    let entries = fs::read_dir(dir).map_err(|error| failed(format!("cannot read that folder: {error}")))?;
    Ok(entries
        .flatten()
        .filter(|entry| entry.path().is_file())
        .map(|entry| entry.file_name().to_string_lossy().into_owned())
        .collect())
}

fn missing_archives(names: &[String]) -> Vec<&'static str> {
    REQUIRED_ARCHIVES
        .into_iter()
        .filter(|wanted| !names.iter().any(|name| name.eq_ignore_ascii_case(wanted)))
        .collect()
}

/// A child of `dir` named by the picked folder or ZIP: one plain name.
fn child(dir: &Path, name: &str) -> Result<PathBuf, Stop> {
    if name.is_empty() || name == "." || name == ".." || name.contains(['/', '\\', '\0']) {
        return Err(failed(format!("Invalid file name in the chosen folder: {name}")));
    }
    Ok(dir.join(name))
}

fn copy_file(from: &Path, to: &Path, progress: &mut Progress) -> Result<(), Stop> {
    let mut input = fs::File::open(from).map_err(|error| failed(format!("cannot read {}: {error}", from.display())))?;
    let mut output = fs::File::create(to)?;
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        check_cancelled()?;
        let count = input.read(&mut buffer)?;
        if count == 0 {
            break;
        }
        output.write_all(&buffer[..count])?;
        progress.add(count as u64);
    }
    Ok(())
}

fn copy_tree(from: &Path, to: &Path, progress: &mut Progress) -> Result<(), Stop> {
    let entries = fs::read_dir(from).map_err(|error| failed(format!("cannot list {}: {error}", from.display())))?;
    for entry in entries {
        check_cancelled()?;
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let out = child(to, &name)?;
        let kind = entry.file_type()?;
        if kind.is_dir() {
            fs::create_dir(&out)?;
            copy_tree(&entry.path(), &out, progress)?;
        } else if kind.is_file() {
            copy_file(&entry.path(), &out, progress)?;
        }
    }
    Ok(())
}


