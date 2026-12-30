import AppKit

/// The permission to record the screen, which macOS asks for once.
enum ScreenAccess {
    private static let key = "askedToSeeScreen"

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }
    static var wasAskedFor: Bool { UserDefaults.standard.bool(forKey: key) }

    static func ask() {
        guard !isAllowed else { return }
        UserDefaults.standard.set(true, forKey: key)
        CGRequestScreenCaptureAccess()
    }

    /// macOS reopens the app after the person allowed it, and the timer carries on.
    static func continueAfterReopening(_ store: TaskStore) {
        guard isAllowed else { return }
        if wasAskedFor { store.continueAfterReopening() }
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func openSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        )
    }
}
