import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ImageIO
import CryptoKit

struct TrainingBackup: Codable {
    struct Weight: Codable { let id: UUID; let date: Date; let kg: Double }
    struct Session: Codable { let id: UUID; let start: Date; let end: Date?; let notes: String; let exercises: [WorkoutExercise] }
    struct Plan: Codable { let id: UUID; let title: String; let programme: String; let weekday: Int; let items: [PlanMovement] }
    struct Photo: Codable { let id: UUID; let date: Date; let pose: String; let kg: Double?; let data: Data }
    struct Measure: Codable { let id: UUID; let date: Date; let site: String; let value: Double }
    struct Cycle: Codable {
        let id: UUID
        let name: String
        let start: Date
        let end: Date?
        let length: Int
        let slots: [CycleSlot]
    }
    struct Max: Codable {
        let id: UUID
        let exerciseKey: String
        let exerciseName: String
        let date: Date
        let kg: Double
    }
    struct Preferences: Codable {
        let appearance: String
        let accent: String
        let targetTextColour: TargetTextColour?
        let dayTileSize: DayTileSize?
        let dayOrder: String
        let programme: String
        let phase: String
        let targetWeight: Double
        let heightCentimetres: Double?
        let muscleTargets: [String: Int]?
        /// Themes, Home layout, logging and Stats settings added in 2.0. Older backups have none.
        let custom: CustomSettings?
        // Added in 3.0. Older backups have none, and restoring one leaves these settings alone.
        let secretMode: Bool?
        let appIcon: String?
        let selectedExercise: String?
        let reminder: Reminder?
        /// Added in 3.1. The folder isn't included, as it only means something on the phone it was chosen on.
        let automaticBackup: AutomaticBackup?
        /// Added in 3.1.1.
        let backupWarnings: Bool?
        /// Added in 4.2, for its new colours. `accent` and `targetTextColour` then hold the closest older ones,
        /// as earlier versions refuse a backup with a colour they don't know.
        let exactAccent: String?
        let exactTargetColour: String?

        struct AutomaticBackup: Codable, Equatable {
            let on: Bool
            let frequency: BackupFrequency
            let photos: Bool
            let keep: Int
        }

        struct Reminder: Codable, Equatable {
            let on: Bool
            let hour: Int
            let minute: Int
            /// 0 for every day, otherwise 1 (Sunday) to 7 (Saturday).
            let weekday: Int

            var valid: Bool { (0...23).contains(hour) && (0...59).contains(minute) && (0...7).contains(weekday) }
        }

        init(_ defaults: UserDefaults) {
            appearance = defaults.string(forKey: SettingKey.appearance) ?? AppAppearance.system.rawValue
            let accentChoice = defaults.string(forKey: SettingKey.accent).flatMap(AccentChoice.init(rawValue:)) ?? .original
            accent = accentChoice.earlier.rawValue
            exactAccent = accentChoice == accentChoice.earlier ? nil : accentChoice.rawValue
            let target = defaults.string(forKey: TargetTextColour.preference).flatMap(TargetTextColour.init(rawValue:)) ?? .green
            targetTextColour = target.earlier
            exactTargetColour = target == target.earlier ? nil : target.rawValue
            dayTileSize = defaults.string(forKey: DayTileSize.preference).flatMap(DayTileSize.init(rawValue:)) ?? .standard
            dayOrder = defaults.string(forKey: ProgrammeDayOrder.preferenceKey) ?? ""
            programme = defaults.string(forKey: SettingKey.activeProgramme) ?? ""
            phase = defaults.string(forKey: PhysiquePhase.preference) ?? PhysiquePhase.maintenance.rawValue
            targetWeight = defaults.double(forKey: PhysiquePhase.targetPreference)
            let height = defaults.double(forKey: BodyMassIndex.heightPreference)
            heightCentimetres = height.isFinite && height > 0 ? height : nil
            muscleTargets = defaults.data(forKey: TrainingWeek.targetPreference)
                .flatMap { try? JSONDecoder().decode([String: Int].self, from: $0) }
            custom = defaults.data(forKey: Appearance.key)
                .flatMap { try? JSONDecoder().decode(CustomSettings.self, from: $0) }
            secretMode = defaults.bool(forKey: SecretMode.preference)
            appIcon = defaults.string(forKey: SettingKey.appIcon)
            selectedExercise = defaults.string(forKey: SettingKey.selectedExercise)
            // Nothing to save if a reminder was never set.
            reminder = defaults.object(forKey: TrainingReminder.enabledKey) == nil ? nil : Reminder(
                on: defaults.bool(forKey: TrainingReminder.enabledKey),
                hour: defaults.object(forKey: TrainingReminder.hourKey) as? Int ?? 17,
                minute: defaults.integer(forKey: TrainingReminder.minuteKey),
                weekday: defaults.integer(forKey: TrainingReminder.dayKey))
            automaticBackup = defaults.object(forKey: BackupSetting.on) == nil ? nil : AutomaticBackup(
                on: defaults.bool(forKey: BackupSetting.on), frequency: BackupSetting.frequency(defaults),
                photos: BackupSetting.includesPhotos(defaults), keep: BackupSetting.keep(defaults))
            backupWarnings = defaults.object(forKey: BackupSetting.warnings) as? Bool
        }

