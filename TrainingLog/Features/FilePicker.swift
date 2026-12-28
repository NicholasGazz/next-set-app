import UIKit
import UniformTypeIdentifiers

/// Opens the Files window directly with UIKit. On a real iPhone SwiftUI's `fileImporter` opened
/// the window, but tapping a file or Open did nothing and it never called back.
@MainActor final class FilePicker: NSObject {
    private static var current: FilePicker?
    private var continuation: CheckedContinuation<URL?, Never>?

    /// Backup files arrive as a copy inside the app, so opening them needs no lasting access to the
    /// original. Remove the copy with `discard` when it's finished with.
    static func file() async -> URL? { await choose([.json, .data], asCopy: true) }

    /// A folder can't be copied. The app gets access to the real one.
    static func folder() async -> URL? { await choose([.folder], asCopy: false) }

    nonisolated static func discard(_ url: URL) {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        guard url.resolvingSymlinksInPath().path.hasPrefix(temporary) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func choose(_ types: [UTType], asCopy: Bool) async -> URL? {
        guard current == nil, let presenter = topController() else { return nil }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: asCopy)
        let owner = FilePicker()
        current = owner
        defer { current = nil }
        picker.delegate = owner
        picker.presentationController?.delegate = owner
        #if DEBUG && targetEnvironment(simulator)
        if let folder = BackupFolder.testFolder { picker.directoryURL = folder }
        #endif
        let url = await withCheckedContinuation { continuation in
            owner.continuation = continuation
            presenter.present(picker, animated: true)
        }
        // An alert or sheet shown while the window is still closing can be lost.
        for _ in 0..<40 where picker.presentingViewController != nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return url
    }

    /// What is on the screen now, to open a window over.
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    private func finish(_ url: URL?) {
        continuation?.resume(returning: url)
        continuation = nil
    }
}

extension FilePicker: UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls.first) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(nil) }
}
