import SwiftUI

/// Does what the `timeblocks` command asks, the same way as the panel does.
final class CommandRunner {
    private struct Failure: Error { let text: String }

    private let store: TaskStore
    private let needsSignIn: () -> Bool
    /// Waited for the other devices once already, without hearing from them.
    private var hasGivenUp = false

    init(store: TaskStore, needsSignIn: @escaping () -> Bool) {
        self.store = store
        self.needsSignIn = needsSignIn
    }

    func run(_ request: CommandRequest) async -> CommandAnswer {
        await waitForOtherDevices()
        // Nothing else shows then either.
        guard !needsSignIn() else {
            return CommandAnswer(error: "Nobody is signed in to Time Blocks. Click it in the menu bar and sign in first.")
        }
        store.refresh()
        do {
            return try answer(request)
        } catch {
            return CommandAnswer(error: (error as? Failure)?.text ?? error.localizedDescription)
        }
    }

    /// Right after the app opens or the Mac wakes, a task may have changed on the phone.
    private func waitForOtherDevices() async {
        let end = Date(timeIntervalSinceNow: TaskStore.patience)
        while !store.isUpToDate(), !hasGivenUp {
            if Date() >= end { return hasGivenUp = true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if store.isUpToDate() { hasGivenUp = false }
    }

    private func answer(_ request: CommandRequest) throws -> CommandAnswer {
        switch request.action {
        case .list:
            return CommandAnswer(tasks: (store.today + store.tomorrow).map { entry($0) })
        case .add:
            guard let title = try title(request.title) else { throw Failure(text: "A task needs a name.") }
            let minutes = try minutes(request.minutes) ?? TaskForm.defaultMinutes
            withAnimation(.quick) { store.add(title: title, minutes: minutes) }
            guard let task = store.state.tasks.last else { throw Failure(text: "The task wasn’t added.") }
            return changed(task, "Added “\(task.title)” for today, \(DurationText.string(minutes: task.minutes)).")
        case .edit:
            let task = try find(request.task)
            let title = try title(request.title), minutes = try minutes(request.minutes)
            guard title != nil || minutes != nil else { throw Failure(text: "Say what to change: the name, the time or both.") }
            withAnimation(.quick) { store.update(task, title: title ?? task.title, minutes: minutes ?? task.minutes) }
            let now = store.current(task)
            return changed(now, "Changed “\(task.title)”. It is now “\(now.title)”, \(DurationText.string(minutes: now.minutes)).")
        case .complete:
            let task = try find(request.task)
            withAnimation(.smooth(duration: 0.45)) { store.complete(task) }
            let now = store.current(task)
            return changed(now, "Completed “\(now.title)”.", as: .completed)
        case .remove:
            let task = try find(request.task)
            // Before it is gone, with the time that is still running.
            let last = entry(task, as: .removed)
            withAnimation(.quick) { store.delete(task) }
            return CommandAnswer(tasks: [last], message: "Removed “\(task.title)”.")
        case .start:
            let task = try find(request.task)
            if store.isRunning(task) { return changed(task, "“\(task.title)” is already running.") }
            let before = store.running
            store.start(task)
            let now = store.current(task)
            return changed(now, "Started “\(now.title)”." + (before.map { " Paused “\($0.title)”." } ?? ""))
        case .stop:
            let wanted = try request.task.map { try find($0) }
            guard let running = store.running, wanted == nil || wanted?.id == running.id else {
                return CommandAnswer(tasks: [], message: wanted.map { "“\($0.title)” isn’t running." } ?? "No task is running.")
            }
            store.pause()
            return changed(store.current(running), "Stopped “\(running.title)”.")
        }
    }

    // MARK: Reading the request

    /// The one open task that is meant. Never a guess, as it may be about to be removed.
    private func find(_ text: String?) throws -> TaskItem {
        let wanted = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { throw Failure(text: "Say which task, by its id or name.") }
        let found = (store.today + store.tomorrow).filter { task in
            task.title.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(wanted) == .orderedSame
                || (wanted.count >= 4 && task.id.uuidString.lowercased().hasPrefix(wanted.lowercased()))
        }
        guard let task = found.first else {
            throw Failure(text: "There is no open task “\(wanted)”. `timeblocks list` shows them all.")
        }
        guard found.count == 1 else {
            let choices = found.map { "  \($0.id.uuidString.lowercased())  \($0.title)" }.joined(separator: "\n")
            throw Failure(text: "More than one task fits “\(wanted)”. Use the id:\n\(choices)")
        }
        return task
    }

    private func title(_ text: String?) throws -> String? {
        guard let text else { return nil }
        // A name is one line, as in the app.
        let title = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw Failure(text: "A task needs a name.") }
        guard title.count <= TaskItem.titleLimit else {
            throw Failure(text: "That name is too long. It can have \(TaskItem.titleLimit) characters.")
        }
        return title
    }

    private func minutes(_ minutes: Int?) throws -> Int? {
        guard let minutes else { return nil }
        guard (1...1440).contains(minutes) else { throw Failure(text: "The time has to be from 1 minute to 24 hours.") }
        return minutes
    }

    // MARK: Answering

    private func changed(_ task: TaskItem, _ message: String, as status: CommandAnswer.Entry.Status? = nil) -> CommandAnswer {
        CommandAnswer(tasks: [entry(task, as: status)], message: message)
    }

    private func entry(_ task: TaskItem, as status: CommandAnswer.Entry.Status? = nil) -> CommandAnswer.Entry {
        let remaining = store.remaining(of: task)
        let spent = task.minutes * 60 - remaining
        return .init(
            id: task.id.uuidString.lowercased(), title: task.title,
            day: store.tomorrow.contains { $0.id == task.id } ? .tomorrow : .today,
            status: status ?? (store.isRunning(task) ? .running : spent > 0 ? .paused : .notStarted),
            plannedMinutes: task.minutes, spentSeconds: spent, remainingSeconds: remaining
        )
    }
}