        var valid: Bool {
            AppAppearance(rawValue: appearance) != nil && AccentChoice(rawValue: accent) != nil
                && PhysiquePhase(rawValue: phase) != nil && targetWeight.isFinite && targetWeight >= 0
                && (heightCentimetres.map { $0.isFinite && $0 > 0 } ?? true)
                && (muscleTargets ?? [:]).values.allSatisfy { (1...50).contains($0) }
        }

        /// Beside Next Set, this app leaves out what would clash with it: its icon, a
        /// second reminder, automatic backup (whose folder isn't in the file) and the old set tracker.
        func restore(to defaults: UserDefaults, trial: Bool = AppEdition.isBesideNextSet) {
            defaults.set(appearance, forKey: SettingKey.appearance)
            defaults.set(exactAccent.flatMap(AccentChoice.init(rawValue:))?.rawValue ?? accent, forKey: SettingKey.accent)
            if let target = exactTargetColour.flatMap(TargetTextColour.init(rawValue:)) ?? targetTextColour {
                defaults.set(target.rawValue, forKey: TargetTextColour.preference)
            }
            if let dayTileSize { defaults.set(dayTileSize.rawValue, forKey: DayTileSize.preference) }
            defaults.set(dayOrder, forKey: ProgrammeDayOrder.preferenceKey)
            defaults.set(programme, forKey: SettingKey.activeProgramme)
            defaults.set(phase, forKey: PhysiquePhase.preference)
            defaults.set(targetWeight, forKey: PhysiquePhase.targetPreference)
            if let heightCentimetres { defaults.set(heightCentimetres, forKey: BodyMassIndex.heightPreference) }
            if let muscleTargets, let encoded = try? JSONEncoder().encode(muscleTargets) {
                defaults.set(encoded, forKey: TrainingWeek.targetPreference)
            }
            if var custom {
                if trial { custom.oldTracker = false }
                if let encoded = try? JSONEncoder().encode(custom) { defaults.set(encoded, forKey: Appearance.key) }
            }
            if let secretMode { defaults.set(secretMode, forKey: SecretMode.preference) }
            if !trial, let appIcon, AppIconChoice(rawValue: appIcon) != nil { defaults.set(appIcon, forKey: SettingKey.appIcon) }
            if let selectedExercise { defaults.set(selectedExercise, forKey: SettingKey.selectedExercise) }
            if !trial, let reminder, reminder.valid {
                defaults.set(reminder.on, forKey: TrainingReminder.enabledKey)
                defaults.set(reminder.hour, forKey: TrainingReminder.hourKey)
                defaults.set(reminder.minute, forKey: TrainingReminder.minuteKey)
                defaults.set(reminder.weekday, forKey: TrainingReminder.dayKey)
            }
            if let backupWarnings { defaults.set(backupWarnings, forKey: BackupSetting.warnings) }
            if !trial, let automaticBackup, BackupSetting.keepChoices.contains(automaticBackup.keep) {
                defaults.set(automaticBackup.on, forKey: BackupSetting.on)
                defaults.set(automaticBackup.frequency.rawValue, forKey: BackupSetting.frequencyKey)
                defaults.set(automaticBackup.photos, forKey: BackupSetting.photosKey)
                defaults.set(automaticBackup.keep, forKey: BackupSetting.keepKey)
            }
        }
    }

    /// When the file was made. Added in 3.1.
    let created: Date?
    let customExerciseNames: [String]?
    let maxes: [Max]?
    let cycles: [Cycle]?
    let preferences: Preferences?
    let version: Int
    let weights: [Weight]
    let workouts: [Session]
    let plans: [Plan]
    let photos: [Photo]
    let measurements: [Measure]

