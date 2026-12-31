//! Installs the one resource pack players download, `RA2-HD.zip`: the game
//! folder (`Yuri's Revenge/`, the folder holding `ra2md.mix` and `ra2.mix`)
//! beside the HD mod (`VERA HD/`), in one ZIP of Stored and DEFLATE entries,
//! ZIP64 when it needs to be.
//!
//! iOS unpacks it with this (`ios_pack_import`) into the app's Documents
//! folder: the game folder to `Documents/<its name>`, where a launch without
//! a saved game folder finds it (`config::ios_game_folder`), and the HD mod to
//! `Documents/Mods/VERA HD`, which plays by default (`config::HD_MOD`).
//! Android streams the same ZIP in its own copy (`AssetImportJob.kt`), since
//! a Storage Access Framework document need not be seekable.
//!
//! Everything lands in a hidden staging folder first; only whole folders are
//! renamed into place, so a cancelled, failed or killed import leaves the
//! previous installation as it was. The next import removes a killed one's
//! staging folder.
//!
//! ## Dependency rules
//! - Part of util/: no dependencies on game modules.

// Outside data reaches this module: it refuses bad input, never panics.
#![cfg_attr(
    not(test),
    deny(
        clippy::unwrap_used,
        clippy::expect_used,
        clippy::panic,
        clippy::unreachable
    )
)]

use std::fs::{self, File};
use std::io::{self, BufReader, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};

use crate::util::config::HD_MOD;

// The archives the engine opens directly; the game folder is the pack's
// one top folder holding both.
use crate::util::case_insensitive_path::MASTER_ARCHIVES;

/// A pack still unpacking, hidden from the Files app by its leading dot.
const STAGING_PREFIX: &str = ".ra2-pack-";

/// Room kept free beyond the unpacked files: the file system's own records
/// and the settings the first launch writes.
const SPARE_BYTES: u64 = 64 << 20;

/// How much one read and write moves.
const BUFFER_BYTES: usize = 1 << 20;

/// Why an import stopped.
#[derive(Debug)]
pub enum PackError {
    /// The player cancelled; nothing was published.
    Cancelled,
    /// The unpacked files need `needed` bytes and the device has `free`.
    NoSpace { needed: u64, free: u64 },
    /// The ZIP is not the resource pack or a game folder's ZIP: no top folder
    /// holds both master archives.
    NotAPack,
    /// The ZIP is damaged or names a path outside its folder.
    Damaged(String),
    Io(io::Error),
}

impl std::fmt::Display for PackError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Cancelled => f.write_str("cancelled"),
            Self::NoSpace { needed, free } => {
                write!(f, "not enough space: {} MB needed, {} MB free", needed >> 20, free >> 20)
            }
            Self::NotAPack => f.write_str("no folder in that ZIP holds ra2md.mix and ra2.mix"),
            Self::Damaged(why) => write!(f, "cannot read that ZIP ({why})"),
            Self::Io(error) => error.fmt(f),
        }
    }
}

impl From<io::Error> for PackError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<zip::result::ZipError> for PackError {
    fn from(error: zip::result::ZipError) -> Self {
        match error {
            zip::result::ZipError::Io(error) => Self::Io(error),
            other => Self::Damaged(other.to_string()),
        }
    }
}

/// Where an import put its folders.
#[derive(Debug, PartialEq, Eq)]
pub struct Installed {
    pub game: PathBuf,
    /// `Mods/VERA HD`, when the ZIP carried it.
    pub hd: Option<PathBuf>,
}

/// What the ZIP's central directory says, read before any byte is written.
struct Plan {
    /// The game's top folder, as the ZIP spells it.
    game: String,
    /// Whether a `VERA HD/` top folder is present.
    hd: bool,
    /// Unpacked bytes of the entries that will be written.
    bytes: u64,
}

/// Unpacks `zip` into `documents` and returns the published folders.
///
/// `free_space` reports the bytes the volume holding `documents` can still
/// take; `progress` receives the bytes written so far and the total.
pub fn install(
    zip: &Path,
    documents: &Path,
    stop: &AtomicBool,
    free_space: &dyn Fn(&Path) -> io::Result<u64>,
    progress: &mut dyn FnMut(u64, u64),
) -> Result<Installed, PackError> {
    install_all(&[zip], documents, stop, free_space, progress)
}

