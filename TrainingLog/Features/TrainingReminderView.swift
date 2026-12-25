import SwiftUI
import UserNotifications

/// The repeating training reminder on this iPhone.
enum TrainingReminder {
    static let enabledKey = "nextSetReminderEnabled"
    static let hourKey = "nextSetReminderHour"
    static let minuteKey = "nextSetReminderMinute"
    static let dayKey = "nextSetReminderDay"
    private static let identifier = "next-set-training-reminder"
    /// The name reminders were scheduled under up to 2.1.
    private static let oldIdentifier = "knurlmark-training-reminder"

    /// Replaces the reminder. `weekday` 0 repeats every day. Returns false if notifications aren't allowed.
    static func schedule(hour: Int, minute: Int, weekday: Int) async throws -> Bool {
        let centre = UNUserNotificationCenter.current()
        guard try await centre.requestAuthorization(options: [.alert, .sound]) else { return false }
        var time = DateComponents(hour: hour, minute: minute)
        if weekday != 0 { time.weekday = weekday }
        let content = UNMutableNotificationContent()
        content.title = AppEdition.name
        content.body = "Time for your planned training."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)
        try await centre.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        return true
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier, oldIdentifier])
    }

    /// Moves a reminder scheduled by an earlier version to the new name, so it doesn't fire twice.
    static func moveOldRequest() async {
        let centre = UNUserNotificationCenter.current()
        guard let old = await centre.pendingNotificationRequests().first(where: { $0.identifier == oldIdentifier }) else { return }
        do {
            try await centre.add(UNNotificationRequest(identifier: identifier, content: old.content, trigger: old.trigger))
            centre.removePendingNotificationRequests(withIdentifiers: [oldIdentifier])
        } catch {
            // The old reminder still works. The next launch tries again.
        }
    }
}

struct TrainingReminderView: View {
    @AppStorage(TrainingReminder.enabledKey) private var enabled = false
    @AppStorage(TrainingReminder.hourKey) private var hour = 17
    @AppStorage(TrainingReminder.minuteKey) private var minute = 0
    @AppStorage(TrainingReminder.dayKey) private var weekday = 0
    @Environment(\.openURL) private var openURL
    @State private var notAllowed = false
    @State private var failed = false
    private let weekdays = [(2, "Monday"), (3, "Tuesday"), (4, "Wednesday"), (5, "Thursday"),
                            (6, "Friday"), (7, "Saturday"), (1, "Sunday")]

    private struct Choice: Equatable {
        let on: Bool
        let hour: Int
        let minute: Int
        let weekday: Int
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        } set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            hour = parts.hour ?? 17
            minute = parts.minute ?? 0
        }
    }

    var body: some View {
        ThemedForm {
            Section {
                Toggle("Remind me to train", isOn: $enabled).accessibilityIdentifier("reminder.on")
                if enabled {
                    DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                    Picker("Repeat", selection: $weekday) {
                        Text("Every day").tag(0)
                        ForEach(weekdays.indices, id: \.self) { index in
                            Text(weekdays[index].1).tag(weekdays[index].0)
                        }
                    }
                }
            } footer: {
                Note(enabled ? "Changes save by themselves." : "A notification on this iPhone, every day or once a week.")
            }
        }
        .navigationTitle("Training reminder")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: Choice(on: enabled, hour: hour, minute: minute, weekday: weekday)) { _, choice in
            if !choice.on { TrainingReminder.cancel() }
        }
        // Waits for the time wheel to settle, then replaces the reminder.
        .task(id: Choice(on: enabled, hour: hour, minute: minute, weekday: weekday)) {
            guard enabled, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            await save()
        }
        .alert("Notifications are off", isPresented: $notAllowed) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Allow notifications for \(AppEdition.name), then turn the reminder on again.")
        }
        .alert("Reminder not saved", isPresented: $failed) { Button("OK") {} } message: { Text("Try turning it on again.") }
    }

    private func save() async {
        do {
            if try await !TrainingReminder.schedule(hour: hour, minute: minute, weekday: weekday) {
                enabled = false
                notAllowed = true
            }
        } catch {
            enabled = false
            failed = true
        }
    }
}