    init(_ context: ModelContext, defaults: UserDefaults = .standard, includePhotos: Bool = true) throws {
        version = 5
        created = .now
        customExerciseNames = try context.fetch(FetchDescriptor<CustomExercise>(sortBy: [SortDescriptor(\CustomExercise.key)])).map(\.name)
        preferences = Preferences(defaults)
        maxes = try context.fetch(FetchDescriptor<OneRepMax>()).map {
            Max(id: $0.id, exerciseKey: $0.exerciseKey, exerciseName: $0.exerciseName, date: $0.date, kg: $0.kilograms)
        }
        // Saved rotations are no longer shown, but stay in backups so nothing is lost.
        cycles = try context.fetch(FetchDescriptor<ProgrammeCycle>()).map {
            Cycle(id: $0.id, name: $0.name, start: $0.start, end: $0.end, length: $0.length, slots: try $0.slots())
        }
        weights = try context.fetch(FetchDescriptor<WeighIn>()).map { Weight(id: $0.id, date: $0.recordedAt, kg: $0.kilograms) }
        workouts = try context.fetch(FetchDescriptor<WorkoutSession>()).map { Session(id: $0.id, start: $0.startedAt, end: $0.finishedAt, notes: $0.notes, exercises: try $0.exercises()) }
        plans = try context.fetch(FetchDescriptor<TrainingPlan>()).map { Plan(id: $0.id, title: $0.title, programme: $0.programme, weekday: $0.weekday, items: try $0.items()) }
        photos = includePhotos ? try context.fetch(FetchDescriptor<ProgressPhoto>()).map { Photo(id: $0.id, date: $0.date, pose: $0.pose, kg: $0.kilograms, data: $0.imageData) } : []
        measurements = try context.fetch(FetchDescriptor<BodyMeasurement>()).map { Measure(id: $0.id, date: $0.date, site: $0.site, value: $0.value) }
    }

    static func validPhoto(_ photo: Photo) -> Bool {
        guard photo.data.count <= BackupArchive.photoLimit,
              photo.kg.map({ $0.isFinite && $0 > 0 }) ?? true,
              let source = CGImageSourceCreateWithData(photo.data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width > 0 && height > 0 && width <= 65536 && height <= 65536
    }

    /// What is already on this phone, by ID, without loading workouts or photos.
    struct Existing {
        let weights, workouts, plans, photos, measurements, cycles, maxes: Set<UUID>
        let customKeys: Set<String>
        let unfinished: Int
        /// Program days that belong to a saved rotation.
        let claimedPlans: Set<UUID>

        init(_ context: ModelContext) throws {
            weights = Set(try context.fetch(FetchDescriptor<WeighIn>()).map(\.id))
            var workoutIDs = FetchDescriptor<WorkoutSession>()
            workoutIDs.propertiesToFetch = [\.id, \.finishedAt]
            let sessions = try context.fetch(workoutIDs)
            workouts = Set(sessions.map(\.id))
            unfinished = sessions.filter { $0.finishedAt == nil }.count
            plans = Set(try context.fetch(FetchDescriptor<TrainingPlan>()).map(\.id))
            var photoIDs = FetchDescriptor<ProgressPhoto>()
            photoIDs.propertiesToFetch = [\.id]
            photos = Set(try context.fetch(photoIDs).map(\.id))
            measurements = Set(try context.fetch(FetchDescriptor<BodyMeasurement>()).map(\.id))
            let rotations = try context.fetch(FetchDescriptor<ProgrammeCycle>())
            cycles = Set(rotations.map(\.id))
            claimedPlans = Set(try rotations.flatMap { try $0.slots() }.map(\.planID))
            maxes = Set(try context.fetch(FetchDescriptor<OneRepMax>()).map(\.id))
            customKeys = Set(try context.fetch(FetchDescriptor<CustomExercise>()).map(\.key))
        }
    }

    /// Throws if any record is damaged or can't be added to what's already on this phone.
    /// `photoIDs` are photos read separately from this value.
    func validate(against existing: Existing, photoIDs: [UUID]) throws {
        let groupedIDs: [[UUID]] = [
            weights.map(\.id), workouts.map(\.id), plans.map(\.id),
            photos.map(\.id) + photoIDs, measurements.map(\.id),
            (cycles ?? []).map(\.id), (maxes ?? []).map(\.id)
        ]
        let ids = groupedIDs.flatMap { $0 }
        let sessions = workouts.filter { row in !existing.workouts.contains(row.id) }
        let newCycles = (cycles ?? []).filter { row in !existing.cycles.contains(row.id) }
        let allPlans = existing.plans.union(plans.map(\.id))
        var claimed = existing.claimedPlans
        for cycle in newCycles {
            let templateIDs = Set(cycle.slots.map(\.planID))
            guard !cycle.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1...366).contains(cycle.length), cycle.end.map({ $0 >= cycle.start }) ?? true,
                  !cycle.slots.isEmpty, Set(cycle.slots).count == cycle.slots.count,
                  cycle.slots.allSatisfy({ (1...cycle.length).contains($0.day) }),
                  templateIDs.isSubset(of: allPlans), claimed.isDisjoint(with: templateIDs)
            else { throw CocoaError(.fileReadCorruptFile) }
            claimed.formUnion(templateIDs)
        }
        let customNames = customExerciseNames ?? []
        let customKeys = customNames.map { ExerciseCatalogue.key($0) }
        let validVersion = switch version {
        case 1: (cycles ?? []).isEmpty && maxes == nil && preferences == nil
        case 2: cycles != nil && maxes == nil && preferences == nil
        case 3: cycles != nil && maxes != nil && preferences == nil
        case 4, 5: cycles != nil && maxes != nil && preferences?.valid == true
        default: false
        }
        guard validVersion, (version == 5) == (customExerciseNames != nil),
              customNames.allSatisfy(CustomExercise.canSave), Set(customKeys).count == customNames.count,
              Set(ids).count == ids.count,
              (maxes ?? []).allSatisfy({ $0.kg.isFinite && $0.kg > 0 && !$0.exerciseKey.isEmpty && !$0.exerciseName.isEmpty }),
              workouts.allSatisfy({ row in
                  (row.end.map { $0 >= row.start } ?? true)
                    && row.start.timeIntervalSinceReferenceDate.isFinite
                    && Set(row.exercises.map(\.id)).count == row.exercises.count
                    && row.exercises.allSatisfy { exercise in
                        Set(exercise.sets.map(\.id)).count == exercise.sets.count
                            && exercise.sets.allSatisfy { set in
                                set.mode == exercise.mode && (set.completedAt == nil || set.canComplete)
                                    && (set.programmeSetIndex.map { (0..<PlanMovement.maxSets).contains($0) } ?? true)
                                    && (set.completedAt.map { $0.timeIntervalSinceReferenceDate.isFinite } ?? true)
                                    && (set.rir.map { (0...10).contains($0) } ?? true)
                                    && (set.rpe.map { (1...10).contains($0) } ?? true)
                            }
                    }
              }),
              weights.allSatisfy({ $0.kg.isFinite && $0.kg > 0 }),
              measurements.allSatisfy({ $0.value.isFinite && $0.value > 0 }),
              plans.allSatisfy({ plan in (0...7).contains(plan.weekday) && Set(plan.items.map(\.id)).count == plan.items.count && plan.items.allSatisfy { (1...PlanMovement.maxSets).contains($0.sets) && $0.lower > 0 && $0.upper >= $0.lower && ($0.rule?.valid ?? true) && ($0.deloadPercent.map { (40...95).contains($0) } ?? true) } }),
              photos.allSatisfy({ Self.validPhoto($0) }),
              sessions.filter({ $0.end == nil }).count + existing.unfinished <= 1 else { throw CocoaError(.fileReadCorruptFile) }
    }

