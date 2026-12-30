import AppKit

/// The permission to record the screen, which macOS asks for once.
enum ScreenAccess {
    private static let key = "askedToSeeScreen"
    /// When the app itself last asked, which comes before macOS does.
    private static let offeredKey = "offeredToSeeScreen"
    private static let settledKey = "settledSeeingScreen"
    private static let refusedKey = "refusedSeeingScreen"

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }
    static var wasAskedFor: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Nobody has said yes or no yet, to the app or to macOS. Unanswered offers come back the
    /// next day.
    static var isOpenQuestion: Bool {
        !isAllowed && !wasAskedFor && !UserDefaults.standard.bool(forKey: settledKey)
    }
    static var canOffer: Bool {
        let last = UserDefaults.standard.object(forKey: offeredKey) as? Date
        return isOpenQuestion && last.map(Calendar.current.isDateInToday) != true
    }

    static func offered() {
        UserDefaults.standard.set(Date(), forKey: offeredKey)
    }

    /// From then on, only Settings asks.
    static func refuse() {
        UserDefaults.standard.set(true, forKey: settledKey)
        UserDefaults.standard.set(true, forKey: refusedKey)
    }

    static func ask() {
        guard !isAllowed else { return }
        UserDefaults.standard.set(true, forKey: settledKey)
        UserDefaults.standard.removeObject(forKey: refusedKey)
        UserDefaults.standard.set(true, forKey: key)
        CGRequestScreenCaptureAccess()
    }

    /// macOS reopens the app after the person allowed it, and the timer carries on.
    static func continueAfterReopening(_ store: TaskStore) {
        guard isAllowed else { return }
        if wasAskedFor { store.continueAfterReopening() }
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.set(true, forKey: settledKey)
    }

    /// System Settings only lists the app once macOS has asked.
    static func allow() {
        let hasMacOSAsked = !isOpenQuestion && !UserDefaults.standard.bool(forKey: refusedKey)
        hasMacOSAsked ? openSettings() : ask()
    }

    private static func openSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        )
    }
}