/// Unpacks several ZIPs picked together, as Android's picker takes them:
/// the resource pack, or a game folder's ZIP and the HD pack beside it. All
/// go into one staging folder; one game folder among them all.
pub fn install_all(
    zips: &[&Path],
    documents: &Path,
    stop: &AtomicBool,
    free_space: &dyn Fn(&Path) -> io::Result<u64>,
    progress: &mut dyn FnMut(u64, u64),
) -> Result<Installed, PackError> {
    remove_abandoned(documents);
    let mut archives = Vec::with_capacity(zips.len());
    for zip in zips {
        archives.push(zip::ZipArchive::new(BufReader::with_capacity(
            BUFFER_BYTES,
            File::open(zip)?,
        ))?);
    }
    let mut surveys = Vec::with_capacity(archives.len());
    for archive in &mut archives {
        surveys.push(survey(archive)?);
    }
    let plan = plan(surveys)?;
    let needed = plan.bytes.saturating_add(SPARE_BYTES);
    let free = free_space(documents)?;
    if free < needed {
        return Err(PackError::NoSpace { needed, free });
    }
    progress(0, plan.bytes);
    let staging = tempfile::Builder::new()
        .prefix(STAGING_PREFIX)
        .tempdir_in(documents)?;
    let mut done = 0u64;
    for archive in &mut archives {
        let written = unpack(archive, &plan, staging.path(), stop, &mut done, progress);
        match written {
            Err(PackError::Io(error)) if error.kind() == io::ErrorKind::StorageFull => {
                return Err(PackError::NoSpace {
                    needed,
                    free: free_space(documents).unwrap_or(0),
                });
            }
            other => other?,
        }
    }
    check_stop(stop)?;
    let hd = if plan.hd {
        let mods = documents.join("Mods");
        fs::create_dir_all(&mods)?;
        let target = mods.join(HD_MOD);
        replace(&staging.path().join(HD_MOD), &target, &staging.path().join(".old-hd"))?;
        Some(target)
    } else {
        None
    };
    let game = documents.join(&plan.game);
    if let Err(error) =
        replace(&staging.path().join(&plan.game), &game, &staging.path().join(".old-game"))
    {
        // Not half new: the HD mod goes back to the one installed before.
        if let Some(target) = &hd {
            restore(target, &staging.path().join(".old-hd"));
        }
        return Err(error.into());
    }
    point_config_at(documents, &game)?;
    // Dropping the staging folder removes the replaced installations.
    drop(staging);
    Ok(Installed { game, hd })
}

/// A folder name the game folder may not take: it would replace the mods
/// folder, the HD mod or a hidden folder of the app's own.
fn reserved(name: &str) -> bool {
    name.eq_ignore_ascii_case("Mods") || name == HD_MOD || name.starts_with('.')
}

/// One ZIP's central directory: the top folders holding the retail
/// archives, whether the HD mod is there, and each file's size.
struct Survey {
    tops: Vec<(String, usize)>,
    hd: bool,
    sizes: Vec<(String, u64)>,
}

/// Reads every entry's name and size from the central directory: refuses a
/// path outside the ZIP or a link.
fn survey<R: Read + io::Seek>(archive: &mut zip::ZipArchive<R>) -> Result<Survey, PackError> {
    let mut tops: Vec<(String, usize)> = Vec::new();
    let mut hd = false;
    let mut sizes: Vec<(String, u64)> = Vec::with_capacity(archive.len());
    for index in 0..archive.len() {
        let entry = archive.by_index_raw(index)?;
        let path = entry
            .enclosed_name()
            .filter(|path| path.components().all(|step| matches!(step, Component::Normal(_))))
            .ok_or_else(|| PackError::Damaged(format!("a path outside its folder: {}", entry.name().unwrap_or_default())))?;
        if entry.is_symlink() {
            return Err(PackError::Damaged(format!("a link at {}", path.display())));
        }
        let steps: Vec<&str> = path.iter().filter_map(|step| step.to_str()).collect();
        let Some(&top) = steps.first() else { continue };
        if ignored(&steps) {
            continue;
        }
        hd |= top == HD_MOD;
        if !entry.is_dir() {
            sizes.push((top.to_owned(), entry.size()));
            if let [_, file] = steps.as_slice()
                && MASTER_ARCHIVES.iter().any(|name| name.eq_ignore_ascii_case(file))
            {
                match tops.iter_mut().find(|(name, _)| name == top) {
                    Some((_, count)) => *count += 1,
                    None => tops.push((top.to_owned(), 1)),
                }
            }
        }
    }
    Ok(Survey { tops, hd, sizes })
}

