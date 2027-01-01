import Foundation

/// Keeps the news that time is up for when someone is there to see it.
final class MissedAlert {
    /// Without input for this long, there may be nobody at the Mac.
    private static let presence: TimeInterval = 2 * 60

    private let store: TaskStore
    private let secondsSinceInput: () -> TimeInterval
    private let isScreenInUse: () -> Bool
    private let tell: (Milestone, TaskItem) -> Void
    private var missed: (milestone: Milestone, task: TaskItem)?
    private var timer: Timer?

    init(
        store: TaskStore,
        secondsSinceInput: @escaping () -> TimeInterval = TaskStore.systemSecondsSinceInput,
        isScreenInUse: @escaping () -> Bool = TaskStore.systemIsScreenInUse,
        tell: @escaping (Milestone, TaskItem) -> Void
    ) {
        self.store = store
        self.secondsSinceInput = secondsSinceInput
        self.isScreenInUse = isScreenInUse
        self.tell = tell
    }

    func reached(_ milestone: Milestone) {
        guard let task = store.active else { return }
        drop()
        if milestone.remaining > 0 || (secondsSinceInput() < Self.presence && isScreenInUse()) { return tell(milestone, task) }
        missed = (milestone, task)
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The person sees it in another way.
    func drop() {
        timer?.invalidate()
        timer = nil
        missed = nil
    }

    func check() {
        guard let missed else { return }
        // Paused, finished, or with more time by now.
        guard store.running?.id == missed.task.id, store.current(missed.task).minutes == missed.task.minutes,
              store.remaining(of: store.current(missed.task)) <= 0 else { return drop() }
        guard secondsSinceInput() < 2, isScreenInUse() else { return }
        drop()
        tell(missed.milestone, missed.task)
    }
}
