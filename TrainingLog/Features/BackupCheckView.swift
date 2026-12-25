import SwiftUI

struct BackupCheck: Hashable {
    let name: String
    /// Nil if the file can't be restored.
    let report: BackupReport?
    let problem: String?
}

/// The result of reading a whole backup file without restoring it.
struct BackupCheckView: View {
    let check: BackupCheck
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: DashboardStyle.space(14)) {
                if let report = check.report {
                    result(title: "This backup can be restored", icon: "checkmark.circle", colour: DashboardStyle.record,
                           text: report.count(.photos) > 0
                               ? "Every record and photo was read. Nothing on your phone was changed."
                               : "Every record was read. Nothing on your phone was changed.")
                    contents(report)
                    comparison(report)
                } else {
                    result(title: "This backup can’t be restored", icon: "xmark.circle", colour: DashboardStyle.destructive,
                           text: (check.problem ?? "The file couldn’t be read.") + " Nothing on your phone was changed.")
                }
                Button("Done") { dismiss() }.buttonStyle(DashboardAction())
            }
            .padding(16)
        }
        .background(DashboardStyle.canvas)
        .navigationTitle("Backup check")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func result(title: String, icon: String, colour: Color, text: String) -> some View {
        Panel {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(colour).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    DashboardHeading(title: title)
                    Text(text).font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                }
            }
        }
    }

    private func contents(_ report: BackupReport) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: 3) {
                DashboardHeading(title: "In this backup")
                Text(report.created?.formatted(.australian(.complete, .shortened)) ?? check.name)
                    .font(.footnote).foregroundStyle(DashboardStyle.secondary)
            }
            ForEach(report.rows) { row in
                line(row.kind.rawValue, "\(row.count)")
            }
            line("App settings", report.hasSettings ? "Included" : "Not included")
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value).fontWeight(.semibold).numeric()
        }
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ report: BackupReport) -> some View {
        let missing = report.rows.filter { $0.missing > 0 }
        return Panel {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: missing.isEmpty ? "checkmark" : "exclamationmark.triangle")
                    .foregroundStyle(missing.isEmpty ? DashboardStyle.record : DashboardStyle.caution)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(missing.isEmpty ? "Has every record on this phone" : "Some records on this phone aren’t in the file")
                        .font(.headline)
                    Text(missing.isEmpty ? "Changes made to a record after the backup aren’t compared."
                                         : missing.map { $0.kind.counted($0.missing) }.joined(separator: ", ") + ".")
                        .font(.subheadline).foregroundStyle(DashboardStyle.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Shown on Home only when the last full backup is over a week old, or there has never been one.
struct BackupWarningCard: View {
    @Environment(\.modelContext) private var context
    @AppStorage(BackupAge.key) private var lastBackup = 0.0
    @AppStorage(BackupSetting.warningHidden) private var hiddenUntil = 0.0
    @AppStorage(BackupSetting.warnings) private var warnings = true
    @State private var message: String?
    @State private var showingBackup = false

    nonisolated static func shows(last: Double, hiddenUntil: Double, now: Date = .now) -> Bool {
        BackupAge.due(last, now: now) && now.timeIntervalSince1970 >= hiddenUntil
    }

    var body: some View {
        if warnings, Self.shows(last: lastBackup, hiddenUntil: hiddenUntil) { card }
    }

    private var card: some View {
        let service = BackupService.shared
        return Panel(inset: 10) {
            HStack(spacing: 4) {
                Button {
                    if service.hasFolder { Task { await backUp() } } else { showingBackup = true }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(DashboardStyle.caution)
                            .frame(width: 32, height: 32)
                            .background(DashboardStyle.field, in: RoundedRectangle(cornerRadius: DashboardStyle.radius(9)))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lastBackup > 0 ? "No backup for \(BackupAge.days(lastBackup)) days" : "No backup yet").font(.body.weight(.semibold))
                                .foregroundStyle(Color.primary)
                            Text(detail(service)).font(.footnote).foregroundStyle(DashboardStyle.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .disabled(service.running)
                .accessibilityIdentifier("home.backup")
                Button {
                    hiddenUntil = Date.now.addingTimeInterval(3 * 86400).timeIntervalSince1970
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(DashboardStyle.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Hide for three days")
            }
            .buttonStyle(PressStyle())
        }
        .navigationDestination(isPresented: $showingBackup) { BackupView() }
        .alert("Backup not saved", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: { Text(message ?? "") }
    }

    private func detail(_ service: BackupService) -> String {
        if service.running { return "Backing up…" }
        if let problem = service.problem { return problem }
        return service.hasFolder ? "Tap to back up now" : "Tap to set up backups"
    }

    private func backUp() async {
        guard await unlocked() else { return }
        await BackupService.shared.backUp(context.container)
    }

    private func unlocked() async -> Bool {
        if await BackupService.shared.unlockPhotosIfNeeded() { return true }
        message = "Unlock your photos to include them, or turn off Include photos in Settings, Backup."
        return false
    }
}
