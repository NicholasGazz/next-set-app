import Foundation

/// A program day for each weekday, for someone who trains to a calendar. Off unless the owner turns it on.
/// Without it, Home suggests the days in order, whatever day it is.
struct WeekSchedule: Codable, Equatable {
    /// How far ahead Skip has moved. Like the skip for days in order, it isn't in backups.
    static let skipKey = "homeWeekSkip"

    var on = false
    /// The program day's ID for each weekday, where 1 is Sunday. A weekday without one is a rest day.
    var days: [Int: UUID] = [:]

    struct Slot: Equatable {
        let planID: UUID
        /// The start of the day it's for.
        let date: Date
    }

    /// The training days in the order the week shows them, leaving out program days that no longer exist.
    func weekdays(_ plans: Set<UUID>, calendar: Calendar) -> [Int] {
        guard on else { return [] }
        return (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter { days[$0].map(plans.contains) ?? false }
    }

    /// What is still to do in the next seven days, soonest first. If all of it is done, what comes after that.
    func upcoming(_ plans: Set<UUID>, logged: [UUID: Date], skipped: Date?, now: Date = .now,
                  calendar: Calendar = TrainingWeek.calendar) -> [Slot] {
        guard on else { return [] }
        let today = calendar.startOfDay(for: now)
        // The week before is read as well, so each day has one before it.
        let slots = (-7...7).compactMap { offset -> Slot? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today),
                  let id = days[calendar.component(.weekday, from: date)], plans.contains(id) else { return nil }
            return Slot(planID: id, date: date)
        }
        let left = slots.indices.filter { index in
            let slot = slots[index]
            guard slot.date >= today else { return false }
            guard index > 0, let last = logged[slot.planID].map(calendar.startOfDay) else { return true }
            if last == slot.date { return false }
            // Done early: since the training day before it, or on that day once it was skipped.
            let before = slots[index - 1]
            let early = last > before.date || (last == before.date && skipped.map { before.date <= $0 } ?? false)
            return before.planID == slot.planID || !early
        }.map { slots[$0] }
        let week = calendar.date(byAdding: .day, value: 7, to: today) ?? today
        let soon = left.filter { $0.date < week }
        return soon.isEmpty ? left : soon
    }

    /// The first day after the one skipped, or the first of all if that was the last.
    static func next(_ upcoming: [Slot], skipped: Date?) -> Slot? {
        upcoming.first { slot in skipped.map { slot.date > $0 } ?? true } ?? upcoming.first
    }

    /// The mark that moves past a day. Skipping the last one clears it, which goes back to the first.
    static func skipping(_ slot: Slot, of upcoming: [Slot]) -> Date? {
        // Midday, so a small change of time zone doesn't move it to another day.
        slot == upcoming.last ? nil : slot.date.addingTimeInterval(43_200)
    }

    mutating func remove(_ planID: UUID) {
        days = days.filter { $0.value != planID }
    }
}
