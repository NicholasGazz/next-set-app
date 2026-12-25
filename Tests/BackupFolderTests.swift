import XCTest
import SwiftData
import UIKit
import CryptoKit
@testable import TrainingLog

final class BackupFolderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    @MainActor private func makeStore(workouts: Int, photo: Bool = false) throws -> ModelContainer {
        let schema = TrainingStore.currentSchema
        let store = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        for session in try SyntheticHistory.sessions(workouts) { store.mainContext.insert(session) }
        store.mainContext.insert(WeighIn(kilograms: 80))
        if photo {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).jpegData(withCompressionQuality: 0.8) {
                UIColor.blue.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            }
            store.mainContext.insert(ProgressPhoto(pose: "Front", data: image, kilograms: nil))
        }
        try store.mainContext.save()
        return store
    }

    private var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    @MainActor func testBackupIsCheckedAndOnlyItsOwnOldFilesAreRemoved() throws {
        let store = try makeStore(workouts: 3, photo: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // Files from before a reinstall, or put there by the owner, are never removed.
        let earlier = BackupFolder.name(for: start.addingTimeInterval(-86_400))
        for name in [earlier, "Next Set backup.json", "Holiday.jpg"] {
            try Data("keep".utf8).write(to: folder.appendingPathComponent(name))
        }
        var saved: [SavedBackup] = []
        for index in 0..<5 {
            saved = try BackupFolder.save(from: store, to: folder, includePhotos: true, keep: 3, saved: saved,
                                          now: start.addingTimeInterval(Double(index) * 60))
        }
        XCTAssertEqual(saved.count, 3)
        XCTAssertEqual(saved.map(\.date), [4, 3, 2].map { start.addingTimeInterval($0 * 60) })
        XCTAssertTrue(saved.allSatisfy { $0.checked && $0.workouts == 3 && ($0.bytes ?? 0) > 0 })
        XCTAssertEqual(Set(names), Set(saved.map(\.name) + [earlier, "Next Set backup.json", "Holiday.jpg"]))
        let listed = try BackupFolder.list(folder, saved: saved)
        XCTAssertEqual(listed.map(\.name), saved.map(\.name) + [earlier])
        XCTAssertEqual(listed.last?.checked, false)

        let file = folder.appendingPathComponent(saved[0].name)
        let report = try BackupFolder.check(file, against: store, passphrase: nil)
        XCTAssertEqual(report.count(.workouts), 3)
        XCTAssertEqual(report.count(.weighIns), 1)
        XCTAssertEqual(report.count(.photos), 1)
        XCTAssertEqual(report.missing, 0)
        XCTAssertTrue(report.hasSettings)
        XCTAssertNotNil(report.created)
    }

    func testTheFullestBackupIsNeverRemoved() {
        func backup(_ day: Int, _ workouts: Int?) -> SavedBackup {
            SavedBackup(name: "\(day)", date: Date(timeIntervalSince1970: Double(day) * 86_400), bytes: 1, workouts: workouts, checked: true)
        }
        // An app that lost its records would otherwise push out the good copy.
        let lost = [backup(1, 200), backup(2, 214), backup(3, 1), backup(4, 2), backup(5, 3)]
        XCTAssertEqual(Set(BackupFolder.expired(lost, keep: 3).map(\.name)), ["1"])
        let growing = [backup(1, 10), backup(2, 11), backup(3, 12), backup(4, 12)]
        XCTAssertEqual(Set(BackupFolder.expired(growing, keep: 2).map(\.name)), ["1", "2"])
        XCTAssertTrue(BackupFolder.expired([backup(1, 5)], keep: 0).isEmpty)
    }

    @MainActor func testCheckReportsWhatIsMissingAndChangesNothing() throws {
        let store = try makeStore(workouts: 2, photo: true)
        let saved = try BackupFolder.save(from: store, to: folder, includePhotos: false, keep: 5, saved: [])
        let file = folder.appendingPathComponent(try XCTUnwrap(saved.first).name)
        store.mainContext.insert(WeighIn(kilograms: 81))
        store.mainContext.insert(CustomExercise(name: "Garage row"))
        try store.mainContext.save()
        let report = try BackupFolder.check(file, against: store, passphrase: nil)
        let missing = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.kind, $0.missing) })
        XCTAssertEqual(missing[.weighIns], 1)
        XCTAssertEqual(missing[.exercises], 1)
        XCTAssertEqual(missing[.photos], 1)
        XCTAssertEqual(missing[.workouts], 0)
        XCTAssertEqual(BackupReport.Kind.weighIns.counted(1), "1 weigh-in")
        XCTAssertEqual(BackupReport.Kind.maxes.counted(2), "2 tested 1RMs")

        let empty = try makeStore(workouts: 0)
        XCTAssertEqual(try BackupFolder.check(file, against: empty, passphrase: nil).count(.workouts), 2)
        XCTAssertEqual(try empty.mainContext.fetchCount(FetchDescriptor<WorkoutSession>()), 0)

        // A file cut short, or with a damaged record, fails.
        let bytes = try Data(contentsOf: file)
        let short = folder.appendingPathComponent("short.json")
        try bytes.prefix(bytes.count / 2).write(to: short)
        XCTAssertThrowsError(try BackupFolder.check(short, against: store, passphrase: nil))
        let text = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\"kg\":80", with: "\"kg\":-80")
        let damaged = folder.appendingPathComponent("damaged.json")
        try Data(text.utf8).write(to: damaged)
        XCTAssertThrowsError(try BackupFolder.check(damaged, against: store, passphrase: nil))
    }

    @MainActor func testEncryptedBackupCheckAndRestoreStillWork() throws {
        let store = try makeStore(workouts: 2, photo: true)
        let work = folder.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let file = try BackupArchive.export(from: store, into: work, passphrase: "a long passphrase")
        XCTAssertEqual(try BackupArchive.format(of: file), .encrypted)
        XCTAssertEqual(try BackupFolder.check(file, against: store, passphrase: "a long passphrase").count(.photos), 1)
        XCTAssertThrowsError(try BackupFolder.check(file, against: store, passphrase: "the wrong passphrase")) {
            XCTAssertTrue($0 is CryptoKitError)
        }
        let empty = try makeStore(workouts: 0)
        // Two workouts, a weigh-in and a photo.
        XCTAssertEqual(try BackupArchive.restore(file, to: empty, passphrase: "a long passphrase", preferences: false, directory: work), 4)
        XCTAssertEqual(try WorkoutSetIndex.mismatches(in: ModelContext(empty)), [])
        XCTAssertEqual(try ModelContext(empty).fetchCount(FetchDescriptor<ProgressPhoto>()), 1)
    }

    @MainActor func testMissingFolderFailsWithoutTouchingAnything() throws {
        let store = try makeStore(workouts: 1)
        let gone = folder.appendingPathComponent("gone")
        XCTAssertThrowsError(try BackupFolder.save(from: store, to: gone, includePhotos: true, keep: 5, saved: [])) {
            XCTAssertEqual($0 as? BackupFolder.Failure, .unreachable)
        }
        XCTAssertEqual(names, [])
    }

    func testWhenABackupIsDue() {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 18)) ?? .now
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        func due(_ frequency: BackupFrequency, _ last: Double, _ finished: Double?) -> Bool {
            BackupFolder.due(frequency, last: ago(last).timeIntervalSince1970, lastFinished: finished.map(ago), now: now)
        }
        XCTAssertTrue(BackupFolder.due(.weekly, last: 0, lastFinished: nil, now: now))
        XCTAssertTrue(due(.workout, 24, 1))
        XCTAssertFalse(due(.workout, 24, 0.1), "Still training")
        XCTAssertFalse(due(.workout, 24, 30), "Already backed up")
        XCTAssertTrue(due(.workout, 8 * 24, nil), "Other records still need a backup each week")
        XCTAssertFalse(due(.daily, 5, 1))
        XCTAssertTrue(due(.daily, 20, nil))
        XCTAssertFalse(due(.weekly, 6 * 24, 1))
        XCTAssertTrue(due(.weekly, 7 * 24, nil))

        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(BackupFolder.date(from: BackupFolder.name(for: date)), date)
        XCTAssertNil(BackupFolder.date(from: "Next Set backup.json"))
        XCTAssertEqual(BackupAge.ago(ago(20).timeIntervalSince1970, now: now), "yesterday")
        XCTAssertEqual(BackupAge.ago(ago(9 * 24).timeIntervalSince1970, now: now), "9 days ago")
        let old = ago(9 * 24).timeIntervalSince1970
        XCTAssertTrue(BackupWarningCard.shows(last: old, hiddenUntil: 0, now: now))
        XCTAssertFalse(BackupWarningCard.shows(last: old, hiddenUntil: now.timeIntervalSince1970 + 60, now: now))
        XCTAssertFalse(BackupWarningCard.shows(last: ago(24).timeIntervalSince1970, hiddenUntil: 0, now: now))
    }

    func testSigningIsReadFromTheProvisioningProfile() throws {
        func profile(_ identifier: String) throws -> Data {
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["Entitlements": ["application-identifier": identifier]], format: .xml, options: 0)
            return Data([0x30, 0x82, 0xff]) + plist + Data([0, 1, 2])
        }
        XCTAssertEqual(AppSigning.check(profile: try profile("TEAM.au.app.TEAM"), bundleID: "au.app.TEAM"), .matches)
        XCTAssertEqual(AppSigning.check(profile: try profile("TEAM.au.app"), bundleID: "au.app.TEAM"), .differs)
        XCTAssertEqual(AppSigning.check(profile: try profile("TEAM.*"), bundleID: "au.app"), .matches)
        XCTAssertEqual(AppSigning.check(profile: Data([1, 2, 3]), bundleID: "au.app"), .unknown)
    }

    func testOnlyTheAppsOwnCopyOfAFileIsDiscarded() throws {
        let copy = folder.appendingPathComponent("copy.json")
        try Data("a".utf8).write(to: copy)
        FilePicker.discard(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        let kept = URL.documentsDirectory.appendingPathComponent("kept-\(UUID().uuidString).json")
        try Data("a".utf8).write(to: kept)
        defer { try? FileManager.default.removeItem(at: kept) }
        FilePicker.discard(kept)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    }

    func testBackupSettingsAreRestoredButTheFolderIsNot() throws {
        let suite = "auto-backup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let target = try XCTUnwrap(UserDefaults(suiteName: suite + "-restore"))
        defer {
            defaults.removePersistentDomain(forName: suite)
            target.removePersistentDomain(forName: suite + "-restore")
        }
        XCTAssertNil(TrainingBackup.Preferences(defaults).automaticBackup)
        defaults.set(true, forKey: BackupSetting.on)
        defaults.set(BackupFrequency.weekly.rawValue, forKey: BackupSetting.frequencyKey)
        defaults.set(false, forKey: BackupSetting.photosKey)
        defaults.set(10, forKey: BackupSetting.keepKey)
        defaults.set(false, forKey: BackupSetting.warnings)
        defaults.set(Data([1]), forKey: BackupSetting.folder)
        let copy = try JSONDecoder().decode(TrainingBackup.Preferences.self,
                                            from: JSONEncoder().encode(TrainingBackup.Preferences(defaults)))
        copy.restore(to: target, trial: false)
        XCTAssertTrue(target.bool(forKey: BackupSetting.on))
        XCTAssertEqual(BackupSetting.frequency(target), .weekly)
        XCTAssertFalse(BackupSetting.includesPhotos(target))
        XCTAssertEqual(BackupSetting.keep(target), 10)
        XCTAssertEqual(target.object(forKey: BackupSetting.warnings) as? Bool, false)
        XCTAssertNil(target.data(forKey: BackupSetting.folder))
    }
}
