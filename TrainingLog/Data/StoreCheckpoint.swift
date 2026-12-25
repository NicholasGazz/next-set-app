import Foundation

/// Runs before the first container opens. SQLite and external binary storage must be
/// copied together while the store has no writer. Each schema gets its own checkpoint.
enum StoreCheckpoint {
    static let schema = "v9"
    /// The pre-upgrade copy holds every progress photo, so it is removed once the new
    /// version has opened this many times over this many days, or after `maximumDays`.
    static let keepOpens = 5
    static let keepDays = 7.0
    static let maximumDays = 30.0
    private static let fm = FileManager.default

    static func directory(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent)-upgrade-\(schema)")
    }

    /// True until this schema has opened once and its set table and summaries have been built.
    static func isFirstOpen(_ url: URL) -> Bool {
        !fm.fileExists(atPath: directory(for: url).appendingPathComponent("opened").path)
    }

    private static func members(_ url: URL) -> [String] {
        let name = url.lastPathComponent
        let stem = url.deletingPathExtension().lastPathComponent
        return Array(Set([name, name + "-wal", name + "-shm", name + "-journal",
                          "." + stem + "_SUPPORT", "." + name + "_SUPPORT"]))
    }

    private static func snapshot(_ url: URL, to destination: URL) throws {
        let parent = url.deletingLastPathComponent()
        let stage = parent.appendingPathComponent(".checkpoint-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        guard fm.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        for name in members(url) {
            let file = parent.appendingPathComponent(name)
            if fm.fileExists(atPath: file.path) {
                try fm.copyItem(at: file, to: stage.appendingPathComponent(name))
            }
        }
        try fm.moveItem(at: stage, to: destination)
    }

    static func prepare(_ url: URL) throws {
        let folder = directory(for: url)
        let pending = folder.appendingPathComponent("restoring")
        if fm.fileExists(atPath: pending.path) { try finishRestore(url) }
        guard fm.fileExists(atPath: url.path),
              !fm.fileExists(atPath: folder.appendingPathComponent("opened").path),
              !fm.fileExists(atPath: folder.appendingPathComponent("original").path) else { return }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try snapshot(url, to: folder.appendingPathComponent("original"))
    }

    static func markOpened(_ url: URL) throws {
        let folder = directory(for: url)
        let marker = folder.appendingPathComponent("opened")
        guard !fm.fileExists(atPath: marker.path) else { return }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: marker, options: .atomic)
    }

    private static func rebuildMarker(_ url: URL) -> URL {
        directory(for: url).appendingPathComponent("rebuilding")
    }

    /// True if the app closed while the history index was being rebuilt.
    static func isRebuilding(_ url: URL) -> Bool {
        fm.fileExists(atPath: rebuildMarker(url).path)
    }

    static func markRebuilding(_ url: URL) throws {
        try fm.createDirectory(at: directory(for: url), withIntermediateDirectories: true)
        try Data().write(to: rebuildMarker(url), options: .atomic)
    }

    static func finishRebuilding(_ url: URL) throws {
        if isRebuilding(url) { try fm.removeItem(at: rebuildMarker(url)) }
    }

    private struct OpenRecord: Codable {
        var first: Date
        var count: Int
    }

    /// Called after each successful open. Removes copies that are no longer needed.
    static func recordOpen(_ url: URL, now: Date = .now) throws {
        try removeOtherVersions(url)
        let folder = directory(for: url)
        guard fm.fileExists(atPath: folder.path) else { return }
        let log = folder.appendingPathComponent("opens.json")
        var record = (try? JSONDecoder().decode(OpenRecord.self, from: Data(contentsOf: log)))
            ?? OpenRecord(first: now, count: 0)
        record.count += 1
        try JSONEncoder().encode(record).write(to: log, options: .atomic)
        let days = now.timeIntervalSince(record.first) / 86_400
        if (record.count >= keepOpens && days >= keepDays) || days >= maximumDays {
            for name in try fm.contentsOfDirectory(atPath: folder.path)
            where name == "original" || name.hasPrefix("before-recovery-") {
                try fm.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    /// Checkpoints left behind by earlier schema versions.
    private static func removeOtherVersions(_ url: URL) throws {
        let parent = url.deletingLastPathComponent()
        let prefix = ".\(url.lastPathComponent)-upgrade-"
        let current = directory(for: url).lastPathComponent
        for name in try fm.contentsOfDirectory(atPath: parent.path) where name.hasPrefix(prefix) && name != current {
            try fm.removeItem(at: parent.appendingPathComponent(name))
        }
    }

    static func restore(_ url: URL) throws {
        let folder = directory(for: url)
        let original = folder.appendingPathComponent("original")
        guard fm.fileExists(atPath: original.appendingPathComponent(url.lastPathComponent).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        if fm.fileExists(atPath: url.path) {
            try snapshot(url, to: folder.appendingPathComponent("before-recovery-" + UUID().uuidString))
        }
        try Data().write(to: folder.appendingPathComponent("restoring"), options: .atomic)
        try finishRestore(url)
    }

    private static func finishRestore(_ url: URL) throws {
        let folder = directory(for: url)
        let original = folder.appendingPathComponent("original")
        guard fm.fileExists(atPath: original.appendingPathComponent(url.lastPathComponent).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        for name in members(url) {
            let target = url.deletingLastPathComponent().appendingPathComponent(name)
            let source = original.appendingPathComponent(name)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            if fm.fileExists(atPath: source.path) { try fm.copyItem(at: source, to: target) }
        }
        let marker = folder.appendingPathComponent("opened")
        if fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
        // The upgrade starts again, so the clean-up count does too.
        let log = folder.appendingPathComponent("opens.json")
        if fm.fileExists(atPath: log.path) { try fm.removeItem(at: log) }
        try finishRebuilding(url)
        try fm.removeItem(at: folder.appendingPathComponent("restoring"))
    }
}
