// An in-memory stand-in for SwiftData. It runs the app's real fetches and predicates, so the logic tests
// mean something on Linux, but it isn't the real database: no files, migrations or indexes.
import Foundation

protocol PersistentModel: AnyObject, Identifiable, Hashable {}
extension PersistentModel {
    static func == (a: Self, b: Self) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
    /// Values by property name, so a rollback can put them back.
    var snapshotKeys: [(String, Any)] { Mirror(reflecting: self).children.compactMap { c in c.label.map { ($0, c.value) } } }
}
struct Schema { struct Version { init(_ a: Int, _ b: Int, _ c: Int) {} }; init(versionedSchema: any VersionedSchema.Type) {}; init(_ m: [any PersistentModel.Type]) {} }
protocol VersionedSchema { static var versionIdentifier: Schema.Version { get }; static var models: [any PersistentModel.Type] { get } }
struct MigrationStage { static func lightweight(fromVersion: any VersionedSchema.Type, toVersion: any VersionedSchema.Type) -> Self { .init() } }
protocol SchemaMigrationPlan { static var schemas: [any VersionedSchema.Type] { get }; static var stages: [MigrationStage] { get } }
struct ModelConfiguration {
    enum Cloud { case none }
    let url: URL
    init(schema: Schema, isStoredInMemoryOnly: Bool) { url = URL(fileURLWithPath: "/dev/null") }
    init(schema: Schema, cloudKitDatabase: Cloud) { url = URL(fileURLWithPath: "/tmp/default.store") }
    init(schema: Schema, url: URL, cloudKitDatabase: Cloud) { self.url = url }
}
final class ModelContainer: @unchecked Sendable {
    let configurations: [ModelConfiguration]
    fileprivate(set) var rows: [ObjectIdentifier: [AnyObject]] = [:]
    init(for: Schema, migrationPlan: (any SchemaMigrationPlan.Type)? = nil, configurations: [ModelConfiguration]) throws { self.configurations = configurations }
    @MainActor lazy var mainContext = ModelContext(self)
}
struct FetchDescriptor<T: PersistentModel> {
    var predicate: Predicate<T>?, sortBy: [SortDescriptor<T>], fetchLimit: Int?, fetchOffset: Int?
    var propertiesToFetch: [PartialKeyPath<T>] = [], includePendingChanges = true
    init(predicate: Predicate<T>? = nil, sortBy: [SortDescriptor<T>] = []) { self.predicate = predicate; self.sortBy = sortBy }
}
final class ModelContext {
    let container: ModelContainer
    var autosaveEnabled = true
    init(_ c: ModelContainer) { container = c }
    func insert<T: PersistentModel>(_ row: T) {
        let key = ObjectIdentifier(T.self)
        if container.rows[key]?.contains(where: { $0 === row }) != true { container.rows[key, default: []].append(row) }
    }
    func delete<T: PersistentModel>(_ row: T) { container.rows[ObjectIdentifier(T.self)]?.removeAll { $0 === row } }
    func delete<T: PersistentModel>(model: T.Type, where p: Predicate<T>? = nil) throws { container.rows[ObjectIdentifier(T.self)]?.removeAll { row in (try? p?.evaluate(row as! T)) ?? true } }
    func fetch<T>(_ d: FetchDescriptor<T>) throws -> [T] {
        var rows = (container.rows[ObjectIdentifier(T.self)] ?? []).map { $0 as! T }
        if let p = d.predicate { rows = try rows.filter { try p.evaluate($0) } }
        if !d.sortBy.isEmpty { rows.sort(using: d.sortBy) }
        if let o = d.fetchOffset { rows = Array(rows.dropFirst(o)) }
        if let n = d.fetchLimit { rows = Array(rows.prefix(n)) }
        return rows
    }
    func fetchCount<T>(_ d: FetchDescriptor<T>) throws -> Int { try fetch(d).count }
    func enumerate<T>(_ d: FetchDescriptor<T>, batchSize: Int = 5000, block: (T) throws -> Void) throws { try fetch(d).forEach(block) }
    func save() throws {}
    func rollback() {}
}
@propertyWrapper struct Query<T: PersistentModel> {
    init(filter: Predicate<T>? = nil, sort: [SortDescriptor<T>] = []) {}
    init(_ d: FetchDescriptor<T>) {}
    init<V: Comparable>(filter: Predicate<T>? = nil, sort: KeyPath<T, V>, order: SortOrder = .forward) {}
    var wrappedValue: [T] { [] }
    var fetchError: (any Error)? { nil }
    var projectedValue: Self { self }
}
