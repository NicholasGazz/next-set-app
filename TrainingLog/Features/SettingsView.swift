import SwiftUI
import SwiftData

/// Everything that isn't part of training day to day, opened from the gear on Home.
struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(SecretMode.preference) private var secretMode = false
    @AppStorage(BackupAge.key) private var lastBackup = 0.0
    @AppStorage(BackupSetting.warnings) private var backupWarnings = true
    @State private var confirmRebuild = false
    @State private var rebuilding = false
    @State private var refreshed = false
    @Query private var plans: [TrainingPlan]
    @AppStorage(TrainingReminder.enabledKey) private var reminder = false
    @AppStorage(TrainingReminder.hourKey) private var reminderHour = 17
    @AppStorage(TrainingReminder.minuteKey) private var reminderMinute = 0
    @State private var refreshFailed = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    private var reminderTime: String {
        guard reminder, let time = Calendar.current.date(bySettingHour: reminderHour, minute: reminderMinute, second: 0, of: .now) else { return "Off" }
        return time.formatted(.australian(.omitted, .shortened))
    }

    /// An icon and a name, with what it's set to at the far end.
    private func row(_ title: String, _ icon: String, value: String = "") -> some View {
        Label { ValueRow(title, value: value) } icon: { Image(systemName: icon) }
            .accessibilityElement(children: .combine)
    }

    var body: some View {
        ThemedList {
            Section(heading: "Training") {
                NavigationLink { PlannerView() } label: { row("Program days", "calendar", value: _plans.fetchError == nil ? "\(plans.count)" : "") }
                NavigationLink { ExerciseLibrary() } label: { Label("Exercise library", systemImage: "list.bullet") }
                NavigationLink { TrainingReminderView() } label: { row("Training reminder", "bell", value: reminderTime) }
            }
            Section(heading: "Customise") {
                NavigationLink { AppearanceSettingsView() } label: { Label("Look and feel", systemImage: "paintbrush") }
                NavigationLink { HomeLayoutView() } label: { Label("Home layout", systemImage: "square.grid.2x2") }
                NavigationLink { LoggingSettingsView() } label: { Label("Logging", systemImage: "square.and.pencil") }
                NavigationLink { StatsSettingsView() } label: { Label("Stats and records", systemImage: "chart.xyaxis.line") }
                Toggle(isOn: $secretMode) { Label("Secret mode", systemImage: "theatermasks") }
            }
            Section {
                NavigationLink { BackupView() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        row("Backup", "externaldrive", value: lastBackup > 0 ? BackupAge.ago(lastBackup).capitalizedFirst : "Never")
                        if backupWarnings, BackupAge.due(lastBackup) {
                            Label(lastBackup == 0 ? "No full backup yet" : "Over a week old", systemImage: "exclamationmark.circle")
                                .font(.footnote).foregroundStyle(DashboardStyle.caution)
                        }
                    }
                }
                NavigationLink { HealthSettingsView() } label: { Label("Apple Health", systemImage: "heart") }
                Button {
                    confirmRebuild = true
                } label: {
                    HStack {
                        row("Refresh stats", "arrow.clockwise", value: rebuilding ? "Refreshing…" : refreshed ? "Up to date" : "")
                        if rebuilding { ProgressView() }
                    }
                }
                .foregroundStyle(.primary)
                .disabled(rebuilding)
            } header: {
                ListHeading("Your data")
            } footer: {
                Note("Refresh stats reads every saved workout again. Use it if a number looks wrong. Your workouts aren’t changed.")
            }
            Section {
                ValueRow("Version", value: version)
                ValueRow("App signing", value: AppSigning.current.rawValue)
                Link(destination: URL(string: "https://repdb.co")!) {
                    HStack(spacing: 8) {
                        ValueRow("Exercise names", value: "RepDB")
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(DashboardStyle.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(.primary)
            } header: {
                ListHeading("About")
            } footer: {
                VStack(spacing: 10) {
                    if AppEdition.isBesideNextSet {
                        Note("Next Set 2 is signed with its own ID, so App signing says it doesn’t match. That’s expected. Nothing you log here reaches Next Set, or the other way round.")
                    }
                    Text("Made by Nicholas").font(.footnote).foregroundStyle(DashboardStyle.secondary).frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Refresh stats?", isPresented: $confirmRebuild, titleVisibility: .visible) {
            Button("Refresh stats") { Task { await rebuild() } }
        } message: {
            Text("This can take a few seconds with a long history.")
        }
        .alert("Couldn’t refresh stats", isPresented: $refreshFailed) { Button("OK") {} } message: { Text("Your workouts are unchanged. Try again.") }
    }

    private func rebuild() async {
        rebuilding = true
        refreshed = false
        defer { rebuilding = false }
        let container = context.container
        do {
            try await Task.detached(priority: .userInitiated) {
                try TrainingRepository.rebuildSetTable(container)
            }.value
            DataRevision.shared.bump()
            refreshed = true
            AccessibilityNotification.Announcement("Stats refreshed").post()
        } catch {
            refreshFailed = true
        }
    }
}
