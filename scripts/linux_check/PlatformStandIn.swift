// The parts of Next Set that are nearly all Apple calls, reduced to what the other files use.
import Foundation
import Observation

@MainActor final class FilePicker {
    static func file() async -> URL? { nil }
    static func folder() async -> URL? { nil }
    nonisolated static func discard(_ url: URL) {}
}
@MainActor enum ColourPicker { static func show(title: String, start: Color, pick: @escaping (Color) -> Void) {} }
enum AppSigning: String { case matches = "Matches", differs = "Doesn’t match", unknown = "Not found"; static let current = AppSigning.unknown }
enum BackupArchive {
    static let photoLimit = 64 * 1024 * 1024
    struct StagedPhoto { let id: UUID, date: Date, pose: String, kg: Double?, file: URL }
    enum Format { case plain, encrypted, legacyEncrypted }
    static func workspace() throws -> URL { throw CocoaError(.featureUnsupported) }
    static func export(from: ModelContainer, into: URL, passphrase: String?, includePhotos: Bool = true) throws -> URL { throw CocoaError(.featureUnsupported) }
    static func format(of: URL) throws -> Format { .plain }
    static func inspect(_ u: URL, against: ModelContainer, passphrase: String? = nil, directory: URL) throws -> BackupReport { throw CocoaError(.featureUnsupported) }
    static func restore(_ u: URL, to: ModelContainer, passphrase: String?, preferences: Bool, directory: URL) throws -> Int { 0 }
}
@MainActor @Observable final class HealthLink {
    static let shared = HealthLink()
    static var isAvailable: Bool { true }
    var sending = false
    var problem: String?
    var weightRefused = false
    func checkPermission() {}
    func connect(in: ModelContext) async throws {}
    func sendWaiting(in: ModelContext) async {}
    func steps(in: DateInterval) async throws -> [Date: Double] { [:] }
}
enum ProgressPhotoImage {
    static func cached(_ id: UUID, pixels: Int) -> UIImage? { nil }
    static func load(_ id: UUID, pixels: Int, from: ModelContainer) async -> UIImage? { nil }
    static func jpeg(from data: Data) -> Data? { data }
    static func jpeg(from image: UIImage) -> Data? { nil }
    static func captureDate(from data: Data) -> Date? { nil }
}
struct ProgressPhotoCamera: Leaf { init(reference: UIImage?, completion: @escaping (UIImage?) -> Void) {} }
struct BackupExport: Identifiable { let url: URL; var id: URL { url } }
struct BackupFilePicker: Leaf { init(url: URL, completion: @escaping (Bool) -> Void) {} }
extension URL { func startAccessingSecurityScopedResource() -> Bool { true }; func stopAccessingSecurityScopedResource() {} }
final class NSFileCoordinator {
    struct ReadingOptions: OptionSet { let rawValue: Int; static let withoutChanges = Self(rawValue: 1) }
    struct WritingOptions: OptionSet { let rawValue: Int; static let forReplacing = Self(rawValue: 1), forDeleting = Self(rawValue: 2) }
    init(filePresenter: Int? = nil) {}
    func coordinate(readingItemAt u: URL, options: ReadingOptions = [], error: UnsafeMutablePointer<NSError?>?, byAccessor f: (URL) -> Void) { f(u) }
    func coordinate(writingItemAt u: URL, options: WritingOptions = [], error: UnsafeMutablePointer<NSError?>?, byAccessor f: (URL) -> Void) { f(u) }
}
extension URL {
    init(resolvingBookmarkData: Data, bookmarkDataIsStale: inout Bool) throws { throw CocoaError(.featureUnsupported) }
    func bookmarkData() throws -> Data { Data() }
}
func autoreleasepool<T>(_ f: () throws -> T) rethrows -> T { try f() }
extension URL { static var applicationSupportDirectory: URL { URL(fileURLWithPath: NSTemporaryDirectory()) } }
extension URL { static var documentsDirectory: URL { applicationSupportDirectory } }
func CFAbsoluteTimeGetCurrent() -> Double { Date().timeIntervalSinceReferenceDate }
