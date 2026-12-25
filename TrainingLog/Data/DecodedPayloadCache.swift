import Foundation

// Exact payload keys make edits, restores and rollbacks safe without a database
// migration. NSCache may evict entries under memory pressure; correctness never
// depends on a cached value. Costs approximate the decoded heap footprint.
final class DecodedPayloadCache<Value: Decodable> {
    private final class Box: NSObject {
        let value: Value
        init(_ value: Value) { self.value = value }
    }
    private let cache = NSCache<NSData, Box>()
    init(countLimit: Int = 512, costLimit: Int = 16 * 1024 * 1024) {
        cache.countLimit = countLimit
        cache.totalCostLimit = costLimit
    }
    func decode(_ data: Data) throws -> Value {
        let key = data as NSData
        if let hit = cache.object(forKey: key) { return hit.value }
        let value = try JSONDecoder().decode(Value.self, from: data)
        cache.setObject(Box(value), forKey: key, cost: data.count * 4)
        return value
    }
}

enum WorkoutPayloads {
    static let workouts = DecodedPayloadCache<[WorkoutExercise]>()
    static let plans = DecodedPayloadCache<[PlanMovement]>(countLimit: 128)
}
