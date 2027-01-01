import Foundation
import Security
#if os(macOS)
import IOKit
#endif

/// A random id for this installation. Preferences move along to a new Mac or iPhone, and then
/// there would be two with the same id, each stopping what the other one started. So it is kept
/// with what tells the machines apart.
nonisolated enum DeviceID {
    /// Whether the preferences came from another machine. Nobody is signed in on this one then.
    static var isCopied: Bool { found.isCopied }
    static var current: String { found.id }

    private static let found = find(in: .standard, machine: machine())

    static func find(in defaults: UserDefaults, machine: String?) -> (id: String, isCopied: Bool) {
        let (key, machineKey) = ("deviceID", "deviceIDMachine")
        let saved = defaults.string(forKey: key), old = defaults.string(forKey: machineKey)
        // If it can't be told right now, it is most likely the same.
        let isCopied = saved != nil && old != nil && machine != nil && old != machine
        let id = isCopied ? nil : saved
        let current = id ?? UUID().uuidString.lowercased()
        if id == nil { defaults.set(current, forKey: key) }
        if let machine, old != machine { defaults.set(machine, forKey: machineKey) }
        return (current, isCopied)
    }

    #if os(macOS)
    private static func machine() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, nil, 0)?.takeRetainedValue() as? String
    }
    #else
    /// Something random in the part of the keychain that never leaves the device.
    private static func machine() -> String? {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Bundle.main.bundleIdentifier ?? "Time Blocks",
            kSecAttrAccount: "machine",
        ]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return String(decoding: data, as: UTF8.self) }
        guard status == errSecItemNotFound else { return nil }
        let made = UUID().uuidString
        let new: [CFString: Any] = [
            kSecValueData: Data(made.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemAdd(item.merging(new) { $1 } as CFDictionary, nil) == errSecSuccess ? made : nil
    }
    #endif
}
