import SwiftUI
import UIKit

struct BackupExport: Identifiable {
    let url: URL
    var id: URL { url }
}

struct BackupFilePicker: UIViewControllerRepresentable {
    let url: URL
    let completion: (Bool) -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: (Bool) -> Void
        init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(!urls.isEmpty)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(false) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

enum BackupAge {
    static let key = "lastSuccessfulFullBackup"
    static func due(_ timestamp: Double, now: Date = .now) -> Bool {
        timestamp <= 0 || now.timeIntervalSince1970 - timestamp >= 7 * 86400
    }

    /// Whole calendar days since the last backup.
    static func days(_ timestamp: Double, now: Date = .now, calendar: Calendar = .current) -> Int {
        let then = calendar.startOfDay(for: Date(timeIntervalSince1970: timestamp))
        return max(0, calendar.dateComponents([.day], from: then, to: calendar.startOfDay(for: now)).day ?? 0)
    }

    static func ago(_ timestamp: Double, now: Date = .now) -> String {
        switch days(timestamp, now: now) {
        case 0: return "today"
        case 1: return "yesterday"
        case let days: return "\(days) days ago"
        }
    }
}
