import Foundation

nonisolated extension SyncRecords {
    /// What a Live Activity shows. It can be newer than what this device has synced, as the
    /// server changes it while the app is closed.
    struct Shown: Codable {
        var task: String
        var title: String
        var minutes: Int
        var tracked: Int64
        /// Null while it is paused.
        var startedAt: Int64?
    }

    /// Takes that over before someone pauses, starts or finishes it there, so that what they do
    /// merges as if this had been synced before.
    ///
    /// Returns whether the base changed too.
    static func learn(_ shown: Shown, base: inout SyncRecords, mine: inout SyncRecords) -> Bool {
        let (here, there) = (mine.tasks[shown.task], base.tasks[shown.task])
        // Deleted or finished here since.
        if here == nil, there != nil { return false }
        if here?.isOpen == false, there?.isOpen != false { return false }
        // Stopped or started here since.
        if let start = shown.startedAt, here?.isStarted(at: start) == true { return false }
        if let start = mine.timer?.startedAt, mine.timer?.task != base.timer?.task || start != base.timer?.startedAt { return false }

        if shown.startedAt == nil, let here {
            if mine.timer?.startedAt == nil, there?.tracked == shown.tracked { return false }
            if mine.timer?.startedAt != nil, mine.timer?.task == shown.task {
                mine.stop(at: shown.tracked - (there ?? here).tracked)
                return false
            }
        }
        base.learn(shown)
        mine.learn(shown)
        // What was done here and isn't sent yet comes on top.
        if let here, let there { mine.tasks[shown.task]?.tracked += here.tracked - there.tracked }
        return true
    }

    /// The running task stopped after that time. On the server it can still be running, when a
    /// Mac went silent. If that says later when it really stopped, that counts.
    private mutating func stop(at time: Int64) {
        guard let id = timer?.task, let start = timer?.startedAt else { return }
        let end = start + max(0, time)
        tasks[id]?.tracked += end - start
        tasks[id]?.events?.append(.init(kind: TaskEvent.Kind.slept.rawValue, date: end))
        timer?.startedAt = nil
        timer?.changedAt = end
        tidy()
    }

    mutating func learn(_ shown: Shown) {
        if let timer, let other = timer.task, let start = timer.startedAt {
            // Something ended this meanwhile. When, and how much time that makes, comes with
            // the next sync, so until then it is none.
            tasks[other]?.events?.append(.init(kind: TaskEvent.Kind.paused.rawValue, date: start))
        }
        var task = tasks[shown.task] ?? Task(
            title: shown.title, minutes: shown.minutes, day: Date().calendarDay.milliseconds, tracked: 0, events: []
        )
        task.tracked = shown.tracked
        task.completedAt = nil
        task.archivedAt = nil
        if let start = shown.startedAt {
            task.events = (task.events ?? []) + [.init(kind: TaskEvent.Kind.started.rawValue, date: start)]
        }
        tasks[shown.task] = task
        timer = Timer(task: shown.task, startedAt: shown.startedAt, changedAt: shown.startedAt ?? timer?.changedAt ?? 0)
        tidy()
    }
}

private nonisolated extension SyncRecords.Task {
    func isStarted(at date: Int64) -> Bool { events?.contains { $0.isStart && $0.date == date } == true }
}