/// Finds the one game folder among the ZIPs and sums the bytes to write.
fn plan(surveys: Vec<Survey>) -> Result<Plan, PackError> {
    let mut tops: Vec<(String, usize)> = Vec::new();
    let mut hd = false;
    let mut sizes = Vec::new();
    for survey in surveys {
        hd |= survey.hd;
        sizes.extend(survey.sizes);
        for (top, count) in survey.tops {
            match tops.iter_mut().find(|(name, _)| *name == top) {
                Some((_, total)) => *total += count,
                None => tops.push((top, count)),
            }
        }
    }
    let mut bytes = 0u64;
    let mut games = tops
        .into_iter()
        .filter(|(name, count)| *count >= MASTER_ARCHIVES.len() && !reserved(name))
        .map(|(name, _)| name);
    let game = games.next().ok_or(PackError::NotAPack)?;
    if games.next().is_some() {
        return Err(PackError::Damaged("more than one game folder".into()));
    }
    for (top, size) in sizes {
        if top == game || top == HD_MOD {
            bytes = bytes.saturating_add(size);
        }
    }
    Ok(Plan { game, hd, bytes })
}

/// Metadata a Mac or Windows adds to a ZIP, never written.
fn ignored(steps: &[&str]) -> bool {
    steps.iter().any(|step| {
        *step == "__MACOSX"
            || step.eq_ignore_ascii_case(".DS_Store")
            || step.eq_ignore_ascii_case("Thumbs.db")
    })
}

/// Writes the game folder's and the HD mod's entries under `target`, in the
/// ZIP's own order, so the file is read front to back once.
fn unpack<R: Read + io::Seek>(
    archive: &mut zip::ZipArchive<R>,
    plan: &Plan,
    target: &Path,
    stop: &AtomicBool,
    done: &mut u64,
    progress: &mut dyn FnMut(u64, u64),
) -> Result<(), PackError> {
    let mut buffer = vec![0u8; BUFFER_BYTES];
    for index in 0..archive.len() {
        check_stop(stop)?;
        let mut entry = archive.by_index(index)?;
        let Some(path) = entry.enclosed_name() else {
            continue;
        };
        let steps: Vec<&str> = path.iter().filter_map(|step| step.to_str()).collect();
        match steps.first() {
            Some(&top) if (top == plan.game || top == HD_MOD) && !ignored(&steps) => {}
            _ => continue,
        }
        let out = target.join(&path);
        if entry.is_dir() {
            fs::create_dir_all(&out)?;
            continue;
        }
        if let Some(parent) = out.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut file = File::create(&out)?;
        loop {
            check_stop(stop)?;
            // The reader checks the entry's CRC-32 once it reaches its end.
            let count = entry.read(&mut buffer)?;
            if count == 0 {
                break;
            }
            file.write_all(buffer.get(..count).unwrap_or_default())?;
            *done += count as u64;
            progress(*done, plan.bytes);
        }
    }
    Ok(())
}

/// Moves `from` to `to`; an installation already at `to` moves to `aside`
/// first, which the caller deletes with its staging folder. When the move
/// fails, the installation goes back to `to`.
fn replace(from: &Path, to: &Path, aside: &Path) -> io::Result<()> {
    let had = fs::symlink_metadata(to).is_ok();
    if had {
        fs::rename(to, aside)?;
    }
    fs::rename(from, to).inspect_err(|_| {
        if had {
            let _ = fs::rename(aside, to);
        }
    })
}

/// Undoes a [`replace`] that went through: the new folder at `to` leaves,
/// and the installation set `aside` comes back.
fn restore(to: &Path, aside: &Path) {
    let _ = fs::remove_dir_all(to);
    if fs::symlink_metadata(aside).is_ok() {
        let _ = fs::rename(aside, to);
    }
}

/// A profile that already names a game folder would keep the new one unused,
/// so it names the new folder; without a saved one the launch finds the game
/// folder itself. A profile that cannot be read is written anew for the same
/// reason.
fn point_config_at(documents: &Path, game: &Path) -> io::Result<()> {
    use crate::util::config::{GameConfig, select_game_folder};
    let saved = GameConfig::load_in(documents, game)
        .map_or(true, |config| config.paths.has_saved_game_dir());
    if saved {
        select_game_folder(documents, game).map_err(io::Error::other)?;
    }
    Ok(())
}

