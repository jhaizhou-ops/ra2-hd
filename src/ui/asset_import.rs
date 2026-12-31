//! The import dialog shown when the game installation is missing.
//!
//! This is the one dialog that has to draw without retail art — the situation
//! it exists for — so it owns no shell artwork at all. It carries the words, the
//! step it is on and the button labels; `app::frontend::status_screen` renders
//! it in VERA's bundled fonts, the same card that already reports a missing
//! installation.
//!
//! The pickers themselves are the platform's business: Android has to reach
//! `ACTION_OPEN_DOCUMENT_TREE` for a folder and `ACTION_OPEN_DOCUMENT` for a ZIP
//! through JNI, the desktop builds already have a native chooser. [`choose`] is
//! the seam; until a platform fills it in, the dialog explains and the button
//! reports that picking is unavailable.
//!
//! Its words come from VERA's language files (`crate::i18n`): the dialog shows
//! before the game's string table can load.

/// Whether this launch offers the import wizard.
///
/// Android and iOS always; the macOS app once its pickers are installed
/// (`app::mac_pack_import`, on a launch from the app bundle). Other desktop
/// launches keep the startup card exactly as it was before this dialog existed
/// — a single Quit — because VERA.INI or their folder points them at the
/// game. Every gate on this dialog (the card's button, the body swap) uses
/// this, so the desktop card cannot drift one branch at a time.
pub fn available() -> bool {
    cfg!(any(target_os = "android", target_os = "ios", target_env = "ohos"))
        || (cfg!(target_os = "macos") && crate::util::folder_picker::installed())
}

/// Whether the dialog offers a folder as well as a ZIP. iOS takes the
/// downloaded resource pack only: its Files app hands out a ZIP readily, and
/// the pack is what players download. The macOS app offers the ZIP first and
/// an installed game's folder after it.
/// HarmonyOS phones and tablets take the ZIP only, as iOS; its PC offers
/// both through the macOS card ([`mac_app`]).
pub const FOLDER_PICK: bool = cfg!(any(target_os = "android", target_os = "macos"));

/// The macOS app's card: the ZIP is the first button, its explanation says
/// Finder and Click, the finished import restarts the game itself, and no
/// path is shown, since the app's data folder carries the engine's name.
/// A HarmonyOS 2-in-1 / PC shows the same card: it plays as the macOS app
/// ([`set_desktop_app`]).
pub fn mac_app() -> bool {
    cfg!(target_os = "macos") || DESKTOP_APP.load(std::sync::atomic::Ordering::Relaxed)
}

/// Set by a HarmonyOS 2-in-1 / PC at start: it shows the macOS app's card.
static DESKTOP_APP: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// A platform whose desktop build plays as the macOS app (HarmonyOS PC).
pub fn set_desktop_app(desktop: bool) {
    DESKTOP_APP.store(desktop, std::sync::atomic::Ordering::Relaxed);
}

/// Where the import flow stands.
#[derive(Debug, Default, PartialEq, Eq)]
pub enum ImportStep {
    /// The card is not showing the import dialog.
    #[default]
    Closed,
    /// Explaining what to pick, before the player picks a folder or a ZIP.
    Choose,
    /// Copying the installation into the app's own folder.
    Copying { done: u64, total: Option<u64> },
    /// Waiting for the copying worker to stop and remove its partial files.
    Cancelling,
    /// Copied; the engine needs a restart to read the new folder.
    Done,
    /// The last attempt failed; the reason is what the card shows.
    Failed(String),
}

/// The import dialog's state.
#[derive(Debug, Default)]
pub struct AssetImport {
    step: ImportStep,
}

impl AssetImport {
    pub fn step(&self) -> &ImportStep {
        &self.step
    }

    /// Draw and take input for the dialog rather than the plain error card.
    pub fn is_open(&self) -> bool {
        self.step != ImportStep::Closed
    }

    /// The player asked to import: switch to explaining what to pick.
    pub fn open(&mut self) {
        if self.step == ImportStep::Closed {
            self.step = ImportStep::Choose;
        }
    }

    /// Back to the plain card, leaving the error text underneath untouched.
    pub fn close(&mut self) {
        self.step = ImportStep::Closed;
    }

    /// The platform handed a copy job its size (unknown for some sources,
    /// where `content://` reports no length).
    pub fn start_copy(&mut self, total: Option<u64>) {
        self.step = ImportStep::Copying { done: 0, total };
    }

    pub fn cancel_copy(&mut self) {
        self.step = ImportStep::Cancelling;
    }

    /// Bytes copied so far, so the card can show how far along it is.
    pub fn advance_copy(&mut self, done: u64) {
        if let ImportStep::Copying { total, .. } = self.step {
            self.step = ImportStep::Copying { done, total };
        }
    }

    /// The copy finished; the engine needs a restart to read the new folder.
    pub fn finish_copy(&mut self) {
        self.step = ImportStep::Done;
    }

    /// The copy's directory named its total size.
    pub fn size_copy(&mut self, total: u64) {
        if let ImportStep::Copying { done, .. } = self.step {
            self.step = ImportStep::Copying {
                done,
                total: Some(total),
            };
        }
    }

    pub fn fail(&mut self, why: impl Into<String>) {
        self.step = ImportStep::Failed(why.into());
    }

    /// The device lacks the room: say how much the import needs and how much
    /// is free, in GB with one decimal: 10^9 bytes, the unit a phone's storage
    /// page uses.
    pub fn fail_for_space(&mut self, needed: u64, free: u64) {
        let gb = |bytes: u64| format!("{:.1}", bytes as f64 / 1e9);
        self.fail(crate::i18n::tr_fill(
            "VERA:ImportNoSpace",
            &[("needed", &gb(needed)), ("free", &gb(free))],
        ));
    }

