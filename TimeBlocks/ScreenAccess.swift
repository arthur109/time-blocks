import AppKit

/// The permission to record the screen, which macOS asks for once.
enum ScreenAccess {
    private static let key = "askedToSeeScreen"
    /// When the app itself last asked, which comes before macOS does.
    private static let offeredKey = "offeredToSeeScreen"
    private static let settledKey = "settledSeeingScreen"
    private static let refusedKey = "refusedSeeingScreen"

    /// Right away, without reopening the app.
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() || canReadTitles }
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

    /// Whether the first launch can ask already. Otherwise a popup does, once the Mac can do it.
    static var canAskNewcomer: Bool {
        guard #available(macOS 27.0, *) else { return false }
        return ScreenReader.isAvailable && isOpenQuestion
    }
    /// The app was just reopened with the permission it had asked for.
    static var isBackFromAsking: Bool { isAllowed && wasAskedFor }

    /// Once it said no, the official check keeps saying so until the app is reopened, although
    /// everything works as soon as the person allows it. But only who is allowed gets to know the
    /// titles of other apps' windows.
    private static var canReadTitles: Bool {
        windows(.optionAll).contains {
            $0[kCGWindowLayer] as? Int == 0 && $0[kCGWindowOwnerPID] as? pid_t != getpid()
                && ($0[kCGWindowName] as? String)?.isEmpty == false
        }
    }

    private static func windows(_ which: CGWindowListOption) -> [[CFString: Any]] {
        CGWindowListCopyWindowInfo(which, kCGNullWindowID) as? [[CFString: Any]] ?? []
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

    /// Returns once the person is done with what macOS asks, and with System Settings if they
    /// went there. If macOS doesn't ask, as it only does so once, System Settings comes up.
    static func untilAnswered(while isNeeded: () -> Bool) async {
        var hasAsked = isAsking, quiet = 0
        while isNeeded() {
            try? await Task.sleep(for: .seconds(1))
            if isAsking {
                hasAsked = true
                quiet = 0
            } else {
                quiet += 1
            }
            // It can take a moment to come up, and then again for System Settings.
            guard quiet >= (hasAsked ? 2 : 5) else { continue }
            if hasAsked || isAllowed { return }
            hasAsked = true
            quiet = -3
            openSettings()
        }
    }

    /// The question is a window of its own, over whichever app is in front. System Settings
    /// wants a fingerprint or a password, which comes from something that isn't an app.
    private static var isAsking: Bool {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier == "com.apple.systempreferences" || front?.activationPolicy != .regular { return true }
        return windows(.optionOnScreenOnly).contains { $0[kCGWindowOwnerName] as? String == "universalAccessAuthWarn" }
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