/// Staging folders a killed import left behind: nothing else removes them,
/// and each holds space this import needs.
fn remove_abandoned(documents: &Path) {
    let Ok(entries) = fs::read_dir(documents) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_name().to_string_lossy().starts_with(STAGING_PREFIX) {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
}

fn check_stop(stop: &AtomicBool) -> Result<(), PackError> {
    if stop.load(Ordering::Relaxed) {
        Err(PackError::Cancelled)
    } else {
        Ok(())
    }
}

/// The bytes an unprivileged process can still write on the volume holding
/// `path`, from `statvfs`.
#[cfg(unix)]
pub fn free_space(path: &Path) -> io::Result<u64> {
    use std::os::unix::ffi::OsStrExt;
    let name = std::ffi::CString::new(path.as_os_str().as_bytes())
        .map_err(|_| io::Error::from(io::ErrorKind::InvalidInput))?;
    // SAFETY: `name` is NUL-terminated and `stats` is a writable local.
    let mut stats: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(name.as_ptr(), &mut stats) } != 0 {
        return Err(io::Error::last_os_error());
    }
    #[allow(clippy::unnecessary_cast)]
    Ok((stats.f_bavail as u64).saturating_mul(stats.f_frsize as u64))
}

#[cfg(all(test, tests_util))]
mod tests {
    use super::*;
    use zip::write::SimpleFileOptions;
    use zip::{CompressionMethod, ZipWriter};

    struct Fixture(tempfile::TempDir);

    impl Fixture {
        fn new() -> Self {
            let fixture = Self(tempfile::tempdir().unwrap());
            fs::create_dir(fixture.documents()).unwrap();
            fixture
        }

        fn documents(&self) -> PathBuf {
            self.0.path().join("Documents")
        }

        fn zip(&self, entries: &[(&str, &[u8], CompressionMethod, bool)]) -> PathBuf {
            let path = self.0.path().join("RA2-HD.zip");
            let mut writer = ZipWriter::new(File::create(&path).unwrap());
            for (name, data, method, zip64) in entries {
                let options = SimpleFileOptions::default()
                    .compression_method(*method)
                    .large_file(*zip64);
                if name.ends_with('/') {
                    writer.add_directory(*name, options).unwrap();
                } else {
                    writer.start_file(*name, options).unwrap();
                    writer.write_all(data).unwrap();
                }
            }
            writer.finish().unwrap();
            path
        }

        fn install(&self, zip: &Path, free: u64) -> Result<Installed, PackError> {
            let stop = AtomicBool::new(false);
            install(zip, &self.documents(), &stop, &|_| Ok(free), &mut |_, _| {})
        }
    }

    const D: CompressionMethod = CompressionMethod::Deflated;
    const S: CompressionMethod = CompressionMethod::Stored;

    fn pack() -> Vec<(&'static str, &'static [u8], CompressionMethod, bool)> {
        vec![
            ("Yuri's Revenge/", b"", S, false),
            ("Yuri's Revenge/ra2md.mix", b"expand mix expand mix expand mix", D, false),
            ("Yuri's Revenge/RA2.MIX", b"main mix", D, true),
            ("Yuri's Revenge/Movies/intro.webm", b"av1", S, false),
            ("Yuri's Revenge/Music/score.opus", b"opus", S, true),
            ("VERA HD/mod.ini", b"[Mod]\nName=HD\n", D, false),
            ("VERA HD/hd_art/gi.webp", b"RIFFwebp", S, false),
            ("__MACOSX/VERA HD/._mod.ini", b"junk", S, false),
            ("VERA HD/.DS_Store", b"junk", S, false),
        ]
    }

