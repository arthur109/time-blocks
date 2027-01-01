import Foundation

/// When the person comes to the Mac, shows the task that is running since they started it on
/// another device. When they have been back for a while without starting anything, offers to
/// continue the paused task. Each once every time they come back.
final class ReturnReminder {
    private static let delay: TimeInterval = 150
    private static let interval: TimeInterval = 5
    /// How long what runs elsewhere may take to arrive here.
    private static let arrival: TimeInterval = 60

    private let store: TaskStore
    private let secondsSinceInput: () -> TimeInterval
    private let isScreenInUse: () -> Bool
    /// Returns false when now isn't a good moment, to try again shortly.
    private let offer: (TaskItem) -> Bool
    private let showRunning: () -> Bool
    private var timer: Timer?
    private var lastCheck: Date?
    private var awaySince: Date?
    /// Set until something is started, or continuing was offered.
    private var returnedAt: Date?
    /// Set until what runs elsewhere was shown. Opening the app counts as coming, too.
    private var cameAt: Date? = Date()

    init(
        store: TaskStore,
        secondsSinceInput: @escaping () -> TimeInterval = TaskStore.systemSecondsSinceInput,
        isScreenInUse: @escaping () -> Bool = TaskStore.systemIsScreenInUse,
        hasJustStartedUp: Bool = ProcessInfo.processInfo.systemUptime < 600,
        offer: @escaping (TaskItem) -> Bool,
        showRunning: @escaping () -> Bool
    ) {
        self.store = store
        self.secondsSinceInput = secondsSinceInput
        self.isScreenInUse = isScreenInUse
        self.offer = offer
        self.showRunning = showRunning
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

    private func lookAgainSoon() {
        Task {
            try? await Task.sleep(for: .seconds(1))
            check()
        }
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
            if now.timeIntervalSince(awaySince) > TaskStore.shortBreak {
                returnedAt = now
                cameAt = now
            }
            self.awaySince = nil
        }

        if let cameAt {
            let wait = now.timeIntervalSince(cameAt)
            if wait > Self.arrival {
                self.cameAt = nil
            } else if !store.isUpToDate(), wait < TaskStore.patience {
                // What ran before may have stopped since.
                lookAgainSoon()
            } else if store.isStartedElsewhere, showRunning() {
                self.cameAt = nil
            }
        }

        guard let returnedAt else { return }
        if store.running != nil { return self.returnedAt = nil }
        guard now.timeIntervalSince(returnedAt) >= Self.delay, idle < 30, let task = store.paused else { return }
        if offer(task) { self.returnedAt = nil }
    }
}
