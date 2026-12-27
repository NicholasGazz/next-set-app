import Foundation
import SwiftData

/// One set on the logging screen: saved in the workout, or still being entered.
struct DayRow: Identifiable, Equatable {
    var set: LoggedSet
    /// Its place in the exercise. Last time and best are compared place by place.
    var slot: Int
    var saved = false
    /// The weight the row opened at.
    var opened = ""
    var id: UUID { self.set.id }

    /// Something has been entered that isn't saved yet.
    var isChanged: Bool {
        !saved && (!set.reps.isEmpty || set.weight != opened || set.kind != .working || set.rir != nil)
    }
}

/// One exercise on the logging screen.
struct DayCard: Identifiable, Equatable {
    /// The exercise as it goes into the workout. Its sets are in `rows`.
    var movement: WorkoutExercise
    var rows: [DayRow]
    /// Another exercise has taken over, so this one only shows what was saved.
    var ended = false
    var inProgram = true
    /// The note already stored for this workout, or the program's.
    var openedNotes = ""
    let id: UUID

    var planned: Int { movement.targetSets ?? 0 }
    var savedRows: [DayRow] { rows.filter(\.saved) }
    /// Every set is saved. An exercise that was swapped away from only holds saved sets, so it doesn't count.
    var isFinished: Bool { !ended && !rows.isEmpty && rows.allSatisfy(\.saved) }

    func isExtra(_ row: DayRow) -> Bool { !ended && planned > 0 && row.slot >= planned }

    /// Where a card that isn't part of the program came from.
    var origin: String? {
        let place = inProgram ? "in the program too" : "today only"
        if let name = movement.replacesName { return "In place of \(name) · \(place)" }
        if movement.addedForDay == true { return "Added · \(place)" }
        return inProgram || ended ? nil : "No longer in the program"
    }

    var isChanged: Bool {
        !ended && (movement.notes != openedNotes || rows.contains { !$0.saved && ($0.isChanged || isExtra($0)) })
    }

    /// The unsaved rows by place, as the draft stores them. Saved places are left blank.
    fileprivate var entry: WorkoutExercise {
        var copy = movement
        let waiting = Dictionary(rows.filter { !$0.saved }.map { ($0.slot, $0.set) }, uniquingKeysWith: { first, _ in first })
        let count = max(planned, (waiting.keys.max() ?? -1) + 1)
        copy.sets = (0..<count).map { slot in
            waiting[slot] ?? LoggedSet(weight: rows.last { $0.slot == slot }?.set.weight ?? "", metric: movement.metric)
        }
        return copy
    }
}

/// Everything the logging screen holds for one program day. It is always built from the program, the
/// saved workout and the draft, so a day looks the same when it is reopened.
struct DaySheet {
    var cards: [DayCard] = []
    /// Exercises added or swapped in for this workout.
    var today: [WorkoutExercise] = []
    var sessionID = UUID()
    /// When the workout began. Nil until its first set is saved.
    var workoutDate: Date?
    /// When reps were first typed, for a workout that has no saved sets yet.
    var startedAt: Date?
    /// For entries recovered from an earlier day, when they were typed. They are saved with that time.
    var recordedAt: Date?
    var history: [UUID: SetHistory] = [:]
    var previous: [UUID: [LoggedSet]] = [:]
    var program: [PlanMovement] = []

    // MARK: Reading

