import Foundation
import SwiftData

/// A weigh-in that Apple Health doesn't have yet, or has to forget. Saved together with the
/// weigh-in itself, so closing the app can't lose it. `kilograms` is nil once it was deleted.
/// Part of the database since version 5. Unused from 2.0 to 3.2.
@Model
final class HealthWeightChange {
    @Attribute(.unique) var weighInID: UUID
    var kilograms: Double?
    var recordedAt: Date
    var revision: Int64

    init(weighInID: UUID, kilograms: Double?, recordedAt: Date, revision: Int64) {
        self.weighInID = weighInID
        self.kilograms = kilograms
        self.recordedAt = recordedAt
        self.revision = revision
    }
}

/// Where weigh-ins are sent: Apple Health, or a stand-in for tests.
@MainActor protocol WeightDestination {
    /// Adds the weigh-in, or replaces the one saved for `id` with a lower version.
    func save(_ kilograms: Double, at date: Date, id: UUID, version: Int64) async throws
    /// Removes the weigh-in saved for `id`, if there is one.
    func remove(id: UUID) async throws
}

/// Decides which weigh-ins go to Apple Health and keeps the ones still waiting.
///
/// Only weigh-ins logged while sending is on are sent. Older ones may already be in Health from
/// the shortcut that Next Set used before 3.3, and only the app that added an entry can change it.
enum HealthWeights {
    static let connectedKey = "nextSetHealthConnected"
    static let sendKey = "nextSetHealthSendWeighIns"
    static let stepsKey = "nextSetHealthShowSteps"
    static let managedKey = "nextSetHealthWeighIns"
    static let lastWeightKey = "nextSetHealthLastWeight"
    static let lastDateKey = "nextSetHealthLastDate"
    static let keys = [connectedKey, sendKey, stepsKey, managedKey, lastWeightKey, lastDateKey]

    /// Off beside Next Set: that app already sends each weigh-in, and Health would keep both.
    static var sendsByDefault: Bool { !AppEdition.isBesideNextSet }

