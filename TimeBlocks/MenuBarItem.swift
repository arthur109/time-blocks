import AppKit

/// The app's item in the menu bar and the panel under it, which SwiftUI doesn't expose.
enum MenuBarItem {
    /// There can be spare windows for the item that aren't on any screen.
    static var window: NSWindow? {
        windows.first { window in
            window.className.contains("StatusBar")
                && NSScreen.screens.contains { $0.frame.contains(window.frame.insetBy(dx: 1, dy: 1)) }
        }
    }

    /// None while the app is still starting. NSApp doesn't exist until then.
    private static var windows: [NSWindow] { (NSApp as NSApplication?)?.windows ?? [] }

    static var isPanelOpen: Bool { !panels.isEmpty }

    /// The panel, and any menu opened from it.
    static var panels: [NSWindow] {
        windows.filter { $0.isVisible && $0.level == .popUpMenu }
    }

    static func open() {
        guard !isPanelOpen, let item else { return }
        // Only clicks open the panel officially. If this ever goes away, they still do.
        let request = Selector(("_requestExpandedInterfaceSession"))
        if #available(macOS 27, *), item.responds(to: request) {
            item.perform(request)
        } else {
            item.button?.performClick(nil)
        }
    }

    static func close() {
        guard isPanelOpen, let item else { return }
        if #available(macOS 27, *), let session = item.expandedInterfaceSession {
            session.cancel()
        } else {
            item.button?.performClick(nil)
        }
    }

    private static var item: NSStatusItem? {
        guard let window, window.responds(to: Selector(("statusItem"))) else { return nil }
        return window.value(forKey: "statusItem") as? NSStatusItem
    }
}

/// Opens the panel when the pointer rests on the menu bar item, and closes it again when
/// the pointer leaves, unless it was used in between. Then it stays, as after a click.
final class HoverOpener {
    private static let openDelay: TimeInterval = 0.15
    private static let closeDelay: TimeInterval = 0.3
    /// Close enough to the menu bar to start watching the pointer.
    private static let nearby: CGFloat = 150

    private let pointer: () -> NSPoint
    private var timer: Timer?
    private var listener: Any?
    /// Opened by hovering, and not used yet.
    private var isPeeking = false
    /// It takes a moment to open, so not being open yet doesn't mean it was closed.
    private var wasOpen = false
    /// The panel was open since the pointer got to the item, so it has to leave first.
    private var hasOpened = false
    private var enteredItem: Date?
    private var leftPanel: Date?

    init(pointer: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.pointer = pointer
        // Once the app is running. Asking for events any earlier keeps every click and
        // movement in the panel from reaching it.
        Task { startMonitoring() }
    }

    private func startMonitoring() {
        listen()
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard MenuBarItem.isPanelOpen else { return }
                self?.watch()
                // The app is never the active one while its panel is open.
                MenuBarItem.panels.forEach { $0.allowsToolTipsWhenApplicationIsInactive = true }
            }
        }
        NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            if event.window?.level == .popUpMenu { self?.isPeeking = false }
            return event
        }
    }

    /// Seeing the pointer move over other apps needs no permission. But as long as an app
    /// listens to that, macOS holds back the movement in its own windows, up to seconds, and
    /// with it all hovering in the panel. So this never listens while the panel is open.
    private func listen() {
        guard listener == nil else { return }
        listener = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            guard let self, isNearMenuBar else { return }
            watch()
        }
    }

    /// No events come in while the pointer is over the item itself, so from nearby on, this
    /// looks for itself instead.
    private func watch() {
        if let listener { NSEvent.removeMonitor(listener) }
        listener = nil
        guard timer == nil else { return }
        // Not while a menu is open, which can reach outside the panel.
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    private var isNearMenuBar: Bool {
        let point = pointer()
        return NSScreen.screens.contains {
            $0.frame.insetBy(dx: 0, dy: -1).contains(point) && $0.frame.maxY - point.y < Self.nearby
        }
    }

    private func check() {
        // The top row of the screen counts too.
        let isOnItem = MenuBarItem.window?.frame.insetBy(dx: 0, dy: -1).contains(pointer()) == true
        let isOpen = MenuBarItem.isPanelOpen

        defer { wasOpen = isOpen }

        if isPeeking, wasOpen, !isOpen {
            isPeeking = false
            // A click right after it opened by itself was meant to open it, not to close it.
            if isOnItem, Self.secondsSinceClick < 0.5 { return MenuBarItem.open() }
        }

        if isOnItem {
            hasOpened = hasOpened || isOpen
            enteredItem = enteredItem ?? Date()
            if !hasOpened, NSEvent.pressedMouseButtons == 0, enteredItem!.timeIntervalSinceNow < -Self.openDelay {
                hasOpened = true
                isPeeking = true
                MenuBarItem.open()
            }
        } else {
            hasOpened = false
            enteredItem = nil
        }

        // There is a small gap between the item and the panel.
        let isInside = isOnItem || NSEvent.pressedMouseButtons != 0
            || MenuBarItem.panels.contains { $0.frame.insetBy(dx: -6, dy: -6).contains(pointer()) }
        if isPeeking, !isInside {
            leftPanel = leftPanel ?? Date()
            if leftPanel!.timeIntervalSinceNow < -Self.closeDelay {
                isPeeking = false
                MenuBarItem.close()
            }
        } else {
            leftPanel = nil
        }

        if !isPeeking, !isOpen, !isNearMenuBar {
            timer?.invalidate()
            timer = nil
            listen()
        }
    }

    private static var secondsSinceClick: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
    }
}
