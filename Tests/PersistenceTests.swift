import XCTest
import SwiftData
@testable import TrainingLog

final class PersistenceTests: XCTestCase {
    @MainActor
    func testWeighInSurvivesOpeningNewContainer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let date = Date(timeIntervalSince1970: 1700000000)
        let id = try autoreleasepool {
            let store = try TrainingStore.open(at: url)
            let entry = WeighIn(kilograms: 82.75, recordedAt: date)
            store.mainContext.insert(entry)
            try store.mainContext.save()
            return entry.id
        }
        let reopened = try TrainingStore.open(at: url)
        let entries = try reopened.mainContext.fetch(FetchDescriptor<WeighIn>())
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.id, id)
        XCTAssertEqual(entry.kilograms, 82.75)
        XCTAssertEqual(entry.recordedAt, date)
    }
}