    /// Sending is on from the moment Health is connected, until it is turned off.
    static func isSending(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: connectedKey) && defaults.object(forKey: sendKey) as? Bool ?? sendsByDefault
    }

    /// Whether to ask iOS for permission to save weight. `allowed` is nil when iOS says it hasn't been asked.
    /// iOS 27 can say refused without its permission screen having been shown, so that is asked about as well.
    /// iOS shows nothing if the owner did refuse, but once each time the app runs is enough.
    static func shouldAsk(allowed: Bool?, askedAgain: Bool) -> Bool {
        allowed == nil || (allowed == false && !askedAgain)
    }

    /// Whether this weigh-in is one that Next Set keeps up to date in Health.
    static func isManaged(_ id: UUID, defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: managedKey)?.contains(id.uuidString) == true
    }

    /// Changes left by an old version must not be sent by surprise.
    static func connect(in context: ModelContext, defaults: UserDefaults = .standard) throws {
        for change in try context.fetch(FetchDescriptor<HealthWeightChange>()) { context.delete(change) }
        try context.save()
        defaults.set(true, forKey: connectedKey)
    }

    /// Weigh-ins logged while sending was off, oldest first. Only those after the first one that was sent
    /// count: Health may have earlier ones from somewhere else.
    static func missed(in context: ModelContext, defaults: UserDefaults = .standard) throws -> [WeighIn] {
        let managed = Set(defaults.stringArray(forKey: managedKey) ?? [])
        guard defaults.bool(forKey: connectedKey), !managed.isEmpty else { return [] }
        let rows = try context.fetch(FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\.recordedAt)]))
        guard let first = rows.firstIndex(where: { managed.contains($0.id.uuidString) }) else { return [] }
        return rows[first...].filter { !managed.contains($0.id.uuidString) }
    }

    /// Puts the missed ones in line. Only when the owner asks, as Health would keep any it already has twice.
    static func queueMissed(in context: ModelContext, defaults: UserDefaults = .standard) throws {
        for row in try missed(in: context, defaults: defaults) { try saved(row, isNew: true, in: context, defaults: defaults) }
        try context.save()
    }

    /// Puts every weigh-in in line, oldest first. Health replaces the ones this app sent before, so only those
    /// it got some other way end up there twice. Returns how many there are.
    @discardableResult
    static func queueAll(in context: ModelContext, defaults: UserDefaults = .standard) throws -> Int {
        let rows = try context.fetch(FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\.recordedAt)]))
        let waiting = Dictionary(try context.fetch(FetchDescriptor<HealthWeightChange>()).map { ($0.weighInID, $0) }) { first, _ in first }
        // Up to now, not past it: Health ignores a correction with a version below the one it has.
        let start = now - Int64(rows.count)
        for (place, row) in rows.enumerated() {
            let revision = max(start + Int64(place), (waiting[row.id]?.revision ?? 0) + 1)
            if let change = waiting[row.id] {
                change.kilograms = row.kilograms
                change.recordedAt = row.recordedAt
                change.revision = revision
            } else {
                context.insert(HealthWeightChange(weighInID: row.id, kilograms: row.kilograms, recordedAt: row.recordedAt, revision: revision))
            }
        }
        try context.save()
        let managed = defaults.stringArray(forKey: managedKey) ?? []
        let known = Set(managed)
        defaults.set(managed + rows.map(\.id.uuidString).filter { !known.contains($0) }, forKey: managedKey)
        return rows.count
    }

    /// Call before the save that stores the weigh-in, so both are stored or neither is.
    static func saved(_ row: WeighIn, isNew: Bool, in context: ModelContext, defaults: UserDefaults = .standard) throws {
        if isNew {
            guard isSending(defaults) else { return }
            defaults.set((defaults.stringArray(forKey: managedKey) ?? []) + [row.id.uuidString], forKey: managedKey)
        } else if !isManaged(row.id, defaults: defaults) {
            return
        }
        try queue(row.id, kilograms: row.kilograms, date: row.recordedAt, in: context)
    }

    /// Call before the save that deletes the weigh-in.
    static func deleted(_ row: WeighIn, in context: ModelContext, defaults: UserDefaults = .standard) throws {
        guard isManaged(row.id, defaults: defaults) else { return }
        try queue(row.id, kilograms: nil, date: row.recordedAt, in: context)
    }

    private static func queue(_ id: UUID, kilograms: Double?, date: Date, in context: ModelContext) throws {
        let existing = try pending(id, in: context)
        let revision = max(now, (existing?.revision ?? 0) + 1)
        if let existing {
            existing.kilograms = kilograms
            existing.recordedAt = date
            existing.revision = revision
        } else {
            context.insert(HealthWeightChange(weighInID: id, kilograms: kilograms, recordedAt: date, revision: revision))
        }
    }

    private static var now: Int64 { Int64(Date.now.timeIntervalSince1970 * 1000) }

    private static func pending(_ id: UUID, in context: ModelContext) throws -> HealthWeightChange? {
        try context.fetch(FetchDescriptor<HealthWeightChange>(predicate: #Predicate { $0.weighInID == id })).first
    }

    /// iOS isn't letting the app save weight at all.
    struct Refused: Error {}

    /// Sends everything that is waiting. One that fails keeps waiting and doesn't hold up the rest, unless none can go.
    @MainActor
    static func send(in context: ModelContext, to health: any WeightDestination,
                     defaults: UserDefaults = .standard) async throws {
        var problem: Error?
        let waiting = try context.fetch(FetchDescriptor<HealthWeightChange>(sortBy: [SortDescriptor(\.revision)])).map(\.weighInID)
        for id in waiting {
            guard let change = try pending(id, in: context) else { continue }
            let revision = change.revision
            let kilograms = change.kilograms
            let date = change.recordedAt
            do {
                if let kilograms {
                    try await health.save(kilograms, at: date, id: id, version: max(now, revision))
                    defaults.set(kilograms, forKey: lastWeightKey)
                    defaults.set(date.timeIntervalSinceReferenceDate, forKey: lastDateKey)
                } else {
                    try await health.remove(id: id)
                    // A backup can bring the weigh-in back, and Health won't have it then.
                    defaults.set((defaults.stringArray(forKey: managedKey) ?? []).filter { $0 != id.uuidString }, forKey: managedKey)
                }
                // Looked up again, as it can have been changed or deleted while Health was busy.
                if let sent = try pending(id, in: context), sent.revision == revision {
                    context.delete(sent)
                    try context.save()
                }
            } catch let refused as Refused {
                throw refused
            } catch {
                problem = problem ?? error
            }
        }
        if let problem { throw problem }
    }
}