    static func load(_ plan: TrainingPlan, separately: Bool = false, defaults: UserDefaults = .standard,
                     in context: ModelContext) throws -> DaySheet {
        let calendar = Calendar.current
        let planned = try plan.items()
        guard planned.allSatisfy({ (1...PlanMovement.maxSets).contains($0.sets) }) else { throw CocoaError(.fileReadCorruptFile) }
        let latest = try separately ? nil : SessionEntry.latest(for: plan.id, on: .now, in: context)
        var draft = DayEntryDraft.read(for: plan.id, defaults: defaults)
        var current = draft?.sessionID ?? latest?.id ?? UUID()
        var workout = try SessionEntry.find(current, in: context)
        if let recovered = draft, let session = workout, recovered.hasReps, !calendar.isDateInToday(session.startedAt) {
            // The app closed after saving these sets and before clearing them from the draft.
            let committed = Set(try session.exercises().flatMap { $0.sets.map(\.id) })
            let typed = recovered.movements.values.flatMap(\.sets).filter { !$0.reps.isEmpty }
            if typed.allSatisfy({ committed.contains($0.id) }) {
                DayEntryDraft.clear(plan.id, defaults: defaults)
                draft = nil
                current = latest?.id ?? UUID()
                workout = latest
            }
        }
        // Extra sets and exercises belong to one workout, so an old draft without reps loses them.
        let isCurrent = draft.map { value in
            value.hasReps || (value.changedAt ?? value.startedAt).map { calendar.isDateInToday($0) } ?? false
        } ?? false

        let logged = try workout?.exercises().filter { $0.sourcePlanID == plan.id && $0.sourceMovementID != nil } ?? []
        let committed = Set(logged.flatMap { $0.sets.map(\.id) })
        var changes: [WorkoutExercise] = []
        for movement in logged + (isCurrent ? draft?.today ?? [] : [])
        where movement.addedForDay == true || movement.replacesMovementID != nil {
            var change = movement
            change.sets = []
            if let i = changes.firstIndex(where: { $0.sourceMovementID == movement.sourceMovementID }) {
                changes[i] = change
            } else {
                changes.append(change)
            }
        }

        var cards = arrange(planned, planID: plan.id, logged: logged, changes: changes)
        let movements = cards.map(\.movement)
        // Recent workouts only, so the screen opens straight away. Best at a load follows.
        let histories = try DayHistory.load(for: movements, in: context, limit: DayHistory.firstViewLimit,
                                            excluding: current, on: plan.id)
        var modes: [UUID: ExerciseMetric] = [:]
        for item in planned where item.deloadPercent == nil { modes[item.id] = item.metric ?? .load }
        let lastHere = try SessionEntry.lastLogged(modes, planID: plan.id, excluding: current, in: context)
        let percent = planned.compactMap(\.deloadPercent).first

        var sheet = DaySheet()
        for i in cards.indices {
            let card = cards[i]
            let past = histories[card.movement.key]?[card.movement.mode]
            sheet.history[card.id] = past?.comparisons ?? SetHistory()
            sheet.previous[card.id] = past?.previous ?? []
            let entry = draft?.movements[card.id].flatMap {
                $0.key == card.movement.key && $0.mode == card.movement.mode ? $0 : nil
            }
            if let entry, entry.notes != card.movement.notes, !card.ended, entry.notes != programNote(card.id, planned) {
                cards[i].movement.notes = entry.notes
            }
            guard !card.ended else { continue }
            let item = planned.first { $0.id == card.id } ?? PlanMovement(
                name: card.movement.name, catalogueID: card.movement.catalogueID, metric: card.movement.metric,
                rule: card.movement.rule, deloadPercent: card.movement.isDeload == true ? percent : nil)
            let taken = Set(card.rows.map(\.slot))
            let count = max(card.planned, isCurrent ? entry?.sets.count ?? 0 : 0)
            for slot in 0..<count where !taken.contains(slot) {
                let opening = ProgrammeEntry.openingWeight(item, row: slot, lastHere: lastHere[card.id] ?? [:],
                                                           past: past?.comparisons ?? SetHistory())
                var set = LoggedSet(weight: card.movement.mode.usesLoad ? opening : "", metric: card.movement.metric)
                if let entry, entry.sets.indices.contains(slot), !committed.contains(entry.sets[slot].id) {
                    set = entry.sets[slot]
                }
                cards[i].rows.append(DayRow(set: set, slot: slot, opened: card.movement.mode.usesLoad ? opening : ""))
            }
            cards[i].rows.sort { $0.slot < $1.slot }
        }

        sheet.cards = cards
        sheet.today = changes
        sheet.sessionID = current
        sheet.workoutDate = workout?.startedAt
        sheet.startedAt = workout == nil ? draft?.startedAt : nil
        if let draft, draft.hasReps, let began = workout?.startedAt ?? draft.startedAt, !calendar.isDateInToday(began) {
            sheet.recordedAt = max(began, draft.changedAt ?? began)
        }
        sheet.program = planned
        return sheet
    }

