import Foundation

/// Offers to continue the paused task when the person has been back at the Mac for a while
/// without starting anything. Once each time they come back.
final class ReturnReminder {
    private static let delay: TimeInterval = 150
    private static let interval: TimeInterval = 5

    private let store: TaskStore
    private let secondsSinceInput: () -> TimeInterval
    private let isScreenInUse: () -> Bool
    /// Returns false when now isn't a good moment, to try again shortly.
    private let offer: (TaskItem) -> Bool
    private var timer: Timer?
    private var lastCheck: Date?
    private var awaySince: Date?
    /// Set until something is started, or continuing was offered.
    private var returnedAt: Date?

    init(
        store: TaskStore,
        secondsSinceInput: @escaping () -> TimeInterval = TaskStore.systemSecondsSinceInput,
        isScreenInUse: @escaping () -> Bool = TaskStore.systemIsScreenInUse,
        hasJustStartedUp: Bool = ProcessInfo.processInfo.systemUptime < 600,
        offer: @escaping (TaskItem) -> Bool
    ) {
        self.store = store
        self.secondsSinceInput = secondsSinceInput
        self.isScreenInUse = isScreenInUse
        self.offer = offer
        // Turning on the Mac is coming back, too.
        if hasJustStartedUp { awaySince = .distantPast }
    }

    func start() {
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(now: Date = Date()) {
        let idle = secondsSinceInput()
        // Nothing is checked while the Mac sleeps.
        if let lastCheck, now.timeIntervalSince(lastCheck) > 6 * Self.interval { awaySince = awaySince ?? lastCheck }
        lastCheck = now

        guard isScreenInUse(), idle < TaskStore.idleLimit else {
            awaySince = awaySince ?? now
            return
        }
        if let awaySince {
            if now.timeIntervalSince(awaySince) > TaskStore.shortBreak { returnedAt = now }
            self.awaySince = nil
        }

        guard let returnedAt else { return }
        if store.running != nil { return self.returnedAt = nil }
        guard now.timeIntervalSince(returnedAt) >= Self.delay, idle < 30, let task = store.paused else { return }
        if offer(task) { self.returnedAt = nil }
    }
}
