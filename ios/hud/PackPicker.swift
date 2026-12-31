import UIKit
import UniformTypeIdentifiers

// The resource pack's import (src/ios_pack_import.rs): the system document
// picker for RA2-HD.zip, and the free space the device reports for it.
//
// The picker copies the ZIP into the app's own tmp folder (`asCopy: true`)
// and the copy goes once it is unpacked. Opened in place instead, it picks
// nothing in an app signed with the player's own Apple ID (Sideloadly and the
// like): a tap on the file does nothing.

@MainActor private var packPicker: PackPicker?

/// Shows the document picker for one ZIP. False when there is no view
/// controller to present it from.
@_cdecl("vera_ios_pick_pack")
public func veraIosPickPack() -> Bool {
    MainActor.assumeIsolated {
        guard let presenter = topViewController() else { return false }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.zip], asCopy: true)
        let delegate = PackPicker()
        packPicker = delegate
        picker.delegate = delegate
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
        return true
    }
}

/// The bytes the volume holding `path` can take for something the player
/// asked for: iOS frees purgeable caches for it, which `statvfs` does not
/// count. -1 when the system does not say.
@_cdecl("vera_ios_free_bytes")
public func veraIosFreeBytes(_ path: UnsafePointer<CChar>?) -> Int64 {
    guard let path else { return -1 }
    let url = URL(fileURLWithPath: String(cString: path), isDirectory: true)
    guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
          let bytes = values.volumeAvailableCapacityForImportantUsage
    else { return -1 }
    return bytes
}

@MainActor private func topViewController() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
    guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return nil }
    while let presented = top.presentedViewController { top = presented }
    return top
}

@MainActor private final class PackPicker: NSObject, UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        packPicker = nil
        guard let url = urls.first else { return }
        vera_pack_started()
        // A player who switches apps mid-import keeps it running for the time
        // iOS grants a finishing task, instead of being suspended at once.
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask(withName: "Import RA2-HD.zip") {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        // The unpacking takes minutes; the card shows its progress meanwhile.
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                DispatchQueue.main.async {
                    if background != .invalid {
                        UIApplication.shared.endBackgroundTask(background)
                        background = .invalid
                    }
                }
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // The picker's copy is the app's own; it would hold several GB.
            defer { try? FileManager.default.removeItem(at: url) }
            // A coordinated read makes a file provider (iCloud Drive) bring the
            // whole file down before the first byte is read.
            var failure: NSError?
            var read = false
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { local in
                read = true
                local.withUnsafeFileSystemRepresentation { path in
                    if let path { vera_pack_install(path) } else { vera_pack_failed("cannot read that ZIP") }
                }
            }
            if !read { vera_pack_failed(failure?.localizedDescription ?? "cannot read that ZIP") }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        packPicker = nil
    }
}
