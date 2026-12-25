import CommonCrypto
import CryptoKit
import Foundation
import Security

struct ProtectedBackup: Codable, Sendable {
    let format: String
    let salt: Data
    let sealed: Data

    // Written inside encrypted backups made before 2.0. It has to stay as it is, or they can't be opened.
    private static let version = "knurlmark-backup-encrypted-1"
    private static let saltSize = 16
    private static let keySize = 32
    private static let rounds: UInt32 = 600_000

    enum Failure: Error {
        case unsupportedFormat
        case protectionFailed
    }

    static func randomSalt() throws -> Data {
        var salt = Data(count: saltSize)
        let random = salt.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let address = bytes.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, bytes.count, address)
        }
        guard random == errSecSuccess else { throw Failure.protectionFailed }

        return salt
    }

    static func encrypt(_ data: Data, passphrase: String) throws -> Data {
        let salt = try randomSalt()
        let key = try deriveKey(passphrase: passphrase, salt: salt)
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(version.utf8))
        guard let sealed = box.combined else { throw Failure.protectionFailed }
        return try JSONEncoder().encode(ProtectedBackup(format: version, salt: salt, sealed: sealed))
    }

    func decrypt(passphrase: String) throws -> Data {
        guard format == Self.version, salt.count == Self.saltSize else { throw Failure.unsupportedFormat }
        let box = try AES.GCM.SealedBox(combined: sealed)
        let key = try Self.deriveKey(passphrase: passphrase, salt: salt)
        return try AES.GCM.open(box, using: key, authenticating: Data(format.utf8))
    }

    static func deriveKey(passphrase: String, salt: Data) throws -> SymmetricKey {
        let password = passphrase.precomposedStringWithCanonicalMapping
        let length = password.utf8.count
        var key = Data(count: keySize)
        let status = key.withUnsafeMutableBytes { output in
            salt.withUnsafeBytes { saltBytes in
                password.withCString { input in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2), input, length,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        output.bindMemory(to: UInt8.self).baseAddress, output.count
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.protectionFailed }
        return SymmetricKey(data: key)
    }
}
