import SwiftUI
import SwiftData
import PhotosUI
import Charts
import AVFoundation

enum MeasurementSite {
    /// The sites chosen in Settings → Stats and records.
    static var all: [String] { Appearance.shared.custom.measurementSites }
    static func unit(_ site: String) -> String { site == "Body fat" ? "%" : "cm" }
}

struct PhysiqueView: View {
    var body: some View { Rereadable { PhysiqueTab() } }
}

private struct PhysiqueTab: View {
    @Environment(\.appAccent) private var accent
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readAgain) private var readAgain
    @Query(sort: \WeighIn.recordedAt) private var weights: [WeighIn]
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]
    @Query(sort: \BodyMeasurement.date, order: .reverse) private var measurements: [BodyMeasurement]
    @AppStorage(PhysiquePhase.preference) private var phase = PhysiquePhase.maintenance
    @AppStorage(PhysiquePhase.targetPreference) private var targetWeight = 0.0
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    @AppStorage(SecretMode.preference) private var secretMode = false
    @AppStorage(HealthWeights.connectedKey) private var healthConnected = false
    @AppStorage(HealthWeights.stepsKey) private var showSteps = true
    @AppStorage(HealthWeights.sendKey) private var sendWeighIns = HealthWeights.sendsByDefault
    @State private var photosUnlocked = false
    @State private var authenticating = false
    @State private var editingGoal = false
    @State private var addingPose = false
    @State private var poseName = ""
    @State private var customPose: String?
    @State private var pendingPhoto: PendingPhoto?
    @State private var days = Appearance.shared.custom.rollingDays
    @State private var savedNewEntry = false
    @State private var showRoast = false
    @State private var weighing = false
    @State private var measuring = false
    @State private var error: String?
    @State private var lockProblem = false
    @State private var smallTitle = false
    private let standardPoses = ["Front", "Side", "Back"]

    private var poses: [String] {
        let existing = Set(photos.map(\.pose)).subtracting(standardPoses)
        let added = customPose.map { existing.union([$0]) } ?? existing
        return standardPoses + added.sorted()
    }

    private var weightTrend: WeightTrend? {
        WeightTrend(samples: weights.map { ($0.recordedAt, $0.kilograms) }, days: days)
    }

    private func average(at date: Date) -> Double? {
        let day = Calendar.current.startOfDay(for: date)
        let start = Calendar.current.date(byAdding: .day, value: 1 - days, to: day) ?? day
        let range = weights.filter { $0.recordedAt >= start && $0.recordedAt <= date }
        return range.isEmpty ? nil : range.reduce(0) { $0 + $1.kilograms } / Double(range.count)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    PageTitle(text: "Physique", gone: $smallTitle)
                    VStack(alignment: .leading, spacing: DashboardStyle.space(14)) {
                        if _weights.fetchError != nil || _photos.fetchError != nil || _measurements.fetchError != nil {
                            ReadFailure(what: "your body records", retry: readAgain)
                        } else if weights.isEmpty {
                            EmptyScreen(icon: "scalemass", title: "Log your first weigh-in",
                                        detail: "After two weigh-ins on different days, you’ll see your trend here.") {
                                Button("Log weigh-in") { weighing = true }.buttonStyle(DashboardAction())
                            }
                        } else {
                            weightPanel
                        }
                        if HealthLink.isAvailable && healthConnected && showSteps { StepsPanel(weights: weights) }
                        photoPanel
                        measurementPanel
                        if Appearance.shared.custom.showBMI {
                            BodyMassIndexTile(weight: weights.last?.kilograms)
                        }
                        if HealthLink.isAvailable && !healthConnected { HealthConnectPanel() }
                    }
                    .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 16)
                }
            }
            .background(DashboardStyle.canvas)
            .solidTitleArea(title: "Physique", showsTitle: smallTitle)
            .navigationTitle("Physique")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Log weigh-in", systemImage: "scalemass") { weighing = true }
                        Button("Add measurement", systemImage: "ruler") { measuring = true }
                        Button(targetWeight > 0 ? "Change weight goal" : "Set weight goal", systemImage: "target") { editingGoal = true }
                    } label: {
                        Label("Add", systemImage: "plus")
                    }
                    .accessibilityIdentifier("physique.add")
                }
            }
            .sheet(isPresented: $weighing, onDismiss: finishEntry) {
                WeighInEditor(onNewEntrySaved: { savedNewEntry = true })
            }
            .sheet(isPresented: $measuring) { MeasurementEditor() }
            .sheet(isPresented: $editingGoal) { PhysiqueGoalEditor() }
            .sheet(item: $pendingPhoto, onDismiss: finishEntry) { photo in
                ProgressPhotoDateEditor(date: photo.date, title: "Add progress photo") { date in
                    savePhoto(photo, at: date)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    photosUnlocked = false
                    if lockPhotos { pendingPhoto = nil }
                }
            }
            .alert("You fat fuck.", isPresented: $showRoast) { Button("OK") {} }
            .alert("Add a pose", isPresented: $addingPose) {
                TextField("Pose name", text: $poseName)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let name = poseName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty, !poses.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                        customPose = String(name.prefix(50))
                    }
                }
            }
            .alert("Photos couldn’t be unlocked", isPresented: $lockProblem) { Button("OK") {} } message: {
                Text("Check that your iPhone has a passcode set, then try again.")
            }
            .alert("Photo not added", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
        // A new default in Settings applies straight away, not at the next launch.
        .onChange(of: Appearance.shared.custom.rollingDays) { _, value in days = value }
    }

    // MARK: Weight

    private var weightPanel: some View {
        Panel {
            AdaptiveRow(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(weightCaption).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                        Text(weights.last.map { "\(decimal($0.kilograms)) kg" } ?? "–").font(.largeTitle.weight(.bold)).numeric()
                            .rolls(weights.last?.kilograms ?? 0)
                            .animation(Motion.landed(reduceMotion), value: weights.last?.kilograms)
                    }
                    .accessibilityElement(children: .combine)
                    if healthConnected && sendWeighIns, let latest = weights.last {
                        HealthWeightStatus(latest: latest)
                    } else if let mean = average(at: .now) {
                        Text("\(days)-day average \(decimal(mean)) kg").font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric()
                    }
                }
                FillingSpace()
                VStack(alignment: textSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                    Button {
                        editingGoal = true
                    } label: {
                        VStack(alignment: textSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                            Text(goalText).font(.subheadline.weight(.semibold)).foregroundStyle(accent.accent)
                            if let rate { Text(rate).font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric() }
                        }
                        .frame(minWidth: 44, minHeight: 44, alignment: .top).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityHint("Changes your weight goal")
                }
            }
            WeightHistoryChart(weights: weights, days: $days, targetWeight: targetWeight)
            Button("Log weigh-in") { weighing = true }
                .buttonStyle(DashboardAction())
            Divider()
            NavigationLink {
                WeightHistoryView()
            } label: {
                HStack {
                    Text("Weight history")
                    Spacer()
                    Chevron()
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
    }

    private var weightCaption: String {
        guard let date = weights.last?.recordedAt else { return "Body weight" }
        if Calendar.current.isDateInToday(date) { return "Body weight, today" }
        return "Body weight, " + date.formatted(.australian.day().month(.abbreviated))
    }

    private var goalText: String {
        guard targetWeight > 0 else { return phase == .maintenance ? "Set a goal" : phase.rawValue }
        return phase == .maintenance ? "Hold \(targetWeight.formatted()) kg" : "\(phase.rawValue) to \(targetWeight.formatted()) kg"
    }

    private var rate: String? {
        guard let trend = weightTrend else { return nil }
        if trend.direction == .steady { return "Holding steady" }
        if textSize.isAccessibilitySize {
            return "\(trend.direction == .up ? "Gaining" : "Losing") \(decimal(abs(trend.kilogramsPerWeek))) kg a week"
        }
        return "\(trend.kilogramsPerWeek.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())).withMinusSigns) kg a week"
    }

    private func decimal(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }

    // MARK: Measurements

    private var measurementPanel: some View {
        let bySite = Dictionary(grouping: measurements, by: \.site)
        let chosen = MeasurementSite.all
        let extra = bySite.keys.filter { !chosen.contains($0) }.sorted()
        let sites = chosen.filter { bySite[$0] != nil } + extra
        return VStack(alignment: .leading, spacing: 6) {
            HeadingRow(title: "Measurements") {
                headingButton("Add") { measuring = true }.accessibilityLabel("Add measurement")
            }
            .padding(.horizontal, 4)
            Panel(inset: 10) {
                if sites.isEmpty {
                    Text("Add a measurement, such as your waist, to track it over time.")
                        .font(.subheadline).foregroundStyle(DashboardStyle.secondary).padding(6)
                }
                ForEach(Array(sites.enumerated()), id: \.element) { index, site in
                    if index > 0 { Divider() }
                    NavigationLink {
                        MeasurementHistoryView(site: site)
                    } label: {
                        HStack(spacing: 10) {
                            ValueRow(site, value: bySite[site]?.first.map { "\($0.value.formatted()) \(MeasurementSite.unit(site))" } ?? "")
                            Chevron()
                        }
                        .padding(.horizontal, 6)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    /// The small button beside a heading on the page.
    private func headingButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).foregroundStyle(accent.accent).frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    // MARK: Photos

    private var photoPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HeadingRow(title: "Progress photos") {
                if !photos.isEmpty && (!lockPhotos || photosUnlocked) {
                    NavigationLink {
                        PhotoHistory(isUnlocked: !lockPhotos || photosUnlocked)
                    } label: {
                        Text("Compare").font(.subheadline).foregroundStyle(accent.accent).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Compare photos")
                    .accessibilityIdentifier("physique.compare")
                }
                photoOptions
            }
            .padding(.horizontal, 4)
            if lockPhotos && (!photosUnlocked || scenePhase != .active) {
                Button("Unlock photos", systemImage: "lock") {
                    Task { _ = await unlockPhotos() }
                }
                .buttonStyle(DashboardAction(primary: false))
                .disabled(authenticating)
            } else {
                let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 1 : 3)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(poses, id: \.self) { pose in
                        PoseTile(pose: pose, latest: photos.first { $0.pose == pose }, isUnlocked: !lockPhotos || photosUnlocked) { data, date in
                            pendingPhoto = PendingPhoto(pose: pose, data: data, date: date)
                        } failed: {
                            error = "Couldn’t read that image. Try another photo."
                        }
                    }
                }
            }
        }
    }

    private var photoOptions: some View {
        Menu {
            Button("Add a pose", systemImage: "plus") {
                poseName = ""
                addingPose = true
            }
            Button(lockPhotos ? "Turn off photo lock" : "Lock with Face ID or passcode", systemImage: lockPhotos ? "lock.open" : "lock") {
                Task {
                    if await unlockPhotos() {
                        lockPhotos.toggle()
                        photosUnlocked = false
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis").font(.title3).foregroundStyle(DashboardStyle.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(authenticating)
        .accessibilityLabel("Photo options")
        .padding(.trailing, -10)
    }

    private func finishEntry() {
        showRoast = savedNewEntry && secretMode
        savedNewEntry = false
    }

    private func savePhoto(_ photo: PendingPhoto, at date: Date) -> Bool {
        guard !lockPhotos || photosUnlocked else { return false }
        let calendar = Calendar.current
        let weight = weights.last { calendar.compare($0.recordedAt, to: date, toGranularity: .day) != .orderedDescending }
        let record = ProgressPhoto(pose: photo.pose, data: photo.data, kilograms: weight?.kilograms)
        record.date = date
        context.insert(record)
        do {
            try context.save()
            savedNewEntry = true
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    private func unlockPhotos() async -> Bool {
        authenticating = true
        defer { authenticating = false }
        photosUnlocked = await PhotoPrivacy.authenticate(reason: "Manage access to your progress photos.")
        if !photosUnlocked { lockProblem = true }
        return photosUnlocked
    }
}

private struct WeightHistoryChart: View {
    @Environment(\.appAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedWeightID: UUID?

    let weights: [WeighIn]
    @Binding var days: Int
    let targetWeight: Double
    private let averages: [Double]
    private let weightMarks: [Int]
    private let averageMarks: [Int]
    private let positions: [UUID: Int]

    init(weights: [WeighIn], days: Binding<Int>, targetWeight: Double) {
        self.weights = weights
        _days = days
        self.targetWeight = targetWeight
        let means = RollingWeightAverage.series(weights, days: days.wrappedValue)
        averages = means
        let indices = Array(weights.indices)
        weightMarks = ChartLookup.envelope(indices) { weights[$0].kilograms }
        averageMarks = ChartLookup.envelope(indices) { means[$0] }
        positions = Dictionary(uniqueKeysWithValues: weights.enumerated().map { ($0.element.id, $0.offset) })
    }

    /// Changes when a weigh-in is added, corrected or deleted.
    private var logged: [Double] { weights.flatMap { [$0.recordedAt.timeIntervalSince1970, $0.kilograms] } }

    private var endDates: [Date] {
        guard let first = weights.first?.recordedAt, let last = weights.last?.recordedAt else { return [] }
        return Calendar.current.isDate(first, inSameDayAs: last) ? [first] : [first, last]
    }

    private func dateLabel(_ date: Date) -> some View {
        Text(date, format: .dateTime.day().month(.abbreviated)).foregroundStyle(DashboardStyle.secondary).fixedSize()
    }

    /// The weigh-ins, averages and goal, with room above and below. The glow needs a fixed line to stand on.
    private var scale: ClosedRange<Double> {
        let values = weights.map(\.kilograms) + averages + (targetWeight > 0 ? [targetWeight] : [])
        let low = values.min() ?? 0, high = values.max() ?? 1
        let room = max((high - low) * 0.14, 0.5)
        return max(0, low - room)...(high + room)
    }

    var body: some View {
        let selected = selectedWeightID.flatMap { positions[$0] }
        let domain = scale
        Chart {
            if averages.count > 1 && Appearance.shared.custom.chartStyle != .line {
                ForEach(averageMarks, id: \.self) { i in
                    AreaMark(x: .value("Date", weights[i].recordedAt), yStart: .value("Lowest, kg", domain.lowerBound),
                             yEnd: .value("Average, kg", averages[i]))
                        .foregroundStyle(DashboardStyle.glow(accent.accent))
                }
            }
            if let selected {
                RuleMark(x: .value("Selected date", weights[selected].recordedAt))
                    .foregroundStyle(DashboardStyle.secondary).lineStyle(StrokeStyle(dash: [3, 3]))
            }
            if targetWeight > 0 {
                RuleMark(y: .value("Weight goal", targetWeight))
                    .lineStyle(StrokeStyle(dash: [5, 4]))
                    .foregroundStyle(DashboardStyle.secondary)
            }
            ForEach(weightMarks, id: \.self) { i in
                PointMark(x: .value("Date", weights[i].recordedAt), y: .value("Weigh-in, kg", weights[i].kilograms))
                    .symbolSize(selected == i ? 90 : 20).foregroundStyle(selected == i ? Color.primary : DashboardStyle.secondary)
            }
            ForEach(averageMarks, id: \.self) { i in
                LineMark(x: .value("Date", weights[i].recordedAt), y: .value("Average, kg", averages[i]))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(accent.accent)
            }
            if let last = averages.indices.last {
                PointMark(x: .value("Date", weights[last].recordedAt), y: .value("Average, kg", averages[last]))
                    .symbolSize(70).foregroundStyle(accent.accent)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(dash: [4, 4])).foregroundStyle(DashboardStyle.border)
                if let kg = value.as(Double.self) {
                    AxisValueLabel { Text(kg.formatted(.number.precision(.fractionLength(0...1)))).foregroundStyle(DashboardStyle.secondary) }
                }
            }
        }
        .chartXAxis {
            if textSize > .xLarge {
                // Only the first and last day, or the dates cover each other.
                AxisMarks(values: endDates) { value in
                    if let date = value.as(Date.self) {
                        AxisValueLabel(anchor: value.index == 0 ? .topLeading : .topTrailing) { dateLabel(date) }
                    }
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    if let date = value.as(Date.self) { AxisValueLabel { dateLabel(date) } }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    let select: (CGPoint) -> Void = { point in
                        let x = min(max(0, point.x), frame.width)
                        guard let date: Date = proxy.value(atX: x) else { return }
                        let kg: Double? = proxy.value(atY: point.y)
                        selectedWeightID = WeightChartSelection.nearest(weights, date: date, kg: kg)?.id
                    }
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .frame(width: frame.width, height: frame.height + 18)
                        .chartTouch(select)
                        .position(x: frame.midX, y: frame.midY + 9)
                        .accessibilityHidden(true)
                }
            }
        }
        .chartTextSize()
        .accessibilityIdentifier("physique.weightChart")
        .frame(height: 190)
        .reshapes("\(days)|\(targetWeight)|\(logged)", reduce: reduceMotion)
        .animation(Motion.read(reduceMotion), value: selectedWeightID)
        // The line bends to a new average, and reaches out to a new weigh-in once its sheet has gone.
        .animation(Motion.period(reduceMotion), value: days)
        .animation(Motion.landed(reduceMotion), value: logged)
        .animation(Motion.landed(reduceMotion), value: targetWeight)
        .sensoryFeedback(.selection, trigger: selectedWeightID) { _, new in new != nil && Appearance.shared.custom.haptics }
        if let selected {
            let row = weights[selected]
            Text("\(row.recordedAt.formatted(.australian(.abbreviated, .omitted))): \(row.kilograms.formatted()) kg, \(days)-day average \(averages[selected].formatted(.number.precision(.fractionLength(1)))) kg")
                .font(.footnote).numeric()
                .accessibilityIdentifier("physique.selectedWeight")
        }
        AdaptiveRow(spacing: 16, alignment: .center) {
            Menu {
                Picker("Average", selection: $days) {
                    ForEach([7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
                }
            } label: {
                HStack(spacing: 6) {
                    Capsule().fill(accent.accent).frame(width: 14, height: 3)
                    Text("\(days)-day average")
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                }
                .foregroundStyle(accent.accent).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Average over \(days) days")
            .accessibilityIdentifier("physique.averageDays")
            HStack(spacing: 6) {
                Circle().fill(DashboardStyle.secondary).frame(width: 6, height: 6)
                Text("Weigh-ins")
            }
            if targetWeight > 0 {
                HStack(spacing: 6) {
                    Rectangle().fill(DashboardStyle.secondary).frame(width: 14, height: 1.5)
                    Text("Goal")
                }
            }
        }
        .font(.footnote).foregroundStyle(DashboardStyle.secondary)
        .padding(.vertical, -8)
    }
}

private struct PendingPhoto: Identifiable {
    let id = UUID()
    let pose: String
    let data: Data
    let date: Date
}

private struct PoseTile: View {
    let pose: String
    let latest: ProgressPhoto?
    let isUnlocked: Bool
    let save: (Data, Date) -> Void
    let failed: () -> Void
    @State private var selected: PhotosPickerItem?
    @State private var importing = false
    @State private var capturing = false
    @State private var cameraDenied = false
    @State private var guide: UIImage?
    @State private var choosingPhoto = false
    @State private var preview: UIImage?
    @State private var previewID: UUID?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Namespace private var photo

    var body: some View {
        VStack(spacing: 6) {
            if let latest {
                NavigationLink {
                    PhotoViewer(id: latest.id, isUnlocked: isUnlocked)
                        .navigationTransition(.zoom(sourceID: latest.id, in: photo))
                } label: {
                    picture.matchedTransitionSource(id: latest.id, in: photo)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("\(pose), \(latest.date.formatted(.australian(.abbreviated, .omitted)))")
                .accessibilityHint("Opens the photo")
            } else {
                addMenu { picture }.accessibilityLabel("Add \(pose) photo")
            }
            VStack(spacing: 0) {
                Text(pose).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                if let latest {
                    Text(latest.date.formatted(.australian.day().month(.abbreviated))).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                }
            }
            .accessibilityHidden(true)
            if latest != nil {
                addMenu {
                    Label("Add", systemImage: "plus").font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .padding(.top, -6)
                .accessibilityLabel("Add \(pose) photo")
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $selected, matching: .images)
        .onChange(of: selected) { _, item in
            guard let item else { return }
            importing = true
            Task {
                defer { importing = false; selected = nil }
                guard let data = try? await item.loadTransferable(type: Data.self) else { failed(); return }
                let converted = await Task.detached(priority: .userInitiated) { ProgressPhotoImage.jpeg(from: data) }.value
                guard let jpeg = converted else { failed(); return }
                save(jpeg, ProgressPhotoImage.captureDate(from: data) ?? .now)
            }
        }
        .task(id: latest?.id) {
            // Decoded once per photo, after the screen has drawn, instead of on every redraw.
            guard let latest else { preview = nil; previewID = nil; return }
            guard previewID != latest.id else { return }
            let id = latest.id
            let image = await ProgressPhotoImage.load(id, pixels: 384, from: context.container)
            guard !Task.isCancelled else { return }
            preview = image
            previewID = id
        }
        .fullScreenCover(isPresented: $capturing) {
            ProgressPhotoCamera(reference: scenePhase == .active ? guide : nil) { image in
                capturing = false
                guide = nil
                if let image {
                    if let jpeg = ProgressPhotoImage.jpeg(from: image) { save(jpeg, .now) } else { failed() }
                }
            }
            .ignoresSafeArea()
        }
        .alert("Camera access is off", isPresented: $cameraDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow \(AppEdition.name) to use the camera in iPhone Settings, or choose an existing photo.")
        }
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: DashboardStyle.radius(12))
        return Color.clear.aspectRatio(3 / 4, contentMode: .fit)
            .background(DashboardStyle.field)
            .overlay {
                if importing || (latest != nil && preview == nil) {
                    ProgressView()
                } else if let preview, latest != nil {
                    Image(uiImage: preview).resizable().scaledToFill()
                } else {
                    Image(systemName: "camera").font(.title2).foregroundStyle(DashboardStyle.accent)
                }
            }
            .clipShape(shape).contentShape(shape)
    }

    private func addMenu<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        Menu {
            Button("Choose a photo", systemImage: "photo.on.rectangle") { choosingPhoto = true }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Take a photo", systemImage: "camera") { openCamera(guide: false) }
                if latest != nil {
                    Button("Line up with the last one", systemImage: "person.crop.rectangle") { openCamera(guide: true) }
                }
            }
        } label: { label() }
        .disabled(importing)
    }

    private func openCamera(guide wanted: Bool) {
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                cameraDenied = true
                return
            }
            if wanted, let id = latest?.id {
                guide = await ProgressPhotoImage.load(id, pixels: 1200, from: context.container)
            } else {
                guide = nil
            }
            capturing = true
        }
    }
}

/// A photo on Compare photos. A placeholder holds its place while the picture is decoded.
private struct ComparisonPhoto: View {
    let id: UUID
    @Environment(\.modelContext) private var context
    @State private var image: UIImage?
    @State private var shownID: UUID?

    var body: some View {
        // The state can still hold the picture chosen before this one.
        let current = shownID == id ? image : ProgressPhotoImage.cached(id, pixels: 1200)
        Group {
            if let current {
                Image(uiImage: current).resizable().scaledToFit().accessibilityLabel("Progress photo")
            } else {
                RoundedRectangle(cornerRadius: DashboardStyle.radius(8)).fill(DashboardStyle.field)
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .overlay {
                        if shownID == id {
                            Label("Couldn’t show this photo", systemImage: "photo")
                                .font(.caption).foregroundStyle(DashboardStyle.secondary).padding(8)
                        } else {
                            ProgressView()
                        }
                    }
            }
        }
        .task(id: id) {
            let loaded = await ProgressPhotoImage.load(id, pixels: 1200, from: context.container)
            guard !Task.isCancelled else { return }
            image = loaded
            shownID = id
        }
    }
}

/// One photo, full width. It hides itself like the rest of the photos when they are locked.
private struct PhotoViewer: View {
    @Environment(\.readAgain) private var readAgain
    let id: UUID
    let isUnlocked: Bool
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]

    var body: some View {
        let photo = photos.first { $0.id == id }
        ScrollView {
            if _photos.fetchError != nil { ReadFailure(what: "this photo", retry: readAgain).padding(16) }
            if let photo, !lockPhotos || (isUnlocked && scenePhase == .active) {
                VStack(alignment: .leading, spacing: 10) {
                    ComparisonPhoto(id: photo.id).clipShape(RoundedRectangle(cornerRadius: DashboardStyle.radius(16)))
                    if let kg = photo.kilograms { Text("\(kg.formatted()) kg").font(.title3.weight(.bold)).numeric() }
                    Text(photo.date.formatted(.australian(.complete, .omitted))).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                }
                .padding(16)
            }
        }
        .background(DashboardStyle.canvas)
        .solidTitleArea(title: photo?.pose ?? "Photo")
        .navigationTitle(photo?.pose ?? "Photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let photo { ToolbarItem(placement: .topBarTrailing) { PhotoOptions(photos: [photo]) { dismiss() } } }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background && lockPhotos { dismiss() } }
    }
}

/// Change a photo's date or delete it, away from where a slip could do harm.
private struct PhotoOptions: View {
    let photos: [ProgressPhoto]
    var deleted: () -> Void = {}
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing: ProgressPhoto?
    @State private var deleting: ProgressPhoto?
    @State private var failed = false

    var body: some View {
        Menu {
            ForEach(photos) { photo in
                Section(photos.count > 1 ? name(photo) : "") {
                    Button("Change date", systemImage: "calendar") { editing = photo }
                    Button("Delete photo", systemImage: "trash", role: .destructive) { deleting = photo }
                }
            }
        } label: {
            Label("Photo options", systemImage: "ellipsis.circle")
        }
        .confirmationDialog("Delete this progress photo?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { photo in
            Button("Delete \(name(photo))", role: .destructive) {
                context.delete(photo)
                do {
                    try context.save()
                    deleted()
                } catch {
                    context.rollback()
                    failed = true
                }
            }
        } message: { _ in Text("It can only come back from a backup.") }
        .sheet(item: $editing) { photo in
            ProgressPhotoDateEditor(date: photo.date, title: "Edit photo date") { date in
                photo.date = date
                do {
                    try context.save()
                    return true
                } catch {
                    context.rollback()
                    return false
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                deleting = nil
                if lockPhotos { editing = nil }
            }
        }
        .alert("Couldn’t delete photo", isPresented: $failed) { Button("OK") {} }
    }

    private func name(_ photo: ProgressPhoto) -> String {
        "\(photo.pose), \(photo.date.formatted(.australian.day().month(.abbreviated)))"
    }
}

struct PhotoHistory: View {
    let isUnlocked: Bool
    var body: some View { Rereadable { PhotoComparison(isUnlocked: isUnlocked) } }
}

private struct PhotoComparison: View {
    let isUnlocked: Bool
    @Environment(\.readAgain) private var readAgain
    @AppStorage(PhotoPrivacy.preference) private var lockPhotos = false
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]
    @State private var reLocked = false
    @State private var left: UUID?
    @State private var right: UUID?
    @State private var overlay = false
    @State private var opacity = 0.5

    private var showing: Bool { !lockPhotos || (isUnlocked && !reLocked && scenePhase == .active) }

    /// Opens on the newest pose that has two photos, its first beside its latest.
    private var pair: (before: ProgressPhoto?, after: ProgressPhoto?) {
        let poses = photos.map(\.pose)
        let counts = Dictionary(poses.map { ($0, 1) }, uniquingKeysWith: +)
        let pose = poses.first { counts[$0, default: 0] > 1 } ?? poses.first
        let same = zip(photos, poses).filter { $0.1 == pose }.map(\.0)
        return (photos.first { $0.id == left } ?? same.last, photos.first { $0.id == right } ?? same.first)
    }

    var body: some View {
        let pair = self.pair
        Group {
            if !showing {
                ContentUnavailableView("Photos locked", systemImage: "lock", description: Text("Go back to unlock your photos."))
            } else if _photos.fetchError != nil {
                ScrollView { ReadFailure(what: "your photos", retry: readAgain).padding(16) }
            } else if photos.isEmpty {
                ContentUnavailableView("No progress photos", systemImage: "photo", description: Text("Add one on the Physique tab."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Comparison", selection: $overlay) {
                            Text("Side by side").tag(false)
                            Text("Overlay").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if overlay {
                            ZStack {
                                comparisonImage(pair.before)
                                comparisonImage(pair.after).opacity(opacity)
                            }
                            Slider(value: $opacity).accessibilityLabel("Overlay opacity")
                        }
                        HStack(alignment: .top, spacing: 8) {
                            column($left, photo: pair.before, label: "Earlier photo")
                            column($right, photo: pair.after, label: "Later photo")
                        }
                        if let summary = summary(pair.before, pair.after) {
                            Panel {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(summary).font(.headline)
                                    if pair.before?.pose == pair.after?.pose, let pose = pair.after?.pose {
                                        Text("\(pose) pose").font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(DashboardStyle.canvas)
        .solidTitleArea(title: "Compare")
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showing {
                ToolbarItem(placement: .topBarTrailing) {
                    PhotoOptions(photos: [pair.before, pair.after].compactMap { $0 }.reduce(into: []) { list, photo in
                        if !list.contains(where: { $0.id == photo.id }) { list.append(photo) }
                    })
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { reLocked = true } }
    }

    @ViewBuilder private func comparisonImage(_ photo: ProgressPhoto?) -> some View {
        if let photo { ComparisonPhoto(id: photo.id).clipShape(RoundedRectangle(cornerRadius: DashboardStyle.radius(16))) }
    }

    private func column(_ selection: Binding<UUID?>, photo: ProgressPhoto?, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !overlay { comparisonImage(photo) }
            Menu {
                Picker(label, selection: Binding(get: { photo?.id }, set: { selection.wrappedValue = $0 })) {
                    ForEach(photos) { item in
                        Text("\(item.pose), \(item.date.formatted(.australian(.abbreviated, .omitted)))").tag(Optional(item.id))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(photo.map { $0.date.formatted(.australian.day().month(.abbreviated).year(.twoDigits)) } ?? "Choose")
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("\(label), \(photo?.date.formatted(.australian(.long, .omitted)) ?? "none")")
            if let photo {
                Text(photo.kilograms.map { "\(photo.pose), \($0.formatted()) kg" } ?? photo.pose)
                    .font(.subheadline).foregroundStyle(DashboardStyle.secondary).numeric()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func summary(_ before: ProgressPhoto?, _ after: ProgressPhoto?) -> String? {
        guard let before, let after, let from = before.kilograms, let to = after.kilograms, before.id != after.id else { return nil }
        let days = abs(Calendar.current.dateComponents([.day], from: before.date, to: after.date).day ?? 0)
        let time = days < 14 ? "\(days) \(days == 1 ? "day" : "days")" : "\(days / 7) weeks"
        let change = to - from
        if abs(change) < 0.05 { return "Same weight, \(time) apart" }
        return "\(abs(change).formatted(.number.precision(.fractionLength(1)))) kg \(change < 0 ? "lighter" : "heavier") over \(time)"
    }
}

private struct MeasurementHistoryView: View {
    let site: String
    var body: some View { Rereadable { MeasurementList(site: site) } }
}

private struct MeasurementList: View {
    let site: String
    @Environment(\.readAgain) private var readAgain
    @Environment(\.modelContext) private var context
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var rows: [BodyMeasurement]
    @State private var editing: BodyMeasurement?
    @State private var adding = false
    @State private var deleting: BodyMeasurement?
    @State private var failed = false

    init(site: String) {
        self.site = site
        let name = site
        _rows = Query(filter: #Predicate<BodyMeasurement> { $0.site == name },
                      sort: [SortDescriptor(\BodyMeasurement.date, order: .reverse)])
    }

    /// Changes when an entry is added, corrected or deleted.
    private var logged: [Double] { rows.flatMap { [$0.date.timeIntervalSince1970, $0.value] } }

    var body: some View {
        let unit = MeasurementSite.unit(site)
        ThemedList {
            if rows.count > 1 {
                Section {
                    TrendPlot(points: rows.reversed().map { TrendPoint(date: $0.date, value: $0.value) },
                              color: accent.accent, unit: unit, label: site, height: 180)
                        .reshapes("\(logged)", reduce: reduceMotion)
                        .animation(Motion.landed(reduceMotion), value: logged)
                }
            }
            Section {
                if _rows.fetchError != nil {
                    ReadFailure(what: "these entries", retry: readAgain).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                } else if rows.isEmpty { Text("No entries.").foregroundStyle(DashboardStyle.secondary) }
                ForEach(rows) { row in
                    Button {
                        editing = row
                    } label: {
                        ValueRow(row.date.formatted(.australian(.abbreviated, .omitted)),
                                       value: "\(row.value.formatted()) \(unit)")
                            .foregroundStyle(.primary)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = row }
                        Button("Edit", systemImage: "pencil") { editing = row }
                    }
                }
            } footer: {
                Note("Tap an entry to edit it, or swipe left to delete.")
            }
        }
        .navigationTitle(site)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add", systemImage: "plus") { adding = true }
            }
        }
        .sheet(item: $editing) { MeasurementEditor(entry: $0) }
        .sheet(isPresented: $adding) { MeasurementEditor(site: site) }
        .confirmationDialog("Delete this measurement?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { row in
            Button("Delete \(row.value.formatted()) \(unit)", role: .destructive) {
                context.delete(row)
                do { try context.save() } catch { context.rollback(); failed = true }
            }
        }
        .alert("Couldn’t delete measurement", isPresented: $failed) { Button("OK") {} }
    }
}

private struct MeasurementEditor: View {
    var entry: BodyMeasurement? = nil
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var site: String
    @State private var input = ""
    @State private var date = Date.now
    @State private var failed = false

    init(entry: BodyMeasurement? = nil, site: String? = nil) {
        self.entry = entry
        _site = State(initialValue: entry?.site ?? site ?? MeasurementSite.all.first ?? "Waist")
        _input = State(initialValue: entry.map { $0.value.formatted(.number.grouping(.never)) } ?? "")
        _date = State(initialValue: entry?.date ?? .now)
    }

    private var value: Double? {
        guard let n = Double(input.replacingOccurrences(of: ",", with: ".")), n.isFinite, n > 0,
              site != "Body fat" || n <= 100 else { return nil }
        return n
    }

    var body: some View {
        let sites = MeasurementSite.all.contains(site) ? MeasurementSite.all : MeasurementSite.all + [site]
        NumberSheet(title: entry == nil ? "Add measurement" : "Edit measurement", text: $input,
                    label: "\(site) in \(site == "Body fat" ? "percent" : "centimetres")", unit: MeasurementSite.unit(site),
                    saveTitle: entry == nil ? "Save measurement" : "Save changes", canSave: value != nil, save: save) {
            MenuRow(title: "Measurement", selection: $site) {
                ForEach(sites, id: \.self) { Text($0).tag($0) }
            }
            .disabled(entry != nil)
            Divider()
            DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
        }
        .alert("Couldn’t save measurement", isPresented: $failed) { Button("OK") {} }
    }

    private func save() {
        guard let value else { return }
        let row = entry ?? BodyMeasurement(site: site, value: value)
        if entry == nil { context.insert(row) }
        row.value = value
        row.date = date
        do {
            try context.save()
            Haptic.tap()
            dismiss()
        } catch {
            context.rollback()
            failed = true
        }
    }
}