    private static func programNote(_ id: UUID, _ planned: [PlanMovement]) -> String {
        planned.first { $0.id == id }?.notes ?? ""
    }

    /// The day's exercises in order, with their saved sets. An exercise swapped in follows the one it
    /// replaced, which stays only if it has saved sets. Added exercises come last.
    private static func arrange(_ planned: [PlanMovement], planID: UUID, logged: [WorkoutExercise],
                                changes: [WorkoutExercise]) -> [DayCard] {
        var cards: [DayCard] = []
        var placed = Set<UUID>()
        let groups = Dictionary(grouping: logged, by: { $0.sourceMovementID ?? $0.id })

        func place(_ id: UUID) {
            guard placed.insert(id).inserted else { return }
            let change = changes.first { $0.sourceMovementID == id }
            if let earlier = change?.replacesMovementID { place(earlier) }
            let item = planned.first { $0.id == id }
            let group = groups[id] ?? []
            var movement: WorkoutExercise
            if let item {
                movement = item.exercise(planID: planID)
                if let change {
                    movement.targetSets = change.targetSets
                    movement.addedForDay = change.addedForDay
                    movement.replacesMovementID = change.replacesMovementID
                    movement.replacesName = change.replacesName
                }
            } else if let change {
                movement = change
            } else if let last = group.last {
                movement = last
                movement.targetSets = 0
            } else {
                return
            }
            movement.sets = []
            if movement.rule == nil { movement.rule = ProgressionRule(method: .double) }
            if let last = group.last { movement.notes = last.notes }
            var rows: [DayRow] = []
            for part in group {
                for (position, set) in part.sets.enumerated() where set.completedAt != nil {
                    rows.append(DayRow(set: set, slot: set.programmeSetIndex ?? position, saved: true))
                }
            }
            rows.sort { ($0.slot, $0.set.completedAt ?? .distantPast) < ($1.slot, $1.set.completedAt ?? .distantPast) }
            let next = changes.first { $0.replacesMovementID == id && $0.sourceMovementID != id }?.sourceMovementID
            if next == nil || !rows.isEmpty {
                cards.append(DayCard(movement: movement, rows: rows, ended: next != nil, inProgram: item != nil,
                                     openedNotes: movement.notes, id: id))
            }
            if let next { place(next) }
        }

        for item in planned { place(item.id) }
        for change in changes { if let id = change.sourceMovementID { place(id) } }
        for movement in logged { if let id = movement.sourceMovementID { place(id) } }
        return cards
    }

    // MARK: Storing what isn't saved yet

    /// Keeps unfinished entries. A set that has been saved or deleted is never in the draft.
    func store(for planID: UUID, now: Date = .now, defaults: UserDefaults = .standard) throws {
        let changed = cards.filter(\.isChanged)
        guard !changed.isEmpty || !today.isEmpty else { return DayEntryDraft.clear(planID, defaults: defaults) }
        let movements = Dictionary(changed.map { ($0.id, $0.entry) }, uniquingKeysWith: { first, _ in first })
        try DayEntryDraft(movements: movements, saveLoads: false, sessionID: sessionID, startedAt: startedAt,
                          today: today.isEmpty ? nil : today, changedAt: recordedAt ?? now).store(for: planID, defaults: defaults)
    }

    // MARK: Rows

