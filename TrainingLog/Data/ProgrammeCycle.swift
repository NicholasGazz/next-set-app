import Foundation
import SwiftData

enum TrainingSchemaV4: VersionedSchema {
    static var versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] { TrainingSchemaV3.models + [ProgrammeCycle.self] }
}

struct CycleSlot: Codable, Hashable {
    var planID: UUID
    var day: Int
}

@Model
final class ProgrammeCycle {
    @Attribute(.unique) var id: UUID
    var name: String
    var start: Date
    var length: Int
    var assignments: Data
    var end: Date?

    init(name: String, start: Date, length: Int, slots: [CycleSlot]) throws {
        id = UUID()
        self.name = name
        self.start = start
        self.length = length
        assignments = try JSONEncoder().encode(slots)
    }

    func slots() throws -> [CycleSlot] { try JSONDecoder().decode([CycleSlot].self, from: assignments) }

    func day(on date: Date, calendar: Calendar = .current) -> Int? {
        let today = calendar.startOfDay(for: date)
        guard length > 0, end.map({ today <= calendar.startOfDay(for: $0) }) ?? true,
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: today).day,
              days >= 0 else { return nil }
        return days % length + 1
    }

    static func scheduled(on date: Date, plans: [TrainingPlan], cycles: [ProgrammeCycle], calendar: Calendar = .current) -> [TrainingPlan] {
        var assigned = Set<UUID>()
        var due = Set<UUID>()
        for cycle in cycles {
            let slots = (try? cycle.slots()) ?? []
            assigned.formUnion(slots.map(\.planID))
            if let day = cycle.day(on: date, calendar: calendar) {
                due.formUnion(slots.filter { $0.day == day }.map(\.planID))
            }
        }
        let weekday = calendar.component(.weekday, from: date)
        return plans.filter { due.contains($0.id) || (!assigned.contains($0.id) && $0.weekday == weekday) }
    }
}