    #[test]
    fn the_pack_installs_the_game_beside_the_hd_mod() {
        let fixture = Fixture::new();
        let zip = fixture.zip(&pack());
        let installed = fixture.install(&zip, u64::MAX).unwrap();
        let documents = fixture.documents();
        assert_eq!(installed.game, documents.join("Yuri's Revenge"));
        assert_eq!(installed.hd, Some(documents.join("Mods/VERA HD")));
        assert_eq!(fs::read(documents.join("Yuri's Revenge/ra2md.mix")).unwrap(), b"expand mix expand mix expand mix");
        assert_eq!(fs::read(documents.join("Yuri's Revenge/RA2.MIX")).unwrap(), b"main mix");
        assert_eq!(fs::read(documents.join("Yuri's Revenge/Music/score.opus")).unwrap(), b"opus");
        assert_eq!(fs::read(documents.join("Mods/VERA HD/hd_art/gi.webp")).unwrap(), b"RIFFwebp");
        assert!(!documents.join("Mods/VERA HD/.DS_Store").exists());
        assert!(!documents.join("__MACOSX").exists());
        // Only the two folders and Mods: no staging folder stays.
        let mut names: Vec<_> = fs::read_dir(&documents)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        names.sort();
        assert_eq!(names, ["Mods", "Yuri's Revenge"]);
    }

    #[test]
    fn a_game_zip_and_the_hd_pack_install_together() {
        let fixture = Fixture::new();
        let (game, hd): (Vec<_>, Vec<_>) = pack()
            .into_iter()
            .partition(|(name, ..)| name.starts_with("Yuri's Revenge"));
        let game_zip = fixture.zip(&game);
        let game_zip = {
            let moved = fixture.0.path().join("game.zip");
            fs::rename(&game_zip, &moved).unwrap();
            moved
        };
        let hd_zip = fixture.zip(&hd);
        let stop = AtomicBool::new(false);
        let mut last = (0, 0);
        let installed = install_all(
            &[&hd_zip, &game_zip],
            &fixture.documents(),
            &stop,
            &|_| Ok(u64::MAX),
            &mut |done, all| last = (done, all),
        )
        .unwrap();
        let documents = fixture.documents();
        assert_eq!(installed.game, documents.join("Yuri's Revenge"));
        assert_eq!(installed.hd, Some(documents.join("Mods/VERA HD")));
        assert_eq!(fs::read(documents.join("Yuri's Revenge/RA2.MIX")).unwrap(), b"main mix");
        assert_eq!(fs::read(documents.join("Mods/VERA HD/hd_art/gi.webp")).unwrap(), b"RIFFwebp");
        let total: u64 = [32, 8, 3, 4, 14, 8].iter().sum();
        assert_eq!(last, (total, total));
    }

    #[test]
    fn the_hd_pack_alone_is_not_a_pack() {
        let fixture = Fixture::new();
        let hd: Vec<_> = pack().into_iter().filter(|(name, ..)| name.starts_with("VERA HD")).collect();
        let zip = fixture.zip(&hd);
        assert!(matches!(fixture.install(&zip, u64::MAX), Err(PackError::NotAPack)));
    }

    #[test]
    fn a_game_folder_named_mods_is_not_a_pack() {
        let fixture = Fixture::new();
        let documents = fixture.documents();
        fs::create_dir_all(documents.join("Mods/Other")).unwrap();
        let zip = fixture.zip(&[
            ("Mods/ra2md.mix", b"expand", D, false),
            ("Mods/ra2.mix", b"main", D, false),
        ]);
        assert!(matches!(fixture.install(&zip, u64::MAX), Err(PackError::NotAPack)));
        assert!(documents.join("Mods/Other").is_dir(), "the mods folder stays");
    }

    #[test]
    fn progress_counts_up_to_the_unpacked_bytes() {
        let fixture = Fixture::new();
        let zip = fixture.zip(&pack());
        // The game's and HD mod's file bytes, without the skipped metadata.
        let total: u64 = [32, 8, 3, 4, 14, 8].iter().sum();
        let mut seen = Vec::new();
        let stop = AtomicBool::new(false);
        install(&zip, &fixture.documents(), &stop, &|_| Ok(u64::MAX), &mut |done, all| {
            seen.push((done, all))
        })
        .unwrap();
        assert_eq!(seen.first(), Some(&(0, total)));
        assert_eq!(seen.last(), Some(&(total, total)));
    }

    #[test]
    fn too_little_space_refuses_before_writing() {
        let fixture = Fixture::new();
        let zip = fixture.zip(&pack());
        let needed = 69 + SPARE_BYTES;
        match fixture.install(&zip, needed - 1) {
            Err(PackError::NoSpace { needed: n, free }) => assert_eq!((n, free), (needed, needed - 1)),
            other => panic!("expected NoSpace, got {other:?}"),
        }
        assert_eq!(fs::read_dir(fixture.documents()).unwrap().count(), 0);
        assert!(fixture.install(&zip, needed).is_ok());
    }

