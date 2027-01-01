import Foundation

nonisolated extension SyncRecords.Task.Event {
    private func isOne(of kinds: [TaskEvent.Kind]) -> Bool { kinds.contains { $0.rawValue == kind } }

    var isStart: Bool { isOne(of: [.started, .resumed]) }
    var isPause: Bool { isOne(of: [.paused]) || isAutomatic }
    /// The app stopped it, and nobody pressed anything.
    var isAutomatic: Bool { isOne(of: [.idle, .slept, .quit]) }
    var isFinish: Bool { isOne(of: [.completed, .archived]) }
    var isReset: Bool { isOne(of: [.reset]) }
}

nonisolated extension SyncRecords.Task {
    /// Takes these out of the finished stretch that goes on over a stop.
    mutating func leaveOut(_ breaks: [TaskMerge.Stretch], after stop: Int64) {
        guard var events, let end = events.firstIndex(where: { $0.date > stop && ($0.isPause || $0.isFinish || $0.isReset) }),
              let start = events[..<end].lastIndex(where: \.isStart), events[start].date <= stop, !events[end].isReset,
              !events[end...].contains(where: \.isReset) else { return }
        let (last, device) = (events[end].date, events[start].device)
        var (from, left): (Int64, Int64) = (stop, 0)
        var new: [Event] = []
        for other in breaks.sorted(by: { $0 < $1 }) where other.end > from && other.start < last {
            let (begin, until) = (max(other.start, from), min(other.end, last))
            new.append(Event(kind: TaskEvent.Kind.paused.rawValue, date: begin))
            if until < last { new.append(Event(kind: TaskEvent.Kind.resumed.rawValue, date: until, device: device)) }
            left += until - begin
            from = until
        }
        guard left > 0 else { return }
        if from == last, events[end].isPause { events.remove(at: end) }
        events.insert(contentsOf: new, at: end)
        self.events = events
        tracked = max(0, tracked - left)
    }
}

