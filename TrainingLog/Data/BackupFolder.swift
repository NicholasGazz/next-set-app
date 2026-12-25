import Foundation
import SwiftData

enum BackupFrequency: String, Codable, CaseIterable, Identifiable {
    case workout = "Each workout", daily = "Daily", weekly = "Weekly"
    var id: Self { self }
}

/// The stored settings for automatic backup.
enum BackupSetting {
    static let on = "nextSetAutoBackup"
    static let frequencyKey = "nextSetAutoBackupFrequency"
    static let photosKey = "nextSetAutoBackupPhotos"
    static let keepKey = "nextSetAutoBackupKeep"
    /// A bookmark to the chosen folder. It only works on this phone.
    static let folder = "nextSetBackupFolder"
    /// The backups Next Set made in that folder.
    static let saved = "nextSetBackupFiles"
    static let warningHidden = "homeBackupWarningHidden"
    /// Off hides every overdue backup warning.
    static let warnings = "nextSetBackupWarnings"
    static let keepChoices = [3, 5, 10, 20]

    static func frequency(_ defaults: UserDefaults) -> BackupFrequency {
        defaults.string(forKey: frequencyKey).flatMap(BackupFrequency.init(rawValue:)) ?? .workout
    }

    static func includesPhotos(_ defaults: UserDefaults) -> Bool { defaults.object(forKey: photosKey) as? Bool ?? true }

    static func keep(_ defaults: UserDefaults) -> Int { defaults.object(forKey: keepKey) as? Int ?? 5 }
}

/// What a check of a backup file found.
struct BackupReport: Hashable {
    enum Kind: String {
        case workouts = "Workouts", days = "Program days", weighIns = "Weigh-ins", photos = "Progress photos"
        case measurements = "Measurements", maxes = "Tested 1RMs", exercises = "Custom exercises"

        /// "1 weigh-in" or "2 weigh-ins". Every name is a plural that ends in s.
        func counted(_ count: Int) -> String {
            let first = rawValue.prefix(1).lowercased() + rawValue.dropFirst()
            let name = self == .maxes ? "tested 1RMs" : first
            return "\(count) \(count == 1 ? String(name.dropLast()) : name)"
        }
    }

    struct Row: Hashable, Identifiable {
        let kind: Kind
        let count: Int
        /// Records on this phone that aren't in the file.
        let missing: Int
        var id: Kind { kind }
    }

    let created: Date?
    let hasSettings: Bool
    let rows: [Row]

    var missing: Int { rows.reduce(0) { $0 + $1.missing } }

    func count(_ kind: Kind) -> Int { rows.first { $0.kind == kind }?.count ?? 0 }
}

/// A backup Next Set saved in the chosen folder.
struct SavedBackup: Codable, Equatable, Identifiable {
    let name: String
    let date: Date
    var bytes: Int?
    /// Nil for a file this installation didn't make.
    var workouts: Int?
    var checked = false
    var id: String { name }
}

/// Saves, lists and clears backups in a folder outside the app.
enum BackupFolder {
    enum Failure: LocalizedError {
        case unreachable, insideApp
        var errorDescription: String? {
            switch self {
            case .unreachable: return "Next Set can’t reach your backup folder. It may have been moved or deleted."
            case .insideApp: return "That folder is inside Next Set, so it would be deleted with the app. Choose another one, such as a folder in iCloud Drive."
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// Interface tests save here. It's in the app's own Files folder, so the Files window can show it.
    static var testFolder: URL? {
        guard let name = ProcessInfo.processInfo.environment["TRAINING_LOG_UI_TEST_BACKUP_FOLDER"],
              UUID(uuidString: name) != nil else { return nil }
        return URL.documentsDirectory.appendingPathComponent("backups-" + name)
    }
    #endif

    /// A workout counts as over once no set has been saved for this long.
    static let quietTime: TimeInterval = 15 * 60
    private static let prefix = "Next Set auto backup "
    private static let suffix = ".json"

    private static var stamp: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }

    static func name(for date: Date) -> String { prefix + stamp.string(from: date) + suffix }

    /// The date in an automatic backup's name. Nil for every other file.
    static func date(from name: String) -> Date? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        return stamp.date(from: String(name.dropFirst(prefix.count).dropLast(suffix.count)))
    }

