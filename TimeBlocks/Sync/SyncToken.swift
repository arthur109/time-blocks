import Foundation
import Security

/// The token that keeps this device signed in, in the keychain. Each app has its own, so a
/// copy for testing never goes on with the real one's.
nonisolated struct SyncToken: Sendable {
    enum Problem: Error { case keychain(OSStatus) }

    let load: @Sendable () throws -> String?
    /// Nil removes it.
    let save: @Sendable (String?) throws -> Void

    static let keychain = SyncToken(load: {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Problem.keychain(status) }
        return String(decoding: data, as: UTF8.self)
    }, save: { token in
        let removed = SecItemDelete(item as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw Problem.keychain(removed) }
        guard let token else { return }
        var new = item
        new[kSecValueData] = Data(token.utf8)
        // A Live Activity's buttons also work while the phone is locked.
        new[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw Problem.keychain(status) }
    })

    private static var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Bundle.main.bundleIdentifier ?? "Time Blocks",
            kSecAttrAccount: "sync",
        ]
    }
}