/// One task that changed on both sides, or has to stop because another was started.
///
/// The time spent on it is the stretches between its events, so those are brought together and
/// counted again. What the events don't explain, from before there were any, is added as before.
nonisolated struct TaskMerge {
    typealias Task = SyncRecords.Task
    typealias Event = Task.Event
    typealias Stretch = (start: Int64, end: Int64)

    let base: Task?
    let mine: Task
    let theirs: Task
    let now: Int64
    /// Since when it was running in the base, here and there.
    var known, here, there: Int64?
    /// The device that started it then.
    var knownDevice: String?
    /// It ran on one side until something else was started on the other.
    var stopped: (start: Int64, end: Int64, device: String?)?
    /// Since when it is the one that goes on running. Later afterwards if there were breaks, and
    /// nil if it can't go on.
    var running: Int64?
    /// The device it was started on.
    var device: String?
    /// When other tasks ran after that.
    var breaks: [Stretch] = []

    /// What was newly worked on a task since the base.
    static func added(to base: Task?, in task: Task) -> [Stretch] {
        let new = Set(task.events ?? []).subtracting(base?.events ?? []).filter(\.isStart).map(\.date)
        return Side(task, running: nil).stretches.filter { new.contains($0.start) }
    }

    private struct Side {
        var stretches: [Stretch] = []
        /// Not counted, as the running one covers them, until that turns out to have ended before.
        var inside: [Stretch] = []
        /// When the stretch that is still running really began.
        var open: Int64?
        var reset: Int64?
        /// Milliseconds that the events don't explain.
        var rest: Int64 = 0

        init(_ task: Task, running: Int64?) {
            // What someone did on another device while it was running here is inside that.
            var starts: [Int64] = []
            for event in task.events ?? [] {
                if event.isStart {
                    // A reset already begins anew.
                    if starts.last != event.date { starts.append(event.date) }
                } else if event.isReset {
                    if let began = starts.first {
                        stretches.append((began, max(began, event.date)))
                        starts = [event.date]
                    }
                    reset = event.date
                } else if event.isPause || event.isFinish, let began = starts.last {
                    if starts.count > 1 {
                        inside.append((began, max(began, event.date)))
                    } else if let running, event.date > running {
                        // It still runs, so this wasn't its end.
                        continue
                    } else {
                        stretches.append((began, max(began, event.date)))
                    }
                    starts.removeLast()
                }
            }
            if let running {
                inside.removeAll { $0.start < running }
                let began = min(starts.first ?? running, running)
                // After counting a break after all, what came before it is tracked already.
                if began < running { stretches.append((began, running)) }
                open = began
            }
            rest = task.tracked - Self.length(of: stretches, since: reset)
        }

        /// Which one the timer was running in at that moment.
        func stretch(at date: Int64) -> Int? { stretches.lastIndex { $0.start <= date && $0.end >= date } }
        func goesOn(since date: Int64) -> Bool { open.map { $0 <= date } == true }

        static func length(of stretches: [Stretch], since reset: Int64?) -> Int64 {
            stretches.reduce(0) { $0 + max(0, $1.end - max($1.start, reset ?? .min)) }
        }
    }

    mutating func callAsFunction() -> Task {
        let old = base.map { Side($0, running: known) }
        var mineSide = Side(mine, running: here), theirSide = Side(theirs, running: there)

        func pick<Value: Equatable>(_ value: (Task) -> Value) -> Value {
            if let base, value(mine) == value(base) { value(theirs) } else { value(mine) }
        }
        var result = mine
        result.title = pick(\.title)
        result.minutes = pick(\.minutes)
        result.day = pick(\.day)
        result.completedAt = pick(\.completedAt)
        result.archivedAt = pick(\.archivedAt)
        var events = events()

        // The stretch that both knew about ends where it was first stopped, or where someone
        // stopped it rather than the app.
        var wrongEnds: Set<Int64> = []
        assumptions(in: &theirSide, of: theirs, against: mineSide, of: mine, events: &events, wrongEnds: &wrongEnds)
        assumptions(in: &mineSide, of: mine, against: theirSide, of: theirs, events: &events, wrongEnds: &wrongEnds)
        if let known {
            if !mineSide.goesOn(since: known), !theirSide.goesOn(since: known),
               let here = mineSide.stretch(at: known), let there = theirSide.stretch(at: known) {
                let (endHere, endThere) = (mineSide.stretches[here].end, theirSide.stretches[there].end)
                func isAutomatic(_ task: Task, _ end: Int64) -> Bool { task.events?.contains { $0.date == end && $0.isAutomatic } == true }
                let end = switch (isAutomatic(mine, endHere), isAutomatic(theirs, endThere)) {
                case (true, false): endThere
                case (false, true): endHere
                default: min(endHere, endThere)
                }
                mineSide.stretches[here].end = end
                theirSide.stretches[there].end = end
                wrongEnds.formUnion(Set([endHere, endThere]).subtracting([end]))
            }
        }
        var stretches = mineSide.stretches + theirSide.stretches + mineSide.inside + theirSide.inside
        if let stopped {
            let pieces = Self.pieces(of: (stopped.start, stopped.end), around: stretches)
            stretches += pieces
            events += Self.assumed(pieces, device: stopped.device)
        }

        var reopened: (after: Int64, at: Int64)?
        if let start = running, let closed = result.completedAt ?? result.archivedAt {
            // Each side may have finished it, and the last time counts.
            let finished = events.filter(\.isFinish).map(\.date).max() ?? closed
            if start >= finished {
                // Someone went on with it after that.
                result.completedAt = nil
                result.archivedAt = nil
                reopened = (finished, start)
            } else {
                // It stays finished, with all the time until now.
                let pieces = Self.pieces(of: (start, max(start, now)), around: stretches, endingAt: finished)
                stretches += pieces
                events += Self.assumed(pieces, device: device)
                running = nil
            }
        }
        let reset = [mineSide.reset, theirSide.reset].compactMap(\.self).max()
        if let start = running, let reset, reset > start {
            stretches.append((start, reset))
            running = reset
        }
        if var start = running, !breaks.isEmpty {
            for pause in breaks.sorted(by: { $0 < $1 }) where pause.end > start {
                if pause.start > start { stretches.append((start, pause.start)) }
                start = pause.end
            }
            running = start
            events.append(Event(kind: TaskEvent.Kind.resumed.rawValue, date: start, device: device))
        }
        var inside: [Stretch] = []
        if let running {
            // What was started on a day is for that day.
            if running != known { result.day = min(result.day, here == nil ? theirs.day : mine.day) }
            inside = stretches.filter { $0.start > running }
            stretches = stretches.filter { $0.start < running }.map { ($0.start, min($0.end, running)) }
            // Nothing was finished while it was still running.
            events.removeAll { $0.date > running && ($0.isFinish || $0.kind == TaskEvent.Kind.restored.rawValue) }
        }
        let starts = Set(events.filter(\.isStart).map(\.date))
        stretches = Self.union(stretches, startingAnew: starts)
        inside = Self.union(inside, startingAnew: starts)

        // Finished while it still ran on the other side, so it is finished at the end of that.
        func moved(_ date: Int64) -> Int64 { stretches.first { $0.start < date && date < $0.end }?.end ?? date }
        if let reopened {
            // Nothing was finished while it was still running.
            events.removeAll { $0.isFinish && moved($0.date) != $0.date }
            if moved(reopened.after) == reopened.after {
                events.append(Event(kind: TaskEvent.Kind.restored.rawValue, date: reopened.at))
            }
        }
        for index in events.indices where events[index].isFinish { events[index].date = moved(events[index].date) }
        result.completedAt = result.completedAt.map(moved)
        result.archivedAt = result.archivedAt.map(moved)

        result.events = Self.fitted(events, to: stretches, inside: inside, running: running, wrongEnds: wrongEnds)

        let rest = if mineSide.reset != theirSide.reset {
            mineSide.reset == reset ? mineSide.rest : theirSide.rest
        } else if let old, old.reset == reset {
            theirSide.rest + mineSide.rest - old.rest
        } else {
            max(mineSide.rest, theirSide.rest)
        }
        result.tracked = max(0, rest + Side.length(of: stretches, since: reset))
        return result
    }

    /// Nobody knew yet when a stretch really ended, so it was assumed to go on beside everything
    /// else. Now the side that ran it has told.
    private func assumptions(
        in side: inout Side, of task: Task, against real: Side, of other: Task, events: inout [Event], wrongEnds: inout Set<Int64>
    ) {
        guard let known, !real.goesOn(since: known), let index = side.stretch(at: known), let end = real.stretch(at: known) else { return }
        let heard = Set(base?.events ?? []).union(other.events ?? [])
        let made = (task.events ?? []).filter { $0.kind == TaskEvent.Kind.resumed.rawValue && $0.device == knownDevice && !heard.contains($0) }
        let isAssumed = side.stretches.indices.map { index in
            index > 0 && side.stretches[index - 1].end == side.stretches[index].start
                && made.contains { $0.date == side.stretches[index].start }
        }
        guard isAssumed.contains(true) else { return }
        let wrong = zip(side.stretches, isAssumed).filter(\.1).map(\.0)
        events.removeAll { event in made.contains(event) && wrong.contains { $0.start == event.date } }
        wrongEnds.formUnion(wrong.map(\.end))
        side.stretches[index].end = real.stretches[end].end
        side.stretches = zip(side.stretches, isAssumed).filter { !$1 }.map(\.0)
    }

    /// What is left of an assumed stretch beside those that someone really started.
    private static func pieces(of whole: Stretch, around others: [Stretch], endingAt end: Int64? = nil) -> [Stretch] {
        var (pieces, start): ([Stretch], Int64) = ([], whole.start)
        func add(until end: Int64) { if end > start { pieces.append((start, end)) } }
        for other in others.sorted(by: { $0 < $1 }) where other.end > start && other.start < whole.end {
            add(until: other.start)
            start = max(start, other.end)
        }
        add(until: whole.end)
        guard let end else { return pieces }
        return pieces.flatMap { $0.start < end && end < $0.end ? [($0.start, end), (end, $0.end)] : [$0] }
    }

    /// The starts of all but the first one, which has its own. The app never resumes something
    /// in the very moment it ends, so that tells them from what someone did.
    private static func assumed(_ pieces: [Stretch], device: String?) -> [Event] {
        pieces.dropFirst().map { Event(kind: TaskEvent.Kind.resumed.rawValue, date: $0.start, device: device) }
    }

    /// Everything in either one, except stretches and endings that were in the base and are
    /// missing on one side.
    private func events() -> [Event] {
        let known = Set((base?.events ?? []).filter { $0.isStart || $0.isPause || $0.isFinish })
        let (here, there) = (Set(mine.events ?? []), Set(theirs.events ?? []))
        return Self.sorted(
            (theirs.events ?? []).filter { here.contains($0) || !known.contains($0) }
                + (mine.events ?? []).filter { !there.contains($0) && !known.contains($0) }
        )
    }

    /// By date. In the same moment, one stretch ends before the next one starts.
    private static func sorted(_ events: [Event]) -> [Event] {
        func rank(_ event: Event) -> Int { event.isPause ? 0 : event.isFinish ? 1 : event.isStart ? 3 : 2 }
        return events.enumerated()
            .sorted { ($0.element.date, rank($0.element), $0.offset) < ($1.element.date, rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Stretches that overlap become one, and so do those that go on from the last one without
    /// being started anew.
    private static func union(_ stretches: [Stretch], startingAnew starts: Set<Int64>) -> [Stretch] {
        var result: [Stretch] = []
        for next in stretches.sorted(by: { $0 < $1 }) where next.start < next.end {
            if let last = result.last, next.start < last.end || next == last || (next.start == last.end && !starts.contains(next.start)) {
                result[result.count - 1].end = max(last.end, next.end)
            } else {
                result.append(next)
            }
        }
        return result
    }

    /// Leaves one start and one end for each stretch.
    private static func fitted(
        _ events: [Event], to stretches: [Stretch], inside: [Stretch], running: Int64?, wrongEnds: Set<Int64>
    ) -> [Event] {
        var starts = Set((stretches + inside).map(\.start)), ends = Set((stretches + inside).map(\.end))
        if let running {
            let goesOn = stretches.last?.end == running && !events.contains { ($0.isStart || $0.isFinish) && $0.date == running }
            if goesOn { ends.remove(running) } else { starts.insert(running) }
        }
        var left = ends
        var result = events.filter { event in
            if event.isStart { return starts.remove(event.date) != nil }
            if event.isFinish || event.isReset { left.remove(event.date) }
            guard event.isPause else { return true }
            if ends.remove(event.date) != nil {
                left.remove(event.date)
                return true
            }
            // From before the beginning was recorded.
            return !wrongEnds.contains(event.date) && !stretches.contains { $0.start < event.date && event.date <= $0.end }
                && running.map { event.date < $0 } != false
        }
        result += left.map { Event(kind: TaskEvent.Kind.paused.rawValue, date: $0) }
        // Such as what goes on after a reset, when what came before it ended earlier.
        result += starts.map { Event(kind: TaskEvent.Kind.started.rawValue, date: $0) }
        return sorted(result)
    }
}