    #[test]
    fn a_new_pack_replaces_the_old_installation() {
        let fixture = Fixture::new();
        let documents = fixture.documents();
        fs::create_dir_all(documents.join("Yuri's Revenge")).unwrap();
        fs::write(documents.join("Yuri's Revenge/stale.mix"), b"old").unwrap();
        fs::create_dir_all(documents.join("Mods/VERA HD")).unwrap();
        fs::write(documents.join("Mods/VERA HD/old.png"), b"old").unwrap();
        fs::create_dir_all(documents.join(".ra2-pack-killed")).unwrap();
        let zip = fixture.zip(&pack());
        fixture.install(&zip, u64::MAX).unwrap();
        assert!(!documents.join("Yuri's Revenge/stale.mix").exists());
        assert!(!documents.join("Mods/VERA HD/old.png").exists());
        assert!(documents.join("Mods/VERA HD/mod.ini").is_file());
        assert!(!documents.join(".ra2-pack-killed").exists());
    }

    #[test]
    fn a_cancelled_import_leaves_the_old_installation() {
        let fixture = Fixture::new();
        let documents = fixture.documents();
        fs::create_dir_all(documents.join("Yuri's Revenge")).unwrap();
        fs::write(documents.join("Yuri's Revenge/ra2.mix"), b"old").unwrap();
        let zip = fixture.zip(&pack());
        let stop = AtomicBool::new(false);
        let result = install(&zip, &documents, &stop, &|_| Ok(u64::MAX), &mut |done, _| {
            if done > 0 {
                stop.store(true, Ordering::Relaxed);
            }
        });
        assert!(matches!(result, Err(PackError::Cancelled)), "{result:?}");
        assert_eq!(fs::read(documents.join("Yuri's Revenge/ra2.mix")).unwrap(), b"old");
        assert!(!documents.join("Mods").exists());
        assert_eq!(fs::read_dir(&documents).unwrap().count(), 1);
    }

    #[test]
    fn a_zip_without_the_game_or_with_an_escaping_path_is_refused() {
        let fixture = Fixture::new();
        let hd_only = fixture.zip(&[("VERA HD/mod.ini", b"x", D, false)]);
        assert!(matches!(fixture.install(&hd_only, u64::MAX), Err(PackError::NotAPack)));
        let escaping = fixture.zip(&[
            ("Yuri's Revenge/ra2md.mix", b"x", D, false),
            ("Yuri's Revenge/ra2.mix", b"x", D, false),
            ("Yuri's Revenge/../../evil", b"x", D, false),
        ]);
        assert!(matches!(fixture.install(&escaping, u64::MAX), Err(PackError::Damaged(_))));
        assert_eq!(fs::read_dir(fixture.documents()).unwrap().count(), 0);
    }

    #[test]
    fn a_config_that_names_a_game_folder_names_the_new_one() {
        let fixture = Fixture::new();
        let documents = fixture.documents();
        fs::write(documents.join("config.toml"), "[paths]\nra2_dir = \"/old\"\n").unwrap();
        let zip = fixture.zip(&pack());
        fixture.install(&zip, u64::MAX).unwrap();
        let config =
            crate::util::config::GameConfig::load_in(&documents, Path::new("/unnamed")).unwrap();
        assert_eq!(config.paths.ra2_dir, documents.join("Yuri's Revenge"));
    }

    /// A ZIP64 central directory: more entries than a plain ZIP can count.
    #[test]
    fn a_zip64_pack_of_many_entries_installs() {
        let fixture = Fixture::new();
        let names: Vec<String> = (0..70_000).map(|i| format!("VERA HD/hd_art/{i}.webp")).collect();
        let mut entries = pack();
        entries.extend(names.iter().map(|name| (name.as_str(), &b""[..], S, false)));
        let zip = fixture.zip(&entries);
        let bytes = fs::read(&zip).unwrap();
        // The ZIP64 end record, and a ZIP64 extra field in a local header.
        assert!(bytes.windows(4).any(|w| w == [0x50, 0x4b, 0x06, 0x06]));
        assert!(bytes.windows(4).any(|w| w == [0x01, 0x00, 0x10, 0x00]));
        fixture.install(&zip, u64::MAX).unwrap();
        assert!(fixture.documents().join("Mods/VERA HD/hd_art/69999.webp").is_file());
    }
}