    var rows: [DayRow] { cards.flatMap(\.rows) }
    /// Every set of the day is saved.
    var isFinished: Bool {
        let rows = rows
        return !rows.isEmpty && rows.allSatisfy(\.saved)
    }
    /// Entered in full, but not saved.
    var waiting: [DayRow] { rows.filter { !$0.saved && $0.set.canComplete } }
    var hasTypedReps: Bool { rows.contains { !$0.saved && !$0.set.reps.isEmpty } }

    private func position(_ id: UUID) -> (card: Int, row: Int)? {
        for (c, card) in cards.enumerated() {
            if let r = card.rows.firstIndex(where: { $0.id == id }) { return (c, r) }
        }
        return nil
    }

    func row(_ id: UUID) -> DayRow? { position(id).map { cards[$0.card].rows[$0.row] } }
    func card(holding id: UUID) -> DayCard? { position(id).map { cards[$0.card] } }

    mutating func edit(_ id: UUID, _ change: (inout LoggedSet) -> Void) {
        guard let at = position(id) else { return }
        change(&cards[at.card].rows[at.row].set)
    }

    /// The next set still to be entered.
    func next(after id: UUID) -> DayRow? {
        let all = rows
        guard let i = all.firstIndex(where: { $0.id == id }) else { return nil }
        return all[(i + 1)...].first { !$0.saved }
    }

    /// The given sets with their exercises, ready to save.
    func entries(_ ids: [UUID]) -> [(movement: WorkoutExercise, set: LoggedSet)] {
        ids.compactMap { id in
            guard let at = position(id) else { return nil }
            var set = cards[at.card].rows[at.row].set
            set.programmeSetIndex = cards[at.card].rows[at.row].slot
            return (cards[at.card].movement, set)
        }
    }

    mutating func markSaved(_ ids: [UUID], at date: Date) {
        for id in ids {
            guard let at = position(id) else { continue }
            cards[at.card].rows[at.row].saved = true
            cards[at.card].rows[at.row].set.completedAt = date
            cards[at.card].rows[at.row].set.programmeSetIndex = cards[at.card].rows[at.row].slot
            cards[at.card].openedNotes = cards[at.card].movement.notes
        }
    }

    /// Adds a set for today only, at the weight of the one before.
    @discardableResult
    mutating func addRow(to cardID: UUID) -> UUID? {
        guard let i = cards.firstIndex(where: { $0.id == cardID }), !cards[i].ended else { return nil }
        let slot = max(cards[i].planned, (cards[i].rows.map(\.slot).max() ?? -1) + 1)
        guard slot < PlanMovement.maxSets else { return nil }
        let set = LoggedSet(weight: cards[i].rows.last?.set.weight ?? "", metric: cards[i].movement.metric)
        cards[i].rows.append(DayRow(set: set, slot: slot, opened: set.weight))
        return set.id
    }

    /// Takes a set off the screen. A planned set leaves an empty row at the same weight, under a new
    /// ID so nothing can bring the old set back.
    mutating func removeRow(_ id: UUID) {
        guard let at = position(id) else { return }
        let old = cards[at.card].rows.remove(at: at.row)
        let card = cards[at.card]
        if card.rows.isEmpty && (card.ended || card.planned == 0) {
            cards.remove(at: at.card)
            return
        }
        // With no saved sets left, the note goes back to waiting for one.
        if card.savedRows.isEmpty { cards[at.card].openedNotes = program.first { $0.id == card.id }?.notes ?? "" }
        guard !card.ended, old.slot < card.planned, !card.rows.contains(where: { $0.slot == old.slot }) else { return }
        let blank = LoggedSet(weight: old.set.weight, metric: old.set.metric)
        cards[at.card].rows.insert(DayRow(set: blank, slot: old.slot, opened: old.set.weight), at: at.row)
    }

    // MARK: Exercises

