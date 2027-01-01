import Foundation

/// Asks once a day for a plan, some time after the person started using the Mac, unless
/// there is one by then.
final class DayPlan {
    private static let delay: TimeInterval = 10 * 60
    /// Working past midnight still belongs to the day before.
    private static let dayStart: TimeInterval = 5 * 3600
    private static let startedKey = "dayStartedAt"
    private static let askedKey = "dayAskedAt"

    private let store: TaskStore
    private let isInUse: () -> Bool
    /// Returns false when now isn't a good moment, to try again shortly.
    private let ask: () -> Bool
    private var timer: Timer?

    init(store: TaskStore, isInUse: @escaping () -> Bool = DayPlan.systemIsInUse, ask: @escaping () -> Bool) {
        self.store = store
        self.isInUse = isInUse
        self.ask = ask
    }

    func start() {
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // Not right now: while the app is still starting, it has no windows to ask about.
        timer.fireDate = Date().addingTimeInterval(3)
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check(now: Date = Date()) {
        guard isInUse() else { return }
        let defaults = UserDefaults.standard
        guard let started = defaults.object(forKey: Self.startedKey) as? Date, isSameDay(started, now) else {
            // The very first time, there is no telling when the day began.
            if defaults.object(forKey: Self.startedKey) == nil { defaults.set(now, forKey: Self.askedKey) }
            defaults.set(now, forKey: Self.startedKey)
            return
        }
        if let asked = defaults.object(forKey: Self.askedKey) as? Date, isSameDay(asked, now) { return }
        guard now.timeIntervalSince(started) >= Self.delay, !store.hasAdded(since: started) else { return }
        if hasPlan(on: now) || ask() { defaults.set(now, forKey: Self.askedKey) }
    }

    /// Working on something already, or today's tasks were put there the evening before. What is
    /// left over from earlier days isn't a plan for this one.
    private func hasPlan(on now: Date) -> Bool {
        store.running != nil || store.state.tasks.contains {
            $0.archivedAt == nil && $0.day.calendarDay == now.calendarDay
        }
    }

    private func isSameDay(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a.addingTimeInterval(-Self.dayStart), inSameDayAs: b.addingTimeInterval(-Self.dayStart))
    }

    nonisolated static func systemIsInUse() -> Bool {
        TaskStore.systemSecondsSinceInput() < 30 && TaskStore.systemIsScreenInUse()
    }
}
