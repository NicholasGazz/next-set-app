import SwiftData
import SwiftUI
import UIKit

/// Runs automatic backups while Next Set is open, and holds their state for Home and Settings.
@MainActor @Observable final class BackupService {
    static let shared = BackupService()

    private(set) var running = false
    private(set) var folderName: String?
    private(set) var files: [SavedBackup] = []
    /// Why the last backup failed, until one works.
    private(set) var problem: String?

    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var extraTime = UIBackgroundTaskIdentifier.invalid
    private let defaults = UserDefaults.standard

    private init() {
        folderName = (try? folder()).map(Self.describe)
    }

    var hasFolder: Bool { folderName != nil || defaults.data(forKey: BackupSetting.folder) != nil }

    private var saved: [SavedBackup] {
        get { defaults.data(forKey: BackupSetting.saved).flatMap { try? JSONDecoder().decode([SavedBackup].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: BackupSetting.saved) }
    }

    // MARK: Folder

    private func folder() throws -> URL {
        #if DEBUG && targetEnvironment(simulator)
        if let url = BackupFolder.testFolder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        #endif
        guard let bookmark = defaults.data(forKey: BackupSetting.folder) else { throw BackupFolder.Failure.unreachable }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale) else {
            throw BackupFolder.Failure.unreachable
        }
        if stale, let fresh = try? BackupFolder.access(url, { try url.bookmarkData() }) {
            defaults.set(fresh, forKey: BackupSetting.folder)
        }
        return url
    }

    /// Remembers a folder and turns automatic backup on.
    func use(_ url: URL) throws {
        let own = URL.homeDirectory.resolvingSymlinksInPath().path
        guard !url.resolvingSymlinksInPath().path.hasPrefix(own) else { throw BackupFolder.Failure.insideApp }
        let bookmark = try BackupFolder.access(url) { try url.bookmarkData() }
        defaults.set(bookmark, forKey: BackupSetting.folder)
        defaults.set(true, forKey: BackupSetting.on)
        folderName = Self.describe(url)
        problem = nil
        refresh()
        try? SavedCustomisation.save()
    }

    private static func describe(_ url: URL) -> String {
        let cloud = url.pathComponents.contains("com~apple~CloudDocs")
        if url.lastPathComponent == "com~apple~CloudDocs" { return "iCloud Drive" }
        return (cloud ? "iCloud Drive, " : "") + url.lastPathComponent
    }

    /// Reads the folder again for the list in Settings.
    func refresh() {
        guard hasFolder, !running else { return }
        do {
            let url = try folder()
            folderName = Self.describe(url)
            files = try BackupFolder.list(url, saved: saved)
        } catch {
            files = []
            problem = error.localizedDescription
        }
    }

    // MARK: Backing up

    /// Photos leave the app's lock when they go into a backup, so ask before the first one.
    /// Automatic backups then carry on without asking.
    func unlockPhotosIfNeeded() async -> Bool {
        guard defaults.bool(forKey: PhotoPrivacy.preference), BackupSetting.includesPhotos(defaults),
              !defaults.bool(forKey: BackupSetting.on) else { return true }
        return await PhotoPrivacy.authenticate(reason: "Include your progress photos in backups.")
    }

    func runIfDue(_ container: ModelContainer) async {
        guard defaults.bool(forKey: BackupSetting.on), hasFolder, !running else { return }
        if problem != nil, let lastAttempt, Date.now.timeIntervalSince(lastAttempt) < BackupFolder.quietTime { return }
        var newest = FetchDescriptor<IndexedSession>(sortBy: [SortDescriptor(\IndexedSession.finishedAt, order: .reverse)])
        newest.fetchLimit = 1
        let finished = (try? container.mainContext.fetch(newest))?.first?.finishedAt
        guard BackupFolder.due(BackupSetting.frequency(defaults), last: defaults.double(forKey: BackupAge.key),
                               lastFinished: finished) else { return }
        await backUp(container)
    }

    @discardableResult
    func backUp(_ container: ModelContainer) async -> Bool {
        guard !running else { return false }
        running = true
        let started = Date.now
        lastAttempt = started
        // Lets a backup that has started finish if the app is put away.
        extraTime = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endExtraTime() }
        }
        defer {
            running = false
            endExtraTime()
        }
        do {
            let url = try folder()
            let photos = BackupSetting.includesPhotos(defaults)
            let keep = BackupSetting.keep(defaults)
            let known = saved
            let result = try await Task.detached(priority: .utility) {
                let kept = try BackupFolder.save(from: container, to: url, includePhotos: photos, keep: keep,
                                                 saved: known, now: started)
                return (kept: kept, all: try BackupFolder.list(url, saved: kept))
            }.value
            saved = result.kept
            files = result.all
            defaults.set(started.timeIntervalSince1970, forKey: BackupAge.key)
            problem = nil
            try? SavedCustomisation.save()
            return true
        } catch let failure as BackupFolder.Failure {
            problem = failure.localizedDescription
        } catch {
            problem = "The last backup couldn’t be saved. \(error.localizedDescription)"
        }
        return false
    }

    private func endExtraTime() {
        guard extraTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(extraTime)
        extraTime = .invalid
    }

    // MARK: Checking

    /// Checks one of the listed backups, and remembers that it passed.
    func check(_ backup: SavedBackup, _ container: ModelContainer) async throws -> BackupReport {
        let url = try folder()
        let report = try await Task.detached(priority: .userInitiated) {
            try BackupFolder.access(url) {
                try BackupFolder.check(url.appendingPathComponent(backup.name), against: container, passphrase: nil)
            }
        }.value
        var known = saved
        if let index = known.firstIndex(where: { $0.name == backup.name }) {
            known[index].checked = true
            saved = known
        }
        if let index = files.firstIndex(where: { $0.name == backup.name }) { files[index].checked = true }
        return report
    }
}
