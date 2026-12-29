import CryptoKit
import Foundation

/// Describes the latest release. Only the holder of the private key can make one that
/// verifies, so a changed or swapped download is never installed.
nonisolated struct UpdateManifest: Codable {
    let version: String
    let sha256: String
    let signature: String

    static let publicKey = "+wdeYvkBzBryubCDQm+w3tNZmX+mzW0pd6F52HLiQIU="

    func isSigned(by publicKey: String = Self.publicKey) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let signature = Data(base64Encoded: signature)
        else { return false }
        return key.isValidSignature(signature, for: Data("Time Blocks \(version) \(sha256)".utf8))
    }

    func matches(_ download: Data) -> Bool {
        SHA256.hash(data: download).map { String(format: "%02x", $0) }.joined() == sha256
    }

    /// Older versions are refused too, even though they are signed.
    func isNewer(than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }
}
