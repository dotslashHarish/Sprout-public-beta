import CommonCrypto
import CryptoKit
import Foundation

/// Packs your data for the cloud: compressed, then encrypted with a key made from your sync password.
/// Google only ever sees the scrambled result; without the password nobody can read it, Google included.
enum CloudCrypto {
    static let rounds: UInt32 = 310_000          // PBKDF2-SHA256, as recommended for passwords

    static func newSalt() -> Data { Data((0..<16).map { _ in UInt8.random(in: 0...255) }) }

    /// The same password and salt always give the same key, on any phone.
    static func key(password: String, salt: Data) -> SymmetricKey? {
        let pw = Array(password.utf8)
        guard !pw.isEmpty else { return nil }
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pw.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        }
        return status == kCCSuccess ? SymmetricKey(data: out) : nil
    }

    static func seal(_ plain: Data, key: SymmetricKey) throws -> Data {
        let small = try (plain as NSData).compressed(using: .zlib) as Data
        guard let box = try AES.GCM.seal(small, using: key).combined else { throw APIError(message: "Couldn't encrypt your data.") }
        return box
    }

    static func open(_ sealed: Data, key: SymmetricKey) throws -> Data {
        guard let box = try? AES.GCM.SealedBox(combined: sealed), let small = try? AES.GCM.open(box, using: key) else {
            throw APIError(message: "That sync password doesn't match the one your data was saved with.")
        }
        return try (small as NSData).decompressed(using: .zlib) as Data
    }
}
