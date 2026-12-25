import SwiftUI
import SwiftData

/// Chooses a program day for each weekday. Any day can be used more than once, or not at all.
struct WeekScheduleView: View {
    @Bindable private var store = Appearance.shared
    @Query(sort: \TrainingPlan.title) private var plans: [TrainingPlan]
    @AppStorage(ProgrammeDayOrder.preferenceKey) private var dayOrder = ""

    var body: some View {
        let list = ProgrammeDayOrder.ordered(plans, preference: dayOrder)
        let first = TrainingWeek.calendar.firstWeekday
        ThemedList {
            Section {
                Toggle("Choose a day for each weekday", isOn: $store.custom.week.on)
                    .accessibilityIdentifier("week.on")
            } footer: {
                Note(store.custom.week.on ? "Home suggests the day you chose for today. Once it’s done or skipped, it moves to the next one."
                                          : "Off: Home suggests your days in order, whatever day you train.")
            }
            if store.custom.week.on {
                Section {
                    ForEach((0..<7).map { (first - 1 + $0) % 7 + 1 }, id: \.self) { weekday in
                        MenuRow(title: WeekScheduleView.names[weekday - 1], selection: choice(weekday, of: list)) {
                            Text("Rest").tag(nil as UUID?)
                            ForEach(list) { Text($0.title).tag(Optional($0.id)) }
                        }
                        .accessibilityIdentifier("week.day.\(weekday)")
                    }
                } header: {
                    ListHeading("Your week")
                } footer: {
                    Note("You can use the same day more than once. All your days stay on Home, so you can still do any of them on any day.")
                }
            }
        }
        .navigationTitle("Weekly schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    static let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// A deleted program day reads as a rest day.
    private func choice(_ weekday: Int, of list: [TrainingPlan]) -> Binding<UUID?> {
        Binding {
            store.custom.week.days[weekday].flatMap { id in list.contains { $0.id == id } ? id : nil }
        } set: { store.custom.week.days[weekday] = $0 }
    }
}