    /// `last` is the time of the last full backup of any kind, or 0.
    static func due(_ frequency: BackupFrequency, last: Double, lastFinished: Date?, now: Date = .now,
                    calendar: Calendar = .current) -> Bool {
        guard last > 0 else { return true }
        let date = Date(timeIntervalSince1970: last)
        switch frequency {
        case .workout:
            if BackupAge.due(last, now: now) { return true }
            guard let lastFinished else { return false }
            return lastFinished > date && now.timeIntervalSince(lastFinished) >= quietTime
        case .daily: return calendar.startOfDay(for: date) < calendar.startOfDay(for: now)
        case .weekly: return BackupAge.due(last, now: now)
        }
    }

    /// Runs `work` with access to a folder the user chose.
    static func access<T>(_ folder: URL, _ work: () throws -> T) throws -> T {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        var isFolder: ObjCBool = false
        // A bookmark follows a deleted folder into the bin.
        guard !folder.pathComponents.contains(".Trash"),
              FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue
        else { throw Failure.unreachable }
        return try work()
    }

    /// Makes a backup, copies it to the folder and reads the copy back in full. Only then are older
    /// ones removed. Returns every backup this installation made that is still there, newest first.
    static func save(from container: ModelContainer, to folder: URL, includePhotos: Bool, keep: Int,
                     saved: [SavedBackup], now: Date = .now) throws -> [SavedBackup] {
        try access(folder) {
            let work = try BackupArchive.workspace()
            defer { try? FileManager.default.removeItem(at: work) }
            let file = try BackupArchive.export(from: container, into: work, passphrase: nil, includePhotos: includePhotos)
            let target = folder.appendingPathComponent(name(for: now))
            try coordinate(writing: target, options: .forReplacing) { try FileManager.default.copyItem(at: file, to: $0) }
            let report: BackupReport
            do {
                report = try BackupArchive.inspect(target, against: container, directory: work)
            } catch {
                try? remove(target)
                throw error
            }
            let size = try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int
            let new = SavedBackup(name: target.lastPathComponent, date: now, bytes: size,
                                  workouts: report.count(.workouts), checked: true)
            let present = Set(try names(in: folder))
            let all = [new] + saved.filter { present.contains($0.name) && $0.name != new.name }
            let old = expired(all, keep: keep)
            for item in old { try? remove(folder.appendingPathComponent(item.name)) }
            let left = Set(try names(in: folder))
            return all.filter { left.contains($0.name) }.sorted { $0.date > $1.date }
        }
    }

    /// The backups to remove: all but the newest few. The one with the most workouts always stays,
    /// so an app that has lost records can't push out the last good copy.
    static func expired(_ backups: [SavedBackup], keep: Int) -> [SavedBackup] {
        let ordered = backups.sorted { $0.date > $1.date }
        let most = ordered.compactMap(\.workouts).max()
        let fullest = ordered.first { $0.workouts == most }
        return ordered.dropFirst(max(1, keep)).filter { $0.name != fullest?.name }
    }

    /// Automatic backups in the folder, newest first. Ones made before the app was reinstalled are
    /// listed too, but never removed.
    static func list(_ folder: URL, saved: [SavedBackup]) throws -> [SavedBackup] {
        try access(folder) {
            let known = Dictionary(saved.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            return try names(in: folder).compactMap { name in
                if let backup = known[name] { return backup }
                guard let made = date(from: name) else { return nil }
                let path = folder.appendingPathComponent(name).path
                return SavedBackup(name: name, date: made,
                                   bytes: (try? FileManager.default.attributesOfItem(atPath: path)[.size]) as? Int)
            }.sorted { $0.date > $1.date }
        }
    }

    /// Reads a file that may still need to download from iCloud Drive.
    static func check(_ url: URL, against container: ModelContainer, passphrase: String?) throws -> BackupReport {
        let work = try BackupArchive.workspace()
        defer { try? FileManager.default.removeItem(at: work) }
        return try coordinate(reading: url) {
            try BackupArchive.inspect($0, against: container, passphrase: passphrase, directory: work)
        }
    }

    /// File names, including those iCloud Drive has moved off the phone, shown as ".name.icloud".
    private static func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).map { name in
            name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(7)) : name
        }
    }

    private static func remove(_ url: URL) throws {
        try coordinate(writing: url, options: .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }

    static func coordinate<T>(reading url: URL, _ work: (URL) throws -> T) throws -> T {
        var problem: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { ready in
            result = Result { try work(ready) }
        }
        if let problem { throw problem }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private static func coordinate(writing url: URL, options: NSFileCoordinator.WritingOptions,
                                   _ work: (URL) throws -> Void) throws {
        var problem: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &problem) { ready in
            result = Result { try work(ready) }
        }
        if let problem { throw problem }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
    }
}
