import Foundation

/// Names of stored settings that more than one screen or the backup reads.
enum SettingKey {
    static let appearance = "nextSetAppearance"
    static let accent = "nextSetAccent"
    static let appIcon = "nextSetAppIcon"
    static let selectedExercise = "statsSelectedExercise"
    static let activeProgramme = "activeProgramme"

    /// Up to 2.1 these settings were stored under the app's first name. Each one moves to
    /// "nextSet" plus the same ending, once.
    static let renamed = ["Appearance", "Accent", "HeightCentimetres", "LockProgressPhotos", "ReminderEnabled",
                          "ReminderHour", "ReminderMinute", "ReminderDay", "SecretMode", "WeeklyMuscleTargets",
                          "TargetTextColour", "DayTileSize", "PhysiquePhase", "TargetWeight"]
    static let oldPrefix = "knurlmark"
    static let newPrefix = "nextSet"

    /// Moves settings to their new names. A value already saved under the new name is kept.
    static func moveOldNames(in defaults: UserDefaults) {
        for ending in renamed {
            guard let value = defaults.object(forKey: oldPrefix + ending) else { continue }
            if defaults.object(forKey: newPrefix + ending) == nil { defaults.set(value, forKey: newPrefix + ending) }
            defaults.removeObject(forKey: oldPrefix + ending)
        }
    }
}

/// A second copy of the app's settings, kept in a file beside the training database.
///
/// iOS can start the app in the background before the phone is first unlocked. Neither the
/// settings nor this file can be read then, so every setting looks unset. Two rules keep that
/// from losing anything: `recover` runs again once the app is on screen, and `save` only adds or
/// replaces settings that have a value, so one that looks unset stays in the file.
enum SavedCustomisation {
    static let keys = [SettingKey.appearance, SettingKey.accent, TargetTextColour.preference, DayTileSize.preference,
                       BodyMassIndex.heightPreference, Appearance.key, ProgrammeDayOrder.preferenceKey,
                       SettingKey.activeProgramme, PhysiquePhase.preference, PhysiquePhase.targetPreference,
                       TrainingWeek.targetPreference, SecretMode.preference, PhotoPrivacy.preference,
                       SettingKey.selectedExercise, TrainingReminder.enabledKey, TrainingReminder.hourKey,
                       TrainingReminder.minuteKey, TrainingReminder.dayKey, BackupAge.key,
                       BackupSetting.on, BackupSetting.frequencyKey, BackupSetting.photosKey, BackupSetting.keepKey,
                       BackupSetting.folder, BackupSetting.saved, BackupSetting.warnings] + HealthWeights.keys

    static var file: URL {
        URL.applicationSupportDirectory.appending(path: "NextSetCustomisation.plist")
    }

    static func values(in defaults: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { values[key] = value }
        }
        return values
    }

    /// The settings in the file, under their current names. Throws if the file is there but can't
    /// be read yet, so it is never replaced by mistake.
    static func stored(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        // A damaged file has nothing to keep, and the next save replaces it.
        guard var saved = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
        else { return [:] }
        for ending in SettingKey.renamed {
            guard let value = saved.removeValue(forKey: SettingKey.oldPrefix + ending) else { continue }
            if saved[SettingKey.newPrefix + ending] == nil { saved[SettingKey.newPrefix + ending] = value }
        }
        return saved.filter { keys.contains($0.key) }
    }

    static func save(_ defaults: UserDefaults = .standard, to url: URL = file) throws {
        let merged = try stored(at: url).merging(values(in: defaults)) { _, current in current }
        let data = try PropertyListSerialization.data(fromPropertyList: merged, format: .binary, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Fills in any setting that is missing. A setting that has a value is newer than the file.
    static func recover(_ defaults: UserDefaults = .standard, from url: URL = file) throws {
        SettingKey.moveOldNames(in: defaults)
        for (key, value) in try stored(at: url) where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        try save(defaults, to: url)
    }
}
