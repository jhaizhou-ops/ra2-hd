//! Progress and outcome of an asset import, from the copying thread to the UI.
//!
//! The copy runs on the platform's own thread (only it can read a Storage Access
//! Framework tree or ZIP), while the dialog lives in the event loop. This is the
//! one hand-off between them: the platform posts events, the card drains them on
//! the frame it draws.
//!
//! ## Dependency rules
//! - Part of util/: no dependencies on game modules.

use std::collections::VecDeque;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};

/// One thing the import did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ImportEvent {
    /// The copy started; its total size is not known up front for a SAF tree or
    /// a ZIP stream.
    Started,
    /// The bytes the copy writes in all, once a ZIP's directory has said so.
    Sized(u64),
    /// Bytes copied so far.
    Progress(u64),
    /// The copy is complete and VERA.INI selects it for the next launch.
    Done,
    /// The copy stopped, with what to tell the player.
    Failed(String),
    /// The device lacks the room: the copy needs `needed` bytes and `free`
    /// are left. The card words it in the player's language.
    NoSpace { needed: u64, free: u64 },
    /// Cancellation finished and the temporary copy was removed.
    Cancelled,
}

/// Whether a copy started and has not ended.
static RUNNING: AtomicBool = AtomicBool::new(false);

static EVENTS: Mutex<VecDeque<ImportEvent>> = Mutex::new(VecDeque::new());

/// Post an event from the copying thread.
pub fn note(event: ImportEvent) {
    match event {
        ImportEvent::Started => RUNNING.store(true, Ordering::Release),
        ImportEvent::Sized(_) | ImportEvent::Progress(_) => {}
        ImportEvent::Done
        | ImportEvent::Failed(_)
        | ImportEvent::NoSpace { .. }
        | ImportEvent::Cancelled => RUNNING.store(false, Ordering::Release),
    }
    if let Ok(mut queue) = EVENTS.lock() {
        queue.push_back(event);
    }
}

/// Whether a copy is under way.
pub fn running() -> bool {
    RUNNING.load(Ordering::Acquire)
}

/// Take every event posted since the last call.
pub fn drain() -> Vec<ImportEvent> {
    EVENTS
        .lock()
        .map(|mut queue| queue.drain(..).collect())
        .unwrap_or_default()
}

#[cfg(all(test, tests_util))]
mod tests {
    use super::{ImportEvent, drain, note, running};

    #[test]
    fn a_copy_runs_from_its_start_to_whichever_end() {
        assert!(!running());
        for end in [
            ImportEvent::Done,
            ImportEvent::Failed(String::new()),
            ImportEvent::NoSpace { needed: 2, free: 1 },
            ImportEvent::Cancelled,
        ] {
            note(ImportEvent::Started);
            note(ImportEvent::Sized(8));
            note(ImportEvent::Progress(4));
            assert!(running());
            note(end);
            assert!(!running());
        }
        assert_eq!(drain().len(), 16);
    }
}
