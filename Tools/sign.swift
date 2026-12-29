// Signs a release so installed copies accept it, or makes the key pair the first time.
//   swift Tools/sign.swift key <private key file>
//   swift Tools/sign.swift manifest <private key file> <version> <zip>
import CryptoKit
import Foundation

let arguments = CommandLine.arguments
let keyFile = URL(filePath: arguments[2])

switch arguments[1] {
case "key":
    guard !FileManager.default.fileExists(atPath: keyFile.path) else { fatalError("There is already a key") }
    let key = Curve25519.Signing.PrivateKey()
    FileManager.default.createFile(
        atPath: keyFile.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
        attributes: [.posixPermissions: 0o600]
    )
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "manifest":
    let secret = try String(contentsOf: keyFile, encoding: .utf8)
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: secret)!)
    let version = arguments[3]
    let hash = SHA256.hash(data: try Data(contentsOf: URL(filePath: arguments[4])))
        .map { String(format: "%02x", $0) }.joined()
    let signature = try key.signature(for: Data("Time Blocks \(version) \(hash)".utf8))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let manifest = ["version": version, "sha256": hash, "signature": signature.base64EncodedString()]
    print(String(decoding: try encoder.encode(manifest), as: UTF8.self))
default:
    fatalError("Unknown command")
}
