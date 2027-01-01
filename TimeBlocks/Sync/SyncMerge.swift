import Foundation

/// Merging, with the rules in Server/API.md. In short: no recorded time is lost, the same time
/// counts once, and what someone does on one device affects only what that device knew about.
nonisolated extension SyncRecords {
    /// The timer while it is running, since `start`.
    private struct Run: Equatable {
        var task: String
        var start: Int64

        init?(_ timer: Timer?) {
            guard let task = timer?.task, let start = timer?.startedAt else { return nil }
            (self.task, self.start) = (task, start)
        }
    }

    /// Brings together what changed here and elsewhere since both were the same as `base`.
    static func merged(
        base: SyncRecords, mine: SyncRecords, theirs: SyncRecords, now: Int64 = Date().milliseconds
    ) -> SyncRecords {
        brought(
            base: base, mine: mine.withoutWrongBreaks(since: base, beside: theirs),
            theirs: theirs.withoutWrongBreaks(since: base, beside: mine), now: now
        )
    }

    /// Someone kept the time of a break, not knowing that another task ran elsewhere meanwhile.
    /// That time is for the other one.
    private func withoutWrongBreaks(since base: SyncRecords, beside others: SyncRecords) -> SyncRecords {
        var result = self
        for (id, task) in tasks {
            guard let old = base.tasks[id], old != task else { continue }
            let kept = Set(old.events ?? []).subtracting(task.events ?? []).filter(\.isAutomatic).map(\.date)
            guard !kept.isEmpty else { continue }
            let breaks = others.tasks.filter { $0.key != id }.flatMap { TaskMerge.added(to: base.tasks[$0.key], in: $0.value) }
            for stop in kept { result.tasks[id]?.leaveOut(breaks, after: stop) }
        }
        return result
    }

    private static func brought(base: SyncRecords, mine: SyncRecords, theirs: SyncRecords, now: Int64) -> SyncRecords {
        var result = theirs
        result.devices.merge(mine.devices) { $1 }

        let known = Run(base.timer), here = Run(mine.timer), there = Run(theirs.timer)
        // What goes on, and what ran until that was started on the other device.
        var running: Run?, stopped: Run?
        switch (here == known ? nil : here, there == known ? nil : there) {
        case (let here?, let there?):
            running = (here.start, here.task) > (there.start, there.task) ? here : there
            if here != there { stopped = running == here ? there : here }
        case (let started?, nil), (nil, let started?): running = started
        // Pausing it anywhere pauses it everywhere.
        case (nil, nil): running = here == there ? here : nil
        }

        /// Deleted on one side. It only comes back if someone worked on it on the other.
        func isKept(_ id: String) -> Bool {
            let (here, there) = (mine.tasks[id], theirs.tasks[id])
            guard let old = base.tasks[id], here == nil || there == nil else { return true }
            return Set((here ?? there)?.events ?? []).subtracting(old.events ?? []).contains(where: \.isStart)
        }
        if let known, here == known || there == known, isKept(known.task),
           mine.tasks[known.task] == nil || theirs.tasks[known.task] == nil {
            // Nothing says when it stopped where it was deleted.
            if running == nil { running = known } else if running != known { stopped = known }
        }

        // Keeping the time of a break says so only afterwards. What ran elsewhere meanwhile wasn't
        // known then, and that time is for the other tasks.
        let original = running
        var breaks: [(start: Int64, end: Int64)] = []
        if let running, running != known {
            let (timer, others) = running == here ? (mine.timer, theirs) : (theirs.timer, mine)
            if let until = timer?.changedAt, until > running.start {
                breaks = others.tasks.filter { $0.key != running.task }
                    .flatMap { TaskMerge.added(to: base.tasks[$0.key], in: $0.value) }
                    .filter { $0.end > running.start && $0.start < until }
            }
        }

        for id in Set(mine.tasks.keys).union(theirs.tasks.keys) {
            let old = base.tasks[id]
            var (here, there) = (mine.tasks[id], theirs.tasks[id])
            guard isKept(id) else {
                result.tasks[id] = nil
                continue
            }
            if let old { (here, there) = (here ?? old, there ?? old) }
            let until = stopped.flatMap { $0.task == id ? original?.start : nil }
            let isRunning = original?.task == id
            let isCut = until != nil || (isRunning && !breaks.isEmpty)
            if !isCut, here == old || here == there {
                result.tasks[id] = there
            } else if !isCut, there == old {
                result.tasks[id] = here
            } else if let here = here ?? there, let there = there ?? old ?? mine.tasks[id] {
                var merge = TaskMerge(base: old, mine: here, theirs: there, now: now)
                merge.known = known.flatMap { $0.task == id ? $0.start : nil }
                merge.here = Run(mine.timer).flatMap { $0.task == id ? $0.start : nil }
                merge.there = Run(theirs.timer).flatMap { $0.task == id ? $0.start : nil }
                // Where it was deleted, nothing says when it stopped. Where it never was, it is the same.
                if mine.tasks[id] == nil { merge.here = old == nil ? merge.there : merge.known }
                if theirs.tasks[id] == nil { merge.there = old == nil ? merge.here : merge.known }
                merge.knownDevice = base.timer?.device
                merge.stopped = until.flatMap { until in
                    stopped.map { ($0.start, max($0.start, until), (original == Run(theirs.timer) ? mine : theirs).timer?.device) }
                }
                if isRunning {
                    merge.running = original?.start
                    merge.breaks = breaks
                    merge.device = (original == Run(theirs.timer) ? theirs : mine).timer?.device
                }
                result.tasks[id] = merge()
                if isRunning {
                    if let start = merge.running { running?.start = start } else { running = nil }
                }
            }
        }

        if let running {
            result.timer = original == Run(theirs.timer) ? theirs.timer : mine.timer
            result.timer?.startedAt = running.start
        } else {
            result.timer = paused(base: base.timer, mine: mine.timer, theirs: theirs.timer) { result.tasks[$0]?.isOpen == true }
        }

        if theirs.order == base.order || theirs.order == nil {
            result.order = mine.order
        } else if mine.order != base.order, let mine = mine.order, let theirs = theirs.order {
            result.order = Order(tasks: theirs.tasks + mine.tasks.filter { !theirs.tasks.contains($0) })
        }
        result.tidy()
        return result
    }

    /// The task to show while nothing runs.
    private static func paused(base: Timer?, mine: Timer?, theirs: Timer?, isOpen: (String) -> Bool) -> Timer? {
        func isSame(_ a: Timer?, _ b: Timer?) -> Bool { a?.task == b?.task && a?.startedAt == b?.startedAt }
        guard let mine else { return theirs }
        guard let theirs else { return mine }
        var chosen: Timer
        if mine == base || (isSame(mine, base) && theirs != base) {
            chosen = theirs
        } else if isSame(theirs, base) {
            chosen = mine
        } else {
            // What someone went on to says more than having finished with what was there before.
            func isNew(_ timer: Timer) -> Bool { timer.task.map { $0 != base?.task && isOpen($0) } == true }
            if isNew(mine) != isNew(theirs) {
                chosen = isNew(mine) ? mine : theirs
            } else {
                chosen = mine.changedAt > theirs.changedAt ? mine : theirs
            }
        }
        chosen.startedAt = nil
        return chosen
    }

    /// The order names exactly the open tasks, the timer only an open one, and its alerts are
    /// those for the task as it is.
    mutating func tidy() {
        var seen: Set<String> = []
        let named = (order?.tasks ?? []).filter { tasks[$0]?.isOpen == true && seen.insert($0).inserted }
        let missing = tasks.filter { $0.value.isOpen && !seen.contains($0.key) }
            .sorted { ($0.value.day, $0.key) < ($1.value.day, $1.key) }.map(\.key)
        order = Order(tasks: named + missing)

        guard var timer else { return }
        if let id = timer.task, tasks[id]?.isOpen != true {
            timer.task = nil
            timer.startedAt = nil
        }
        timer.alerts = timer.task.flatMap { tasks[$0] }.map { timer.alerts(for: $0) } ?? []
        self.timer = timer
    }
}

private nonisolated extension SyncRecords.Timer {
    func alerts(for task: SyncRecords.Task) -> [Alert] {
        guard let startedAt else { return [] }
        let end = startedAt - task.tracked + Int64(task.minutes) * 60_000
        return Milestone.all(minutes: task.minutes)
            .map { Alert(date: end - Int64($0.remaining) * 1000, text: $0.text) }
            .filter { $0.date > startedAt }
    }
}
