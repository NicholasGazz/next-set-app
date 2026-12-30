import Foundation
import SwiftData
import XCTest
@testable import TrainingLog

final class HealthTests: XCTestCase {
    /// Stands in for Apple Health.
    @MainActor private final class FakeHealth: WeightDestination {
        struct Entry: Equatable {
            let kilograms: Double
            let date: Date
        }

        var entries: [UUID: Entry] = [:]
        var versions: [UUID: Int64] = [:]
        var failing: Set<UUID> = []
        var refusing = false
        var calls = 0
        var duringSave: (() throws -> Void)?

        func save(_ kilograms: Double, at date: Date, id: UUID, version: Int64) async throws {
            calls += 1
            if refusing { throw HealthWeights.Refused() }
            if failing.contains(id) { throw CocoaError(.featureUnsupported) }
            // Health ignores an entry that isn't newer than the one it has.
            if version > versions[id] ?? 0 {
                entries[id] = Entry(kilograms: kilograms, date: date)
                versions[id] = version
            }
            let change = duringSave
            duringSave = nil
            try change?()
        }

        func remove(id: UUID) async throws {
            calls += 1
            if failing.contains(id) { throw CocoaError(.featureUnsupported) }
            entries[id] = nil
        }
    }

    private let suite = "next-set-health-test-\(UUID().uuidString)"
    private var defaults: UserDefaults!
    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // Next Set 2 starts with sending off.
        defaults.set(true, forKey: HealthWeights.sendKey)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store() throws -> ModelContainer {
        let schema = TrainingStore.currentSchema
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    private func add(_ kilograms: Double, to context: ModelContext) throws -> WeighIn {
        let row = WeighIn(kilograms: kilograms, recordedAt: date)
        context.insert(row)
        try HealthWeights.saved(row, isNew: true, in: context, defaults: defaults)
        try context.save()
        return row
    }

    private func correct(_ row: WeighIn, to kilograms: Double, in context: ModelContext) throws {
        row.kilograms = kilograms
        try HealthWeights.saved(row, isNew: false, in: context, defaults: defaults)
        try context.save()
    }

    private func waiting(_ context: ModelContext) throws -> [HealthWeightChange] {
        try context.fetch(FetchDescriptor<HealthWeightChange>())
    }

    // MARK: Weigh-ins

    @MainActor
    func testWeighInIsSentCorrectedAndRemoved() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        try HealthWeights.connect(in: context, defaults: defaults)

        let row = try add(80, to: context)
        let id = row.id
        XCTAssertEqual(try waiting(context).count, 1)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries[id], .init(kilograms: 80, date: date))
        XCTAssertTrue(try waiting(context).isEmpty)
        XCTAssertTrue(HealthWeights.isManaged(id, defaults: defaults))
        XCTAssertEqual(defaults.double(forKey: HealthWeights.lastWeightKey), 80)
        XCTAssertEqual(defaults.double(forKey: HealthWeights.lastDateKey), date.timeIntervalSinceReferenceDate)