    /// Swaps in another exercise for the sets that aren't saved yet. Saved sets stay where they are.
    /// Store the sheet and load it again to see the result.
    mutating func swap(_ cardID: UUID, for name: String, entry: CatalogueEntry?) -> WorkoutExercise? {
        guard let i = cards.firstIndex(where: { $0.id == cardID }), !cards[i].ended else { return nil }
        let old = cards[i]
        let metric = entry?.defaultMetric
        var new = WorkoutExercise(name: name, catalogueID: entry?.id, metric: metric)
        new.sourcePlanID = old.movement.sourcePlanID
        new.sourceMovementID = UUID()
        new.isDeload = old.movement.isDeload
        new.targetSets = max(1, old.rows.filter { !$0.saved }.count)
        let sameKind = (metric == .timed) == (old.movement.mode == .timed)
        new.lowerReps = sameKind ? old.movement.lowerReps : 8
        new.upperReps = sameKind ? old.movement.upperReps : 12
        var rule = old.movement.rule ?? ProgressionRule(method: .double)
        if rule.method == .percentage { rule.method = .double }
        rule.measuredMax = nil
        new.rule = rule
        if old.savedRows.isEmpty && !old.inProgram {
            // Nothing was done with an exercise that was only there for today, so it leaves no trace.
            new.replacesMovementID = old.movement.replacesMovementID
            new.replacesName = old.movement.replacesName
            new.addedForDay = old.movement.addedForDay
            if let j = today.firstIndex(where: { $0.sourceMovementID == cardID }) { today[j] = new } else { today.append(new) }
        } else {
            new.replacesMovementID = old.id
            new.replacesName = old.movement.name
            today.append(new)
        }
        cards[i].ended = true
        cards[i].rows.removeAll { !$0.saved }
        return new
    }

    /// Adds an exercise at the end of the day.
    mutating func add(_ name: String, entry: CatalogueEntry?, planID: UUID) -> WorkoutExercise {
        var item = PlanMovement(name: name, catalogueID: entry?.id, metric: entry?.defaultMetric)
        item.rule = ProgressionRule(method: .double)
        var new = item.exercise(planID: planID)
        new.addedForDay = true
        if !program.isEmpty && program.allSatisfy({ $0.deloadPercent != nil }) { new.isDeload = true }
        today.append(new)
        return new
    }

    mutating func removeExercise(_ cardID: UUID) {
        guard cards.first(where: { $0.id == cardID })?.savedRows.isEmpty == true else { return }
        cards.removeAll { $0.id == cardID }
        today.removeAll { $0.sourceMovementID == cardID }
    }

    /// The program day with an exercise from today put in: in place of the one it was swapped for, or
    /// at the end.
    func programDay(including movement: WorkoutExercise) -> [PlanMovement] {
        let items = program
        guard let id = movement.sourceMovementID, !items.contains(where: { $0.id == id }) else { return items }
        // An exercise can be swapped twice in one workout. The program holds the first of them.
        var replaced = movement.replacesMovementID
        while let earlier = replaced, !items.contains(where: { $0.id == earlier }) {
            replaced = today.first { $0.sourceMovementID == earlier }?.replacesMovementID
        }
        var result = items
        var item = PlanMovement(id: id, name: movement.name, sets: max(1, movement.targetSets ?? 3),
                                lower: movement.lowerReps ?? 8, upper: movement.upperReps ?? 12,
                                catalogueID: movement.catalogueID, metric: movement.metric, rule: movement.rule)
        if let i = items.firstIndex(where: { $0.id == replaced }) {
            item.sets = items[i].sets
            item.deloadPercent = items[i].deloadPercent
            result[i] = item
        } else {
            if movement.isDeload == true { item.deloadPercent = items.compactMap(\.deloadPercent).first }
            result.append(item)
        }
        return result
    }

    /// The first working set's weight, if it differs from the weight planned for this exercise.
    func newPlannedWeight(for card: DayCard) -> Double? {
        guard card.movement.mode.usesLoad, let item = program.first(where: { $0.id == card.id }),
              item.deloadPercent == nil, let planned = LoggedSet(weight: item.weight).kilograms,
              let lifted = card.savedRows.first(where: { $0.set.kind.isWorking })?.set.kilograms,
              lifted != planned else { return nil }
        return lifted
    }
}