    /// What a backup holds, and what's on this phone but not in it.
    func report(against existing: Existing, photoIDs: [UUID]) throws -> BackupReport {
        try validate(against: existing, photoIDs: photoIDs)
        let keys = Set((customExerciseNames ?? []).map { ExerciseCatalogue.key($0) })
        func row(_ kind: BackupReport.Kind, _ ids: [UUID], _ here: Set<UUID>) -> BackupReport.Row {
            BackupReport.Row(kind: kind, count: ids.count, missing: here.subtracting(ids).count)
        }
        return BackupReport(created: created, hasSettings: preferences != nil, rows: [
            row(.workouts, workouts.map(\.id), existing.workouts),
            row(.days, plans.map(\.id), existing.plans),
            row(.weighIns, weights.map(\.id), existing.weights),
            row(.photos, photos.map(\.id) + photoIDs, existing.photos),
            row(.measurements, measurements.map(\.id), existing.measurements),
            row(.maxes, (maxes ?? []).map(\.id), existing.maxes),
            BackupReport.Row(kind: .exercises, count: keys.count, missing: existing.customKeys.subtracting(keys).count)
        ])
    }

    func merge(into context: ModelContext, restoringPreferences: Bool = false, defaults: UserDefaults = .standard,
               stagedPhotos: [BackupArchive.StagedPhoto] = []) throws -> Int {
        // Restore is additive. Existing records are kept, and matched by ID only.
        let existing = try Existing(context)
        try validate(against: existing, photoIDs: stagedPhotos.map(\.id))
        let sessions = workouts.filter { row in !existing.workouts.contains(row.id) }
        let newCycles = (cycles ?? []).filter { row in !existing.cycles.contains(row.id) }
        let customNames = customExerciseNames ?? []
        var count = 0
        let repository = TrainingRepository(context: context)
        do {
            for name in customNames where !existing.customKeys.contains(ExerciseCatalogue.key(name)) {
                context.insert(CustomExercise(name: name))
                count += 1
            }
            for x in weights where !existing.weights.contains(x.id) {
                let row = WeighIn(kilograms: x.kg, recordedAt: x.date); row.id = x.id; context.insert(row); count += 1
            }
            var known = Set<String>()
            for x in sessions {
                try repository.insertRestored(id: x.id, start: x.start, end: x.end, notes: x.notes, exercises: x.exercises,
                                              known: &known)
                count += 1
            }
            for x in plans where !existing.plans.contains(x.id) {
                let row = try TrainingPlan(title: x.title, programme: x.programme, weekday: x.weekday, items: x.items)
                row.id = x.id; context.insert(row); count += 1
            }
            for x in photos where !existing.photos.contains(x.id) {
                let row = ProgressPhoto(pose: x.pose, data: x.data, kilograms: x.kg)
                row.id = x.id; row.date = x.date; context.insert(row); count += 1
            }
            for x in stagedPhotos where !existing.photos.contains(x.id) {
                let row = ProgressPhoto(pose: x.pose, data: try Data(contentsOf: x.file, options: .alwaysMapped), kilograms: x.kg)
                row.id = x.id
                row.date = x.date
                context.insert(row)
                count += 1
            }
            for x in measurements where !existing.measurements.contains(x.id) {
                let row = BodyMeasurement(site: x.site, value: x.value)
                row.id = x.id; row.date = x.date; context.insert(row); count += 1
            }
            for x in maxes ?? [] where !existing.maxes.contains(x.id) {
                let row = OneRepMax(exerciseKey: x.exerciseKey, exerciseName: x.exerciseName, date: x.date, kilograms: x.kg)
                row.id = x.id
                context.insert(row)
                count += 1
            }
            for x in newCycles {
                let row = try ProgrammeCycle(name: x.name, start: x.start, length: x.length, slots: x.slots)
                row.id = x.id
                row.end = x.end
                context.insert(row)
                count += 1
            }
            try context.save()
            if restoringPreferences { preferences?.restore(to: defaults) }
            return count
        } catch { context.rollback(); throw error }
    }
}

private struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupView: View {
    private enum PassphraseRequest: Identifiable {
        case export
        case restore(URL)
        case check(URL)

        var id: String {
            switch self {
            case .export: return "export"
            case .restore(let url): return "restore" + url.absoluteString
            case .check(let url): return "check" + url.absoluteString
            }
        }
    }

    private enum Picking { case restore, check, folder }

    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    @AppStorage(BackupAge.key) private var lastBackup = 0.0
    @AppStorage(BackupSetting.on) private var automatic = false
    @AppStorage(BackupSetting.frequencyKey) private var frequency: BackupFrequency = .workout
    @AppStorage(BackupSetting.photosKey) private var includePhotos = true
    @AppStorage(BackupSetting.keepKey) private var keep = 5
    @AppStorage(BackupSetting.warnings) private var warnings = true
    @State private var outgoing: BackupExport?
    @State private var exportDirectory: URL?
    @State private var working = false
    @State private var progressText = ""
    @State private var restorePreferences = true
    @State private var passphraseRequest: PassphraseRequest?
    @State private var submittedPassphrase: (PassphraseRequest, String)?
    @State private var document: BackupFile?
    @State private var exporting = false
    @State private var choosingExport = false
    @State private var exportType = UTType.json
    @State private var filename = "TrainingLog-backup"
    @State private var checked: BackupCheck?
    @State private var notice: (title: String, text: String)?

    private var service: BackupService { .shared }

    var body: some View {
        ThemedForm {
            statusSection
            automaticSection
            filesSection
            Section {
                Toggle("Show backup warnings", isOn: $warnings)
            } footer: {
                Note("On Home and in Settings, when your last backup is over a week old.")
            }
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .overlay { if working { BackupProgress(text: progressText) } }
        .task { service.refresh() }
        .confirmationDialog("Export a copy", isPresented: $choosingExport, titleVisibility: .visible) {
            Button("Backup") { Task { await exportBackup() } }
            Button("Backup with a passphrase") { passphraseRequest = .export }
            Button("Sets as a spreadsheet") { exportSets() }
            Button("Measurements as a spreadsheet") { exportMeasurements() }
        } message: {
            Text("A backup holds every record, your photos and your app settings. It isn’t encrypted unless you add a passphrase.")
        }
        .navigationDestination(item: $checked) { BackupCheckView(check: $0) }
        .sheet(item: $passphraseRequest, onDismiss: useSubmittedPassphrase) { request in
            passphrasePrompt(request)
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: exportType, defaultFilename: filename) { result in
            if case .failure = result { notice = ("File not saved", "Try exporting it again.") }
            document = nil
        }
        .sheet(item: $outgoing, onDismiss: {
            if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
            exportDirectory = nil
        }) { item in
            BackupFilePicker(url: item.url) { completed in
                if completed { lastBackup = Date.now.timeIntervalSince1970 }
                outgoing = nil
            }
        }
        .alert(notice?.title ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") {}
        } message: { Text(notice?.text ?? "") }
    }

    // MARK: Sections

    private var statusSection: some View {
        let due = warnings && BackupAge.due(lastBackup)
        return Section {
            VStack(spacing: 10) {
                Image(systemName: due ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(due ? DashboardStyle.caution : lastBackup > 0 ? DashboardStyle.highlightColour : DashboardStyle.secondary)
                    .opacity(lastBackup > 0 || due ? 1 : 0.5)
                    .accessibilityHidden(true)
                VStack(spacing: 2) {
                    Text(lastBackup > 0 ? "Backed up \(BackupAge.ago(lastBackup))" : "Not backed up yet").font(.title2.weight(.bold))
                    if lastBackup > 0 {
                        let date = Date(timeIntervalSince1970: lastBackup)
                        Text("\(date.formatted(.australian.weekday(.wide).day().month(.wide))) at \(date.formatted(.australian(.omitted, .shortened)))")
                            .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                    }
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            if let problem = service.problem {
                Text(problem).font(.subheadline).foregroundStyle(DashboardStyle.caution)
            }
            if service.hasFolder {
                Button {
                    Task { await backUpNow() }
                } label: {
                    HStack(spacing: 8) {
                        if service.running { ProgressView().tint(accent.ink) }
                        Text(service.running ? "Backing up…" : "Back up now")
                    }
                }
                .buttonStyle(DashboardAction())
                .disabled(service.running)
                .accessibilityIdentifier("backup.now")
            } else {
                Button("Export backup") { Task { await exportBackup() } }
                    .buttonStyle(DashboardAction())
                    .accessibilityIdentifier("backup.export")
            }
        }
        .listRowSeparator(.hidden)
    }

    private var automaticSection: some View {
        Section {
            Toggle("Back up by itself", isOn: Binding(get: { automatic }, set: { on in Task { await setAutomatic(on) } }))
            MenuRow(title: "When", selection: $frequency) {
                ForEach(BackupFrequency.allCases) { Text($0 == .workout ? "After each workout" : $0.rawValue).tag($0) }
            }
            Button { pick(.folder) } label: {
                HStack(spacing: 10) {
                    ValueRow("Folder", value: service.folderName ?? "Choose")
                    Chevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("backup.folder")
            Toggle("Include photos", isOn: Binding(get: { includePhotos }, set: { on in Task { await setPhotos(on) } }))
            MenuRow(title: "Keep", selection: $keep) {
                ForEach(BackupSetting.keepChoices, id: \.self) { Text("\($0) backups").tag($0) }
            }
        } header: {
            ListHeading("Automatic backup")
        } footer: {
            Note((frequency == .workout ? "Runs while \(AppEdition.name) is open, 15 minutes after your last set."
                                        : "Runs while \(AppEdition.name) is open, when a backup is due.")
                 + " Files aren’t encrypted, and photo lock doesn’t cover the photos in them."
                 + (AppEdition.isBesideNextSet ? " iOS may not let this copy use a folder, because of how it’s signed. Export a copy always works." : ""))
        }
    }

    private var filesSection: some View {
        Section {
            NavigationLink { SavedBackupsView() } label: { ValueRow("Saved backups", value: "\(service.files.count)") }
                .accessibilityIdentifier("backup.savedList")
            row("Restore from a file") { pick(.restore) }.accessibilityIdentifier("backup.restore")
            Toggle("Restore app settings too", isOn: $restorePreferences)
            row("Check a file") { pick(.check) }.accessibilityIdentifier("backup.checkFile")
            row("Export a copy") { choosingExport = true }.accessibilityIdentifier("backup.exportCopy")
        } header: {
            ListHeading("Backup files")
        } footer: {
            Note("Restoring adds what’s missing and keeps everything already here. \(settingsNote) Checking only reads the file.")
        }
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                Chevron()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private var settingsNote: String {
        AppEdition.isBesideNextSet
            ? "App settings include your theme, layout, goals and day order. The app icon, reminder and automatic backup stay as they are here."
            : "App settings include your theme, icon, layout, goals, reminder, automatic backup and day order, but not photo lock."
    }

    private func exportSets() {
        do {
            let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
            prepare(try TrainingCSV.workouts(sessions), type: .commaSeparatedText, name: "TrainingLog-sets")
        } catch { notice = ("Couldn’t export workout sets", "Your workouts are unchanged. Try again.") }
    }

    private func exportMeasurements() {
        do {
            let weights = try context.fetch(FetchDescriptor<WeighIn>())
            let measures = try context.fetch(FetchDescriptor<BodyMeasurement>())
            prepare(TrainingCSV.physique(weights, measures), type: .commaSeparatedText, name: "TrainingLog-physique")
        } catch { notice = ("Couldn’t export measurements", "Your records are unchanged. Try again.") }
    }

    private func passphrasePrompt(_ request: PassphraseRequest) -> some View {
        var creating = false
        var action = "Restore"
        switch request {
        case .export: creating = true
        case .restore: break
        case .check: action = "Check"
        }
        return BackupPassphrasePrompt(creating: creating, action: action) { passphrase in
            submittedPassphrase = (request, passphrase)
        }
    }

    private func pick(_ purpose: Picking) {
        Task {
            guard let url = await (purpose == .folder ? FilePicker.folder() : FilePicker.file()) else { return }
            switch purpose {
            case .folder: await useFolder(url)
            case .restore: await importBackup(url)
            case .check: await checkBackup(url)
            }
        }
    }

    private func useSubmittedPassphrase() {
        guard let (request, passphrase) = submittedPassphrase else { return }
        submittedPassphrase = nil
        Task {
            switch request {
            case .export: await exportBackup(passphrase: passphrase)
            case .restore(let url): await importBackup(url, passphrase: passphrase)
            case .check(let url): await checkBackup(url, passphrase: passphrase)
            }
        }
    }

    // MARK: Automatic backup

    private func setAutomatic(_ on: Bool) async {
        guard on else { automatic = false; return }
        guard service.hasFolder else { pick(.folder); return }
        guard await service.unlockPhotosIfNeeded() else {
            notice = ("Photos are locked", "Unlock your photos to include them, or turn off Include photos first.")
            return
        }
        automatic = true
    }

    private func setPhotos(_ on: Bool) async {
        if on, automatic, lockPhotos,
           !(await PhotoPrivacy.authenticate(reason: "Include your progress photos in backups.")) { return }
        includePhotos = on
    }

    private func useFolder(_ url: URL) async {
        guard await service.unlockPhotosIfNeeded() else {
            notice = ("Photos are locked", "Unlock your photos to include them, or turn off Include photos first.")
            return
        }
        do { try service.use(url) } catch { notice = ("Couldn’t use that folder", error.localizedDescription) }
    }

    private func backUpNow() async {
        guard await service.unlockPhotosIfNeeded() else {
            notice = ("Photos are locked", "Unlock your photos to include them, or turn off Include photos first.")
            return
        }
        await service.backUp(context.container)
    }

    // MARK: Checking

    private func checkBackup(_ url: URL, passphrase: String? = nil) async {
        let container = context.container
        await check(named: url.lastPathComponent) {
            try await Task.detached(priority: .userInitiated) { () throws -> BackupReport? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if passphrase == nil, try BackupFolder.coordinate(reading: url, { try BackupArchive.format(of: $0) }) != .plain {
                    return nil
                }
                return try BackupFolder.check(url, against: container, passphrase: passphrase)
            }.value
        } locked: {
            passphraseRequest = .check(url)
        }
        if passphraseRequest == nil { FilePicker.discard(url) }
    }

    /// Shows the result of a check. `work` returns nil if the file needs a passphrase first.
    private func check(named name: String, _ work: () async throws -> BackupReport?, locked: () -> Void = {}) async {
        progressText = "Reading the backup…"
        working = true
        defer { working = false }
        do {
            guard let report = try await work() else { locked(); return }
            checked = BackupCheck(name: name, report: report, problem: nil)
        } catch is CryptoKitError {
            checked = BackupCheck(name: name, report: nil, problem: "The passphrase is wrong, or the file is damaged.")
        } catch {
            checked = BackupCheck(name: name, report: nil, problem: error.localizedDescription)
        }
    }

    // MARK: Export and restore

    private func exportBackup(passphrase: String? = nil) async {
        if lockPhotos, !(await PhotoPrivacy.authenticate(reason: "Export a backup that includes your progress photos.")) {
            notice = ("Photos are locked", "Unlock your photos to export this backup.")
            return
        }
        progressText = "Preparing backup…"
        working = true
        defer { working = false }
        do {
            let container = context.container
            let url = try await Task.detached(priority: .userInitiated) {
                let directory = try BackupArchive.workspace()
                do { return try BackupArchive.export(from: container, into: directory, passphrase: passphrase) }
                catch { try? FileManager.default.removeItem(at: directory); throw error }
            }.value
            exportDirectory = url.deletingLastPathComponent()
            outgoing = BackupExport(url: url)
        } catch { notice = ("Couldn’t prepare the backup", error.localizedDescription) }
    }

    private func importBackup(_ url: URL, passphrase: String? = nil) async {
        progressText = "Restoring records…"
        working = true
        defer { working = false }
        let container = context.container
        let preferences = restorePreferences
        do {
            let count: Int? = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if passphrase == nil, try BackupArchive.format(of: url) != .plain { return nil as Int? }
                let directory = try BackupArchive.workspace()
                defer { try? FileManager.default.removeItem(at: directory) }
                return try BackupArchive.restore(url, to: container, passphrase: passphrase,
                                                 preferences: preferences, directory: directory)
            }.value
            if let count {
                var text = "\(count) missing records were added."
                if preferences {
                    text = "\(count) missing records were added, and the app settings in the backup are in use."
                    if await !useRestoredSettings() {
                        text += " Your reminder is off. Allow \(AppEdition.name) notifications in iPhone Settings, then turn it on again in Training reminder."
                    }
                }
                DataRevision.shared.bump()
                notice = ("Backup restored", text)
            } else {
                passphraseRequest = .restore(url)
                return
            }
        } catch { notice = ("Couldn’t restore this backup", error.localizedDescription) }
        FilePicker.discard(url)
    }

    /// Applies restored settings that live outside the settings store: the loaded theme, the app
    /// icon and the scheduled reminder. Returns false if the reminder couldn't be turned on.
    @MainActor private func useRestoredSettings() async -> Bool {
        let defaults = UserDefaults.standard
        Appearance.shared.reload()
        if let icon = defaults.string(forKey: SettingKey.appIcon).flatMap(AppIconChoice.init(rawValue:)) {
            try? await AppIconChoice.use(icon)
        }
        var reminderReady = true
        if defaults.bool(forKey: TrainingReminder.enabledKey) {
            reminderReady = (try? await TrainingReminder.schedule(
                hour: defaults.object(forKey: TrainingReminder.hourKey) as? Int ?? 17,
                minute: defaults.integer(forKey: TrainingReminder.minuteKey),
                weekday: defaults.integer(forKey: TrainingReminder.dayKey))) ?? false
            if !reminderReady { defaults.set(false, forKey: TrainingReminder.enabledKey) }
        } else {
            TrainingReminder.cancel()
        }
        try? SavedCustomisation.save()
        return reminderReady
    }

    private func prepare(_ data: Data, type: UTType, name: String) {
        document = BackupFile(data: data)
        exportType = type
        filename = name
        exporting = true
    }
}

/// Covers the screen while a backup is read or written.
struct BackupProgress: View {
    let text: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.12).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(text).font(.subheadline.weight(.medium))
                Text("Keep \(AppEdition.name) open.").font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
        .accessibilityElement(children: .combine)
    }
}

/// The backups in the chosen folder. Tapping one checks that it can be restored.
private struct SavedBackupsView: View {
    @Environment(\.modelContext) private var context
    @State private var working = false
    @State private var checked: BackupCheck?
    private var service: BackupService { .shared }

    var body: some View {
        ThemedList {
            Section {
                if service.files.isEmpty { Text("No backups in the folder yet.").foregroundStyle(DashboardStyle.secondary) }
                ForEach(service.files) { backup in
                    Button {
                        Task { await check(backup) }
                    } label: {
                        AdaptiveRow(spacing: 2, alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(backup.date.formatted(.australian.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                                if let bytes = backup.bytes {
                                    Text(Int64(bytes).formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                                }
                            }
                            FillingSpace()
                            if backup.checked {
                                Label("Checked", systemImage: "checkmark").font(.subheadline.weight(.semibold))
                                    .foregroundStyle(DashboardStyle.highlightColour)
                            } else {
                                Text("Check").font(.subheadline).foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("backup.saved")
                }
            } footer: {
                if !service.files.isEmpty {
                    Note("Tap one to check it can be restored. Older backups made here are removed, except the one with the most workouts.")
                }
            }
        }
        .navigationTitle("Saved backups")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .overlay { if working { BackupProgress(text: "Reading the backup…") } }
        .task { service.refresh() }
        .navigationDestination(item: $checked) { BackupCheckView(check: $0) }
    }

    private func check(_ backup: SavedBackup) async {
        working = true
        defer { working = false }
        do {
            checked = BackupCheck(name: backup.name, report: try await service.check(backup, context.container), problem: nil)
        } catch {
            checked = BackupCheck(name: backup.name, report: nil, problem: error.localizedDescription)
        }
    }
}