        try await Task.sleep(for: .milliseconds(5))
        try correct(row, to: 79.5, in: context)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries[id]?.kilograms, 79.5)

        try HealthWeights.deleted(row, in: context, defaults: defaults)
        context.delete(row)
        try context.save()
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertTrue(health.entries.isEmpty)
        XCTAssertTrue(try waiting(context).isEmpty)
        XCTAssertFalse(HealthWeights.isManaged(id, defaults: defaults))
    }

    @MainActor
    func testWeighInsFromBeforeConnectingAreNeverSent() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        let old = try add(82, to: context)
        // Left behind by a version before 2.0.
        context.insert(HealthWeightChange(weighInID: UUID(), kilograms: 90, recordedAt: date, revision: 4))
        try context.save()
        try HealthWeights.connect(in: context, defaults: defaults)
        XCTAssertTrue(try waiting(context).isEmpty)

        try correct(old, to: 81, in: context)
        try HealthWeights.deleted(old, in: context, defaults: defaults)
        XCTAssertTrue(try waiting(context).isEmpty)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.calls, 0)
    }

    /// iOS 27 can say refused though its permission screen was never shown.
    func testARefusalIsAskedAboutOnceMore() {
        XCTAssertTrue(HealthWeights.shouldAsk(allowed: nil, askedAgain: false))
        XCTAssertTrue(HealthWeights.shouldAsk(allowed: false, askedAgain: false))
        XCTAssertFalse(HealthWeights.shouldAsk(allowed: false, askedAgain: true))
        XCTAssertFalse(HealthWeights.shouldAsk(allowed: true, askedAgain: false))
    }

    @MainActor
    func testTurningSendingOff() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        XCTAssertFalse(HealthWeights.isSending(defaults))
        try HealthWeights.connect(in: context, defaults: defaults)
        XCTAssertTrue(HealthWeights.isSending(defaults))
        let sent = try add(80, to: context)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)

        defaults.set(false, forKey: HealthWeights.sendKey)
        XCTAssertFalse(HealthWeights.isSending(defaults))
        let kept = try add(79, to: context)
        XCTAssertFalse(HealthWeights.isManaged(kept.id, defaults: defaults))
        // A correction to one that Health already has waits until sending is on again.
        try correct(sent, to: 80.5, in: context)
        XCTAssertEqual(try waiting(context).map(\.weighInID), [sent.id])

        defaults.set(true, forKey: HealthWeights.sendKey)
        try await Task.sleep(for: .milliseconds(5))
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.mapValues(\.kilograms), [sent.id: 80.5])
    }

    /// 4.2.0 left sending off after the app took Next Set's place, so some weigh-ins were never sent.
    @MainActor
    func testMissedWeighInsAreSentOnlyWhenAsked() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        func weigh(_ kilograms: Double, day: Double) throws -> WeighIn {
            let row = WeighIn(kilograms: kilograms, recordedAt: date.addingTimeInterval(day * 86_400))
            context.insert(row)
            try HealthWeights.saved(row, isNew: true, in: context, defaults: defaults)
            try context.save()
            return row
        }
        let before = try weigh(84, day: 0)
        XCTAssertTrue(try HealthWeights.missed(in: context, defaults: defaults).isEmpty, "Not connected yet")
        try HealthWeights.connect(in: context, defaults: defaults)
        XCTAssertTrue(try HealthWeights.missed(in: context, defaults: defaults).isEmpty, "Nothing sent yet, so nothing missed")
        let sent = try weigh(83, day: 1)
        defaults.set(false, forKey: HealthWeights.sendKey)
        let missed = [try weigh(82, day: 2), try weigh(81, day: 3)]
        defaults.set(true, forKey: HealthWeights.sendKey)
        let after = try weigh(80, day: 4)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(Set(health.entries.keys), [sent.id, after.id], "None are sent by themselves")
        XCTAssertEqual(try HealthWeights.missed(in: context, defaults: defaults).map(\.id), missed.map(\.id))

        try HealthWeights.queueMissed(in: context, defaults: defaults)
        XCTAssertTrue(try HealthWeights.missed(in: context, defaults: defaults).isEmpty)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.mapValues(\.kilograms), [sent.id: 83, missed[0].id: 82, missed[1].id: 81, after.id: 80])
        XCTAssertNil(health.entries[before.id], "From before connecting")
        // From now on they follow corrections, like any other.
        XCTAssertTrue(HealthWeights.isManaged(missed[0].id, defaults: defaults))
    }

    @MainActor
    func testSendingAllReachesEveryWeighInOnce() async throws {
        let container = try store(), context = ModelContext(container), health = FakeHealth()
        for (days, kilograms) in [(-2.0, 90.0), (-1.0, 89.0)] {
            context.insert(WeighIn(kilograms: kilograms, recordedAt: date.addingTimeInterval(days * 86_400)))
        }
        try context.save()
        try HealthWeights.connect(in: context, defaults: defaults)
        let sent = try add(88, to: context)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.count, 1)

        XCTAssertEqual(try HealthWeights.queueAll(in: context, defaults: defaults), 3)
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.values.map(\.kilograms).sorted(), [88, 89, 90], "The one already sent isn't doubled")
        XCTAssertLessThanOrEqual(try XCTUnwrap(health.versions.values.max()), Int64(Date.now.timeIntervalSince1970 * 1000),
                                 "A version from the future would make Health ignore the next correction")
        XCTAssertTrue(try waiting(context).isEmpty)
        XCTAssertEqual(defaults.double(forKey: HealthWeights.lastWeightKey), 88, "The latest goes last")
        XCTAssertEqual(Set(defaults.stringArray(forKey: HealthWeights.managedKey) ?? []).count, 3)
        XCTAssertEqual(defaults.stringArray(forKey: HealthWeights.managedKey)?.count, 3)

        // Versions are in milliseconds, and nobody corrects a weigh-in within one.
        try await Task.sleep(for: .milliseconds(5))
        try correct(sent, to: 87, in: context)
        XCTAssertEqual(try HealthWeights.queueAll(in: context, defaults: defaults), 3)
        XCTAssertEqual(try waiting(context).count, 3, "One waiting already isn't put in line twice")
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.values.map(\.kilograms).sorted(), [87, 89, 90])
    }

    @MainActor
    func testSendingStopsWhenSavingIsRefused() async throws {
        let container = try store(), context = ModelContext(container), health = FakeHealth()
        try HealthWeights.connect(in: context, defaults: defaults)
        for kilograms in [90.0, 89, 88] { _ = try add(kilograms, to: context) }
        health.refusing = true
        do {
            try await HealthWeights.send(in: context, to: health, defaults: defaults)
            XCTFail("It should say it was refused")
        } catch { XCTAssertTrue(error is HealthWeights.Refused) }
        XCTAssertEqual(health.calls, 1, "The rest would be refused too")
        XCTAssertEqual(try waiting(context).count, 3)
        health.refusing = false
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries.count, 3)
    }

    @MainActor
    func testOneThatFailsWaitsWithoutHoldingUpTheRest() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        try HealthWeights.connect(in: context, defaults: defaults)
        let first = try add(80, to: context), second = try add(81, to: context)
        health.failing = [first.id]
        do {
            try await HealthWeights.send(in: context, to: health, defaults: defaults)
            XCTFail("The problem should be reported")
        } catch {}
        XCTAssertEqual(health.entries.mapValues(\.kilograms), [second.id: 81])
        XCTAssertEqual(try waiting(context).map(\.weighInID), [first.id])

        health.failing = []
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries[first.id]?.kilograms, 80)
        XCTAssertTrue(try waiting(context).isEmpty)
    }

    @MainActor
    func testChangeMadeWhileSendingIsSentNext() async throws {
        let container = try store()
        let context = container.mainContext
        let health = FakeHealth()
        try HealthWeights.connect(in: context, defaults: defaults)
        let row = try add(80, to: context)
        health.duringSave = { try self.correct(row, to: 78, in: context) }
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(try waiting(context).first?.kilograms, 78)
        try await Task.sleep(for: .milliseconds(5))
        try await HealthWeights.send(in: context, to: health, defaults: defaults)
        XCTAssertEqual(health.entries[row.id]?.kilograms, 78)
        XCTAssertTrue(try waiting(context).isEmpty)
    }

    // MARK: Steps

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/Sydney")!
        calendar.locale = Locale(identifier: "en_AU")
        return calendar
    }

    /// Tuesday 22 December 2026, 3 pm.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 15))! }

    private func day(_ ago: Int) -> Date {
        calendar.date(byAdding: .day, value: -ago, to: calendar.startOfDay(for: now))!
    }

    private func steps(_ days: ClosedRange<Int>, _ count: (Int) -> Double) -> [Date: Double] {
        Dictionary(uniqueKeysWithValues: days.map { (day($0), count($0)) })
    }

    private func history(_ range: StepRange, page: Int = 0, _ steps: [Date: Double],
                         weights: [(date: Date, kg: Double)] = []) -> StepHistory {
        StepHistory(range, page: page, steps: steps, weights: weights, now: now, calendar: calendar)
    }

    func testWeekLeavesTodayAndEmptyDaysOutOfTheAverage() {
        var counts = steps(0...13) { $0 == 0 ? 100 : $0 < 7 ? 9_000 : 10_000 }
        counts[day(3)] = nil
        let week = history(.week, counts)
        XCTAssertEqual(week.bars.map(\.end), (0...6).reversed().map(day))
        XCTAssertEqual(week.bars.map(\.isToday), [false, false, false, false, false, false, true])
        XCTAssertEqual(week.bars.last?.steps, 100)
        XCTAssertNil(week.bars[3].steps)
        XCTAssertEqual(week.average, 9_000)
        XCTAssertEqual(week.averageBefore, 10_000)
        XCTAssertTrue(week.hasEarlier)
        XCTAssertEqual(week.top, 10_000)
        XCTAssertEqual(week.stepTicks, [0, 5_000, 10_000])
        XCTAssertEqual(week.labelled(calendar: calendar), Array(0...6))
    }

    func testEarlierPages() {
        let counts = steps(0...13) { Double($0 * 100) }
        let week = history(.week, page: 1, counts)
        XCTAssertEqual(week.bars.first?.start, day(13))
        XCTAssertEqual(week.bars.last?.end, day(7))
        XCTAssertFalse(week.bars.contains(where: \.isToday))
        XCTAssertEqual(week.average, 1_000)
        XCTAssertNil(week.averageBefore)
        XCTAssertFalse(week.hasEarlier)
        // What is read covers the page and the one before it, and nothing after it.
        let read = StepHistory.dates(.week, page: 1, now: now, calendar: calendar)
        XCTAssertEqual(read.start, day(20))
        XCTAssertEqual(read.end, day(6))
    }

    func testSixMonthsHasWeeklyAverages() {
        let counts = steps(0...363) { $0 == 0 ? 1 : $0 < 182 ? 8_000 : 6_000 }
        let half = history(.halfYear, counts, weights: [(day(2), 80), (day(1), 82)])
        XCTAssertEqual(half.bars.count, 26)
        XCTAssertEqual(half.bars.last?.steps, 8_000, "Today isn't over, so it isn't in the average")
        XCTAssertEqual(half.bars.last?.kilograms, 81)
        XCTAssertEqual(half.bars.last?.start, day(6))
        XCTAssertEqual(half.bars.last?.end, day(0))
        XCTAssertEqual(half.averageBefore, 6_000)
        let months = half.labelled(calendar: calendar).map { calendar.component(.month, from: half.bars[$0].start) }
        XCTAssertEqual(Set(months).count, months.count)
        XCTAssertGreaterThanOrEqual(months.count, 5)
    }

    func testDaysLineUpWhenTheClocksChange() {
        // Daylight saving began on 4 October 2026 in Sydney.
        let month = history(.month, page: 2, steps(60...89) { _ in 5_000 })
        XCTAssertEqual(month.bars.count, 30)
        XCTAssertTrue(month.bars.allSatisfy { $0.steps == 5_000 })
        XCTAssertEqual(month.average, 5_000)
    }

    /// The graph moves a bar to its new place only if it is known as the same day.
    func testADayKeepsItsBarWhenTheRangeGrows() {
        let counts = steps(0...59) { _ in 8_000 }
        let week = history(.week, counts), month = history(.month, counts)
        XCTAssertEqual(week.bars.map(\.fromEnd), Array((0...6).reversed()))
        XCTAssertEqual(Set(month.bars.map(\.fromEnd)).count, month.bars.count)
        for bar in week.bars {
            XCTAssertEqual(month.bars.first { $0.fromEnd == bar.fromEnd }?.end, bar.end)
        }
        XCTAssertEqual(history(.halfYear, counts).bars.last?.fromEnd, 0)
    }

    func testTrendWords() {
        let falling = (1...29).map { (date: day($0), kg: 80 + Double($0) * 0.05) }
        let up = history(.month, steps(0...59) { $0 < 30 ? 11_000 : 10_000 }, weights: falling)
        XCTAssertEqual(up.trendTitle, "Steps up, weight down")
        XCTAssertTrue(up.trendText.contains("10% more than the 30 days before"), up.trendText)
        XCTAssertTrue(up.trendText.contains("−0.3 kg per week") || up.trendText.contains("−0.4 kg per week"), up.trendText)
        let same = history(.month, steps(0...59) { $0 < 30 ? 10_100 : 10_000 }, weights: [(day(9), 80), (day(1), 80)])
        XCTAssertEqual(same.trendTitle, "Steps steady, weight steady")
        XCTAssertTrue(same.trendText.contains("about the same as the 30 days before"), same.trendText)
        let onlyWeight = history(.month, [:], weights: falling)
        XCTAssertEqual(onlyWeight.trendTitle, "Weight down")
        XCTAssertTrue(onlyWeight.isEmpty)
        // Fewer than half the days before have steps, so there is no fair comparison.
        let new = history(.month, steps(0...40) { _ in 9_000 })
        XCTAssertNil(new.averageBefore)
        XCTAssertEqual(new.trendTitle, "Not enough to compare yet")
    }

    func testTrendOnAnEarlierPageUsesThatPagesWeighIns() throws {
        let weights = [(date: day(12), kg: 80.0), (date: day(8), kg: 81.0), (date: day(2), kg: 70.0)]
        let week = history(.week, page: 1, steps(7...20) { _ in 9_000 }, weights: weights)
        XCTAssertEqual(try XCTUnwrap(week.weightTrend).direction, .up)
        XCTAssertEqual(week.bars.compactMap(\.kilograms), [80, 81])
        XCTAssertEqual(week.weightTicks, [80, 80.5, 81])
    }

    func testWeightAxisWithOneWeight() {
        XCTAssertEqual(history(.week, [:], weights: [(day(1), 80)]).weightTicks, [79, 80, 81])
        XCTAssertEqual(history(.week, [:]).weightTicks, [])
    }

    func testBusyDaysKeepARoundAxis() {
        XCTAssertEqual(history(.week, steps(0...6) { _ in 23_400 }).stepTicks, [0, 10_000, 20_000, 30_000])
        XCTAssertEqual(history(.week, [:]).stepTicks, [0, 5_000])
    }

    // MARK: Settings

    func testHealthSettingsStayOutOfBackups() throws {
        XCTAssertTrue(Set(SavedCustomisation.keys).isSuperset(of: HealthWeights.keys))
        let preferences = try JSONEncoder().encode(TrainingBackup.Preferences(defaults))
        XCTAssertFalse(String(decoding: preferences, as: UTF8.self).localizedCaseInsensitiveContains("health"))
    }
}