    pub fn title(&self) -> String {
        crate::i18n::tr("VERA:ImportGameFiles")
    }

    /// The card's body: what is missing, what to pick, and the current step.
    pub fn body(&self, game_files: &str, config: &str) -> String {
        use crate::i18n::{tr, tr_fill};
        const MB: u64 = 1024 * 1024;
        let step = match &self.step {
            ImportStep::Done if mac_app() => return tr("VERA:ImportCopiedMac"),
            ImportStep::Done => return tr("VERA:ImportCopied"),
            ImportStep::Closed | ImportStep::Choose => None,
            ImportStep::Copying {
                done,
                total: Some(total),
            } => Some(tr_fill(
                "VERA:ImportCopyingOf",
                &[("done", &(done / MB)), ("total", &(total / MB))],
            )),
            ImportStep::Copying { done, total: None } => {
                Some(tr_fill("VERA:ImportCopying", &[("done", &(done / MB))]))
            }
            ImportStep::Cancelling => Some(tr("VERA:ImportCancelling")),
            ImportStep::Failed(why) => Some(tr_fill("VERA:ImportFailed", &[("reason", why)])),
        };
        let mut text = tr(if mac_app() {
            "VERA:ImportExplainMac"
        } else if FOLDER_PICK {
            "VERA:ImportExplain"
        } else {
            "VERA:ImportExplainZip"
        });
        text.push_str("\n\n");
        if let Some(step) = step {
            text.push_str(&step);
            text.push_str("\n\n");
        }
        if mac_app() {
            return text.trim_end().to_owned();
        }
        text.push_str(&tr_fill("VERA:ImportGameFilesAt", &[("path", &game_files)]));
        if !config.is_empty() {
            text.push('\n');
            text.push_str(&tr_fill("VERA:ImportConfigAt", &[("path", &config)]));
        }
        text
    }

    /// The card's Cancel button. Cancellation keeps the dialog busy until the
    /// platform confirms that copying has stopped.
    pub fn press_right(&mut self) -> ButtonPress {
        match self.step {
            ImportStep::Choose | ImportStep::Failed(_) => self.close(),
            ImportStep::Copying { .. } => {
                self.cancel_copy();
                return ButtonPress::CancelCopy;
            }
            _ => {}
        }
        ButtonPress::Ignored
    }
}

/// What the pressed button asks the caller to do.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ButtonPress {
    CancelCopy,
    /// Handled inside the dialog.
    Ignored,
}

/// Ask the platform for the retail installation: its folder, or a ZIP of it.
///
/// `false` means this build has no such picker; `true` means the picker opened
/// and the platform will deliver the choice through `folder_picker` later.
pub fn choose(pick: crate::util::folder_picker::Pick) -> bool {
    if !crate::util::folder_picker::request(pick) {
        log::info!("asset import: this build has no {pick:?} picker wired yet");
        return false;
    }
    true
}

#[cfg(all(test, tests_ui))]
mod tests {
    use super::*;

    #[test]
    fn opening_moves_from_the_plain_card_to_the_explanation() {
        let mut dialog = AssetImport::default();
        assert!(!dialog.is_open());
        dialog.open();
        assert!(dialog.is_open());
        assert_eq!(dialog.step(), &ImportStep::Choose);
    }

    #[test]
    fn cancelling_returns_to_the_plain_card() {
        let mut dialog = AssetImport::default();
        dialog.open();
        dialog.press_right();
        assert!(!dialog.is_open());
    }

    #[test]
    fn a_copy_without_a_known_size_still_reports_progress_lines() {
        let mut dialog = AssetImport::default();
        dialog.open();
        dialog.start_copy(None);
        dialog.advance_copy(8 * 1024 * 1024);
        assert!(dialog.body("", "").contains("Copying: 8 MB."));
    }

    /// The macOS app's card names no path: its data folder,
    /// `~/Library/Application Support/VERA20k`, carries the engine's name.
    #[cfg(target_os = "macos")]
    #[test]
    fn the_mac_card_names_no_path_at_any_step() {
        let game = "/Users/p/Library/Application Support/VERA20k/Yuri's Revenge";
        let config = "/Users/p/Library/Application Support/VERA20k/VERA.INI";
        let mut dialog = AssetImport::default();
        dialog.open();
        assert!(dialog.body(game, config).contains("RA2-HD.zip"));
        dialog.start_copy(Some(100 << 20));
        dialog.advance_copy(50 << 20);
        assert!(dialog.body(game, config).contains("50 of 100 MB"));
        dialog.finish_copy();
        for body in [dialog.body(game, config)] {
            assert!(!body.contains("VERA20k"), "{body}");
            assert!(body.contains("Restart"), "{body}");
        }
    }

    #[test]
    fn a_failure_reports_its_reason() {
        let mut dialog = AssetImport::default();
        dialog.open();
        dialog.start_copy(Some(10));
        dialog.fail("not enough space");
        assert!(dialog.body("", "").contains("Failed: not enough space"));
    }

    #[test]
    fn cancelling_cannot_start_another_copy_before_the_worker_finishes() {
        let mut dialog = AssetImport::default();
        dialog.start_copy(None);
        assert_eq!(dialog.press_right(), ButtonPress::CancelCopy);
        dialog.open();
        dialog.advance_copy(16);
        assert_eq!(dialog.step(), &ImportStep::Cancelling);
        dialog.close(); // The platform's Cancelled completion event.
        dialog.open();
        assert_eq!(dialog.step(), &ImportStep::Choose);
    }
}
