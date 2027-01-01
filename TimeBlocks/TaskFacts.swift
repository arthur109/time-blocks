import Foundation

/// Works out what the details show.
nonisolated enum TaskFacts {
    struct Day: Identifiable {
        let date: Date
        var entries: [Entry]
        var id: Date { date }
    }

    struct Entry: Identifiable {
        let id: Int
        let date: Date
        var text: String
    }

    static func times(of task: TaskItem) -> [(name: String, value: String)] {
        let planned = task.events?.first { $0.kind == .created }?.minutes ?? task.minutes
        let change = task.minutes - planned
        let over = Int((task.tracked / 60).rounded()) - task.minutes
        var facts = [("Spent", DurationText.string(spent: task.tracked)), ("Planned", DurationText.string(minutes: planned))]
        if change != 0 {
            facts.append((change > 0 ? "Extended" : "Shortened", DurationText.string(minutes: abs(change))))
        }
        if over > 0 { facts.append(("Overtime", DurationText.string(minutes: over))) }
        return facts
    }

    /// True for tasks that began before events were recorded.
    static func missesBeginning(_ task: TaskItem) -> Bool {
        task.events?.contains { $0.kind == .created } != true
    }

    static func timeline(of task: TaskItem) -> [Day] {
        var events = task.events ?? []
        if let date = task.archivedAt, !events.contains(where: { $0.kind == .archived }) {
            events.append(TaskEvent(kind: .archived, date: date))
        } else if let date = task.completedAt, !events.contains(where: { $0.kind == .completed }) {
            events.append(TaskEvent(kind: .completed, date: date))
        }

        var days: [Day] = []
        // Where the stretch now running began, to add its length once it ends.
        var start: (day: Int, entry: Int, date: Date)?
        for (index, event) in events.enumerated() {
            let entry = Entry(id: index, date: event.date, text: name(of: event))
            let day = Calendar.current.startOfDay(for: event.date)
            if days.last?.date == day {
                days[days.count - 1].entries.append(entry)
            } else {
                days.append(Day(date: day, entries: [entry]))
            }

            switch event.kind {
            case .started, .resumed:
                start = (days.count - 1, days[days.count - 1].entries.count - 1, event.date)
            case .paused, .idle, .slept, .quit, .completed, .archived:
                if let start {
                    days[start.day].entries[start.entry].text +=
                        " · " + DurationText.string(spent: event.date.timeIntervalSince(start.date))
                }
                start = nil
            case .created, .planned, .restored, .reset:
                break
            }
        }
        return days
    }

    private static func name(of event: TaskEvent) -> String {
        switch event.kind {
        case .created: "Created"
        case .started: "Started"
        case .resumed: "Resumed"
        case .paused: "Paused"
        case .idle: "No activity"
        case .slept: "Away"
        case .quit: "App quit"
        case .planned: "Planned \(DurationText.string(minutes: event.minutes ?? 0))"
        case .reset: "Reset"
        case .completed: "Completed"
        case .archived: "Archived"
        case .restored: "Restored"
        }
    }
}

extension HistoryDay {
    static func name(of day: Date, exact: Bool = false) -> String {
        let calendar = Calendar.current
        if !exact {
            if calendar.isDateInToday(day) { return "Today" }
            if calendar.isDateInYesterday(day) { return "Yesterday" }
        }
        let format = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        return day.formatted(
            calendar.isDate(day, equalTo: .now, toGranularity: .year) ? format : format.year()
        )
    }
}
