import Foundation
import SwiftData

enum ProgrammeDayOrder {
    static let preferenceKey = "programmeDayOrder"

    static func ordered(_ plans: [TrainingPlan], preference: String) -> [TrainingPlan] {
        let byID = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
        var seen = Set<UUID>()
        let saved = preference.split(separator: ",").compactMap { token -> TrainingPlan? in
            guard let id = UUID(uuidString: String(token)), let plan = byID[id],
                  seen.insert(id).inserted else { return nil }
            return plan
        }
        return saved + plans.filter { !seen.contains($0.id) }
    }

    static func preference(_ plans: [TrainingPlan]) -> String {
        plans.map { $0.id.uuidString }.joined(separator: ",")
    }

    static func remove(_ plan: TrainingPlan, from cycles: [ProgrammeCycle], context: ModelContext) throws {
        do {
            for cycle in cycles {
                let slots = try cycle.slots()
                let remaining = slots.filter { $0.planID != plan.id }
                if remaining.count == slots.count { continue }
                if remaining.isEmpty { context.delete(cycle) }
                else { cycle.assignments = try JSONEncoder().encode(remaining) }
            }
            let dayID = plan.id
            context.delete(plan)
            try context.save()
            DayEntryDraft.clear(dayID)
        } catch {
            context.rollback()
            throw error
        }
    }
}
