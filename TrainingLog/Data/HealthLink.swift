import Foundation
import HealthKit
import Observation
import SwiftData

/// The app's one connection to Apple Health: it saves weigh-ins and reads steps.
@MainActor @Observable
final class HealthLink: WeightDestination {
    static let shared = HealthLink()
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private(set) var sending = false
    /// Why the last attempt to send didn't work.
    private(set) var problem: String?
    @ObservationIgnored private var sendAgain = false
    @ObservationIgnored private var askedAgain = false
    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private let weight = HKQuantityType(.bodyMass)
    @ObservationIgnored private let stepCount = HKQuantityType(.stepCount)
    @ObservationIgnored private let kilogram = HKUnit.gramUnit(with: .kilo)

    /// iOS says whether saving weight is allowed. It never says whether reading steps is.
    private(set) var weightRefused = false

    /// It can be changed in the Health app at any time, so it is looked up again each time this app opens.
    func checkPermission() {
        weightRefused = Self.isAvailable && store.authorizationStatus(for: weight) == .sharingDenied
    }

    /// Shows Apple's permission screen the first time.
    func connect(in context: ModelContext) async throws {
        try await askPermission()
        try HealthWeights.connect(in: context)
    }

    private func askPermission() async throws {
        try await store.requestAuthorization(toShare: [weight], read: [stepCount])
        checkPermission()
    }

    /// Settings can move to a new phone without Health's permission, and iOS can lose it, so it is asked for again.
    private func askIfNeeded() async throws {
        let status = store.authorizationStatus(for: weight)
        let allowed: Bool? = status == .notDetermined ? nil : status == .sharingAuthorized
        guard HealthWeights.shouldAsk(allowed: allowed, askedAgain: askedAgain) else { return }
        askedAgain = true
        // Steps can still be read without permission to save weight, so failing to ask again doesn't stop them.
        if allowed == nil { try await askPermission() } else { try? await askPermission() }
    }

    /// Tells a refusal iOS keeps to from one it would still ask about.
    private func refusal() async -> String {
        let request = try? await store.statusForAuthorizationRequest(toShare: [weight], read: [stepCount])
        let answer = request == .unnecessary ? " iOS says it has already asked, so it won’t ask again." : ""
        return "Next Set isn’t allowed to save weight.\(answer) Open the Health app, tap your picture, then Apps, then \(AppEdition.name). Allow it to save Weight, not only to read it."
    }

    /// Sends the weigh-ins that are waiting, if sending is on. `asked` is for when the owner tapped something to send them.
    func sendWaiting(in context: ModelContext, asked: Bool = false) async {
        if asked { askedAgain = false }
        checkPermission()
        guard Self.isAvailable, HealthWeights.isSending() else { return }
        guard !sending else {
            sendAgain = true
            return
        }
        sending = true
        defer { sending = false }
        repeat {
            sendAgain = false
            do {
                try await askIfNeeded()
                try await HealthWeights.send(in: context, to: self)
                problem = nil
            } catch {
                checkPermission()
                problem = weightRefused || error is HealthWeights.Refused
                    ? await refusal()
                    : "Apple Health didn’t take it: \(error.localizedDescription)"
            }
        } while sendAgain
    }

    func save(_ kilograms: Double, at date: Date, id: UUID, version: Int64) async throws {
        // Health replaces an entry that has the same identifier and a lower version.
        let sample = HKQuantitySample(type: weight, quantity: HKQuantity(unit: kilogram, doubleValue: kilograms),
                                      start: date, end: date,
                                      metadata: [HKMetadataKeySyncIdentifier: Self.identifier(id),
                                                 HKMetadataKeySyncVersion: NSNumber(value: version)])
        do { try await store.save(sample) } catch let error as HKError
            where error.code == .errorAuthorizationDenied || error.code == .errorAuthorizationNotDetermined {
            throw HealthWeights.Refused()
        }
    }

    func remove(id: UUID) async throws {
        let mine = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                               operatorType: .equalTo, value: Self.identifier(id))
        _ = try await store.deleteObjects(of: weight, predicate: mine)
    }

    private static func identifier(_ id: UUID) -> String { "next-set-weigh-in-\(id.uuidString)" }

    /// Steps for each day that has any, by the start of the day. Health counts a step once even if
    /// both an iPhone and a watch recorded it.
    func steps(in dates: DateInterval, calendar: Calendar = .current) async throws -> [Date: Double] {
        try await askIfNeeded()
        let samples = HKQuery.predicateForSamples(withStart: dates.start, end: dates.end, options: .strictStartDate)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: stepCount, predicate: samples), options: .cumulativeSum,
            anchorDate: calendar.startOfDay(for: dates.start), intervalComponents: DateComponents(day: 1))
        var days: [Date: Double] = [:]
        do {
            for day in try await query.result(for: store).statistics() {
                if let sum = day.sumQuantity() { days[calendar.startOfDay(for: day.startDate)] = sum.doubleValue(for: .count()) }
            }
        } catch let error as HKError where error.code == .errorNoData {
            return [:]
        }
        return days
    }
}
