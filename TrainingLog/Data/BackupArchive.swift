import Foundation
import SwiftData
import CryptoKit

enum BackupArchive {
    static let photoLimit = 64 * 1024 * 1024
    private static let legacyLimit = 256 * 1024 * 1024
    private static let metadataLimit = 256 * 1024 * 1024
    private static let prefix = Data("{\"photos\":[\n".utf8)
    private static let magic = Data("Next Set encrypted v2\n".utf8)
    private static let chunkSize = 1024 * 1024

    enum Failure: LocalizedError {
        case tooLarge, malformed
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "This backup exceeds the supported size for a single record or legacy file."
            case .malformed: return "This backup is incomplete or damaged."
            }
        }
    }

    struct StagedPhoto {
        let id: UUID
        let date: Date
        let pose: String
        let kg: Double?
        let file: URL
    }

    static func workspace() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NextSetBackup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        return url
    }

    private static func create(_ url: URL) throws -> FileHandle {
        guard FileManager.default.createFile(atPath: url.path, contents: nil,
                    attributes: [.protectionKey: FileProtectionType.complete]) else { throw CocoaError(.fileWriteUnknown) }
        return try FileHandle(forWritingTo: url)
    }

    static func export(from container: ModelContainer, into directory: URL, passphrase: String?,
                       includePhotos: Bool = true) throws -> URL {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let json = directory.appendingPathComponent("Next Set backup.json")
        let file = try create(json)
        do {
            let snapshot = try TrainingBackup(context, includePhotos: false)
            let metadata = try JSONEncoder().encode(snapshot)
            guard metadata.count <= metadataLimit,
                  var fields = try JSONSerialization.jsonObject(with: metadata) as? [String: Any] else { throw Failure.tooLarge }
            fields.removeValue(forKey: "photos")
            let tail = try JSONSerialization.data(withJSONObject: fields)
            try file.write(contentsOf: prefix)
            var first = true
            if includePhotos {
                try context.enumerate(FetchDescriptor<ProgressPhoto>(), batchSize: 1) { photo in
                    try autoreleasepool {
                        let data = photo.imageData
                        guard data.count <= photoLimit else { throw Failure.tooLarge }
                        let row = TrainingBackup.Photo(id: photo.id, date: photo.date, pose: photo.pose, kg: photo.kilograms, data: data)
                        if !first { try file.write(contentsOf: Data(",".utf8)) }
                        try file.write(contentsOf: JSONEncoder().encode(row))
                        try file.write(contentsOf: Data([10]))
                        first = false
                    }
                }
            }
            try file.write(contentsOf: Data("],\n".utf8))
            try file.write(contentsOf: tail.dropFirst())
            try file.close()
        } catch { try? file.close(); throw error }
        guard let passphrase else { return json }
        defer { try? FileManager.default.removeItem(at: json) }
        let encrypted = directory.appendingPathComponent("Next Set backup.nextset")
        try encrypt(json, to: encrypted, passphrase: passphrase)
        return encrypted
    }

    enum Format { case plain, encrypted, legacyEncrypted }

    static func format(of url: URL) throws -> Format {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let head = try handle.read(upToCount: max(prefix.count, magic.count)) ?? Data()
        if head.starts(with: magic) { return .encrypted }
        if head.starts(with: prefix) { return .plain }
        let bytes = try legacyData(url)
        return (try? JSONDecoder().decode(ProtectedBackup.self, from: bytes)) == nil ? .plain : .legacyEncrypted
    }

    static func restore(_ url: URL, to container: ModelContainer, passphrase: String?,
                        preferences: Bool, directory: URL) throws -> Int {
        let json = try unlocked(url, passphrase: passphrase, directory: directory)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var photos: [StagedPhoto] = []
        let snapshot = try read(json) { row in
            let file = directory.appendingPathComponent(UUID().uuidString)
            try row.data.write(to: file, options: .completeFileProtection)
            photos.append(StagedPhoto(id: row.id, date: row.date, pose: row.pose, kg: row.kg, file: file))
        }
        return try snapshot.merge(into: context, restoringPreferences: preferences, stagedPhotos: photos)
    }

    /// Reads a whole backup with the same checks as restoring it, and changes nothing.
    static func inspect(_ url: URL, against container: ModelContainer, passphrase: String? = nil,
                        directory: URL) throws -> BackupReport {
        let json = try unlocked(url, passphrase: passphrase, directory: directory)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        var photoIDs: [UUID] = []
        let snapshot = try read(json) { photoIDs.append($0.id) }
        return try snapshot.report(against: TrainingBackup.Existing(context), photoIDs: photoIDs)
    }

    /// The backup as plain JSON, decrypted into `directory` if it needs to be.
    private static func unlocked(_ url: URL, passphrase: String?, directory: URL) throws -> URL {
        switch try format(of: url) {
        case .plain: return url
        case .encrypted:
            guard let passphrase else { throw Failure.malformed }
            let json = directory.appendingPathComponent(UUID().uuidString)
            try decrypt(url, to: json, passphrase: passphrase)
            return json
        case .legacyEncrypted:
            guard let passphrase else { throw Failure.malformed }
            let box = try JSONDecoder().decode(ProtectedBackup.self, from: legacyData(url))
            let json = directory.appendingPathComponent(UUID().uuidString)
            try box.decrypt(passphrase: passphrase).write(to: json, options: .completeFileProtection)
            return json
        }
    }

    /// Reads a plain backup. Photos are checked and handed over one at a time, so they are never
    /// all in memory. Files made before 2.0 hold their photos in the result instead.
    private static func read(_ json: URL, photo: (TrainingBackup.Photo) throws -> Void) throws -> TrainingBackup {
        let bytes = try Data(contentsOf: json, options: .alwaysMapped)
        if !bytes.starts(with: prefix) {
            guard bytes.count <= legacyLimit else { throw Failure.tooLarge }
            return try JSONDecoder().decode(TrainingBackup.self, from: bytes)
        }
        var first = true
        var start = prefix.count
        while true {
            guard let end = bytes[start...].firstIndex(of: 10) else { throw Failure.malformed }
            var line = bytes[start..<end]
            start = end + 1
            if line.elementsEqual("],".utf8) { break }
            guard line.count <= photoLimit * 2 else { throw Failure.tooLarge }
            if !first {
                guard line.first == 44 else { throw Failure.malformed }
                line = line.dropFirst()
            }
            first = false
            try autoreleasepool {
                let row = try JSONDecoder().decode(TrainingBackup.Photo.self, from: line)
                guard TrainingBackup.validPhoto(row) else { throw Failure.malformed }
                try photo(row)
            }
        }
        guard bytes.count - start <= metadataLimit else { throw Failure.tooLarge }
        var metadata = Data("{\"photos\":[],".utf8)
        metadata.append(contentsOf: bytes[start...])
        return try JSONDecoder().decode(TrainingBackup.self, from: metadata)
    }

    private static func legacyData(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count <= legacyLimit else { throw Failure.tooLarge }
        return data
    }

    // Each frame authenticates its sequence number. A sealed empty final frame
    // and an exact EOF distinguish a complete backup from a truncated prefix.
    private static func associatedData(_ sequence: UInt64) -> Data {
        var result = magic
        withUnsafeBytes(of: sequence.bigEndian) { result.append(contentsOf: $0) }
        return result
    }

    static func encrypt(_ input: URL, to output: URL, passphrase: String) throws {
        let reader = try FileHandle(forReadingFrom: input)
        defer { try? reader.close() }
        let writer = try create(output)
        defer { try? writer.close() }
        let salt = try ProtectedBackup.randomSalt()
        let key = try ProtectedBackup.deriveKey(passphrase: passphrase, salt: salt)
        try writer.write(contentsOf: magic + salt)
        var sequence: UInt64 = 0
        while true {
            let chunk = try reader.read(upToCount: chunkSize) ?? Data()
            let box = try AES.GCM.seal(chunk, using: key, authenticating: associatedData(sequence))
            guard let data = box.combined else { throw Failure.malformed }
            try writer.write(contentsOf: withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) })
            try writer.write(contentsOf: data)
            if chunk.isEmpty { break }
            sequence += 1
        }
        try writer.synchronize()
    }

    static func decrypt(_ input: URL, to output: URL, passphrase: String) throws {
        let reader = try FileHandle(forReadingFrom: input)
        defer { try? reader.close() }
        let writer = try create(output)
        defer { try? writer.close() }
        guard try reader.read(upToCount: magic.count) == magic,
              let salt = try reader.read(upToCount: 16), salt.count == 16 else { throw Failure.malformed }
        let key = try ProtectedBackup.deriveKey(passphrase: passphrase, salt: salt)
        var sequence: UInt64 = 0
        while let header = try reader.read(upToCount: 4), header.count == 4 {
            let size = header.reduce(0) { ($0 << 8) | Int($1) }
            guard (28...(chunkSize + 28)).contains(size),
                  let data = try reader.read(upToCount: size), data.count == size else { throw Failure.malformed }
            let chunk = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key,
                                         authenticating: associatedData(sequence))
            if chunk.isEmpty {
                guard (try reader.read(upToCount: 1) ?? Data()).isEmpty else { throw Failure.malformed }
                try writer.synchronize()
                return
            }
            try writer.write(contentsOf: chunk)
            sequence += 1
        }
        throw Failure.malformed
    }
}
