import AppKit
import Observation

nonisolated struct TaskItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minutes: Int
    /// The day it is planned for. It stays on the list after that, until archived.
    var day: Date
    var archivedAt: Date?
    var completedAt: Date?
    /// Oldest first. Tasks from before this was recorded have none, or miss the beginning.
    var events: [TaskEvent]?
    /// Seconds tracked in finished stretches, not counting the one in progress.
    var tracked: TimeInterval = 0
    /// Names seen on screen that give this task away, learned from the person's answers.
    var details: [String]?

    var duration: TimeInterval { TimeInterval(minutes * 60) }
    mutating func log(_ kind: TaskEvent.Kind, at date: Date, minutes: Int? = nil) {
        events = (events ?? []) + [TaskEvent(kind: kind, date: date, minutes: minutes)]
    }

    var isOpen: Bool { archivedAt == nil && completedAt == nil }
    var closedAt: Date { archivedAt ?? completedAt ?? day }
}

nonisolated struct HistoryDay: Identifiable {
    let date: Date
    let tasks: [TaskItem]
    /// Days without any history between this one and the next older one.
    var emptyDays = 0

    var id: Date { date }
    /// Seconds spent on these tasks, whichever day that was.
    var spent: TimeInterval { tasks.reduce(0) { $0 + $1.tracked } }
}

@Observable
final class TaskStore {
    /// What to ask after the app stopped the active task.
    enum Offer {
        /// Whether to count the time since it stopped after all.
        case keepTime(TaskItem, since: Date)
        /// Whether to start it again, without that time.
        case resume(TaskItem)
    }

    /// Everything that is saved. The start date is stored rather than a countdown,
    /// so the timer stays right however often it is refreshed.
    private struct State: Codable {
        var tasks: [TaskItem] = []
        var activeID: UUID?
        var startedAt: Date?
        /// Until when the active task ran, if the app stopped it. Set until the person is
        /// back and has answered, or ignored, what to do about it.
        var stoppedByItselfAt: Date?
    }

    /// Without any input for this long, the timer stops.
    static let idleLimit: TimeInterval = 10 * 60

    /// Being away for no longer than this counts as working, without asking.
    static let shortBreak: TimeInterval = 30

    private static let key = "state"

    private var state = State() {
        didSet {
            save()
            if oldValue.stoppedByItselfAt != nil, state.stoppedByItselfAt == nil { withdrawOffer() }
        }
    }
    private var now = Date()
    @ObservationIgnored private var timer: Timer?
    /// Runs while waiting for the person to come back.
    @ObservationIgnored private var returnTimer: Timer?
    @ObservationIgnored private var lastRemaining = 0
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored var onMilestone: ((Milestone) -> Void)?
    /// Asks the person who is back what to do about the stopped task. Nil when that no
    /// longer makes sense.
    @ObservationIgnored var onOffer: ((Offer?) -> Void)?
    @ObservationIgnored private let isTemporary: Bool
    @ObservationIgnored private let secondsSinceInput: () -> TimeInterval
    @ObservationIgnored private let isScreenInUse: () -> Bool

    /// A temporary one starts empty and never saves anything.
    init(
        isTemporary: Bool = false,
        secondsSinceInput: @escaping () -> TimeInterval = TaskStore.systemSecondsSinceInput,
        isScreenInUse: @escaping () -> Bool = TaskStore.systemIsScreenInUse
    ) {
        self.secondsSinceInput = secondsSinceInput
        self.isScreenInUse = isScreenInUse
        self.isTemporary = isTemporary
        if !isTemporary, let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(State.self, from: data) {
            state = saved
        }
        NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        // Everything that means nobody is at the Mac: closing it, sleep, the screen turning off,
        // another user, logging out, shutting down, locking and the screen saver.
        let signsOfLeaving: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (workspace, NSWorkspace.willPowerOffNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screensaver.didstart")),
        ]
        for (center, name) in signsOfLeaving {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend() }
            }
        }
        // Quitting stops the clock. After a shutdown, it is already stopped, to be offered later.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isRestarting else { return }
                self.pause(at: Date(), as: .quit)
            }
        }

        if state.startedAt != nil { startTicking() }
        if state.stoppedByItselfAt != nil { waitForReturn() }
    }

    /// Keyboard, mouse and trackpad. Reading this needs no permission.
    nonisolated static func systemSecondsSinceInput() -> TimeInterval {
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// Not while the screen is off or locked, or someone else is logged in.
    nonisolated static func systemIsScreenInUse() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0
            && session["CGSSessionScreenIsLocked"] as? Bool != true
            && session[kCGSessionOnConsoleKey] as? Bool != false
    }

    // MARK: Reading

    /// Tasks planned for today, and any left over from earlier days.
    var today: [TaskItem] {
        state.tasks.filter { $0.isOpen && $0.day < startOfTomorrow }
    }

    /// These join today's tasks at midnight.
    var tomorrow: [TaskItem] {
        state.tasks.filter { $0.isOpen && $0.day >= startOfTomorrow }
    }

    /// Completed and archived tasks by the day that happened, the latest first.
    var history: [HistoryDay] {
        let closed = state.tasks.filter { !$0.isOpen }.sorted { $0.closedAt > $1.closedAt }
        let calendar = Calendar.current
        var days = Dictionary(grouping: closed) { calendar.startOfDay(for: $0.closedAt) }
            .map { HistoryDay(date: $0.key, tasks: $0.value) }
            .sorted { $0.date > $1.date }
        for index in days.indices.dropLast() {
            let apart = calendar.dateComponents([.day], from: days[index + 1].date, to: days[index].date).day ?? 1
            days[index].emptyDays = max(0, apart - 1)
        }
        return days
    }

    /// Everything for today is completed, rather than there never having been anything.
    var isDoneForToday: Bool {
        today.isEmpty && state.tasks.contains {
            $0.archivedAt == nil && $0.completedAt.map { Calendar.current.isDate($0, inSameDayAs: now) } == true
        }
    }

    var isEmpty: Bool { today.isEmpty && tomorrow.isEmpty }

    private var startOfTomorrow: Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    }

    /// The task shown in the menu bar, running or paused.
    var active: TaskItem? {
        state.tasks.first { $0.id == state.activeID }
    }

    var running: TaskItem? { state.startedAt == nil ? nil : active }

    /// Stopped by the app, and the person hasn't said yet what to do about it.
    var isAway: Bool { state.stoppedByItselfAt != nil }

    /// The started task to go on with while nothing is running: the one in the menu bar, or
    /// else the first in the list.
    var paused: TaskItem? {
        guard state.startedAt == nil, !isAway else { return nil }
        return ([active].compactMap(\.self) + today).first { $0.tracked > 0 }
    }

    /// Shown in the menu bar while there is no active task.
    var next: TaskItem? { today.first }

    /// The first task with less than a tenth of its time left, the one in the menu bar before
    /// others. Nil once the person has ever completed one, as they know how to then.
    var almostDone: TaskItem? {
        guard !state.tasks.contains(where: { task in
            task.completedAt != nil || task.events?.contains { $0.kind == .completed } == true
        }) else { return nil }
        return ([active].compactMap(\.self) + today).first { Double(remaining(of: $0)) < $0.duration / 10 }
    }

    func hasAdded(since date: Date) -> Bool {
        state.tasks.contains { $0.events?.contains { $0.kind == .created && $0.date >= date } == true }
    }

    func isRunning(_ task: TaskItem) -> Bool {
        task.id == state.activeID && state.startedAt != nil
    }

    func progress(of task: TaskItem) -> Double {
        guard task.duration > 0 else { return 1 }
        return min(elapsed(task) / task.duration, 1)
    }

    /// Whole seconds left, rounded up so a countdown ends as it reaches zero. Below zero
    /// is overtime.
    func remaining(of task: TaskItem) -> Int {
        Int((task.duration - elapsed(task)).rounded(.up))
    }

    /// The time left, or all the time spent once that has run out. Seconds only show while it
    /// is running, or under five minutes when that is all it was planned for.
    func timeText(of task: TaskItem) -> String {
        let left = remaining(of: task)
        let planned = task.minutes * 60
        let seconds = left < 0 ? planned - left : left
        if isRunning(task) || (task.minutes < 5 && left != planned && seconds < 300) { return DurationText.clock(seconds: seconds) }
        // Minutes left are rounded up, so "0m" means none, and minutes spent down.
        return DurationText.string(minutes: left < 0 ? seconds / 60 : (seconds + 59) / 60)
    }

    private func elapsed(_ task: TaskItem) -> TimeInterval {
        guard task.id == state.activeID, let startedAt = state.startedAt else { return task.tracked }
        return task.tracked + max(0, now.timeIntervalSince(startedAt))
    }

    // MARK: Changing

    func add(title: String, minutes: Int) {
        refresh()
        var task = TaskItem(title: title, minutes: minutes, day: now)
        task.log(.created, at: now, minutes: minutes)
        state.tasks.append(task)
    }

    /// Changes a task and keeps the time already tracked on it.
    func update(_ task: TaskItem, title: String, minutes: Int) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        now = Date()
        var edited = state.tasks[index]
        edited.title = title
        if edited.minutes != minutes {
            edited.minutes = minutes
            edited.log(.planned, at: now, minutes: minutes)
        }
        state.tasks[index] = edited
        if state.activeID == task.id { lastRemaining = remaining(of: state.tasks[index]) }
    }

    /// Puts the tasks in this order, moving them between the two days as needed. One of
    /// today's may be shown out of its place, and stays after the task it follows now.
    func arrange(today: [UUID], tomorrow: [UUID], keeping: UUID? = nil) {
        now = Date()
        var today = today
        if let keeping, let index = today.firstIndex(of: keeping) {
            today.remove(at: index)
            let previous = self.today.prefix { $0.id != keeping }.last { today.contains($0.id) }
            today.insert(keeping, at: previous.flatMap { today.firstIndex(of: $0.id) }.map { $0 + 1 } ?? 0)
        }
        if let active = state.activeID, tomorrow.contains(active) { deactivate(as: .paused) }
        var next = state
        let moved = Set(today + tomorrow)
        func pick(_ ids: [UUID], isTomorrow: Bool) -> [TaskItem] {
            ids.compactMap { id in
                guard var task = state.tasks.first(where: { $0.id == id }) else { return nil }
                if (task.day >= startOfTomorrow) != isTomorrow { task.day = isTomorrow ? startOfTomorrow : now }
                return task
            }
        }
        next.tasks = pick(today, isTomorrow: false) + pick(tomorrow, isTomorrow: true)
            + state.tasks.filter { !moved.contains($0.id) }
        state = next
    }

    /// Marks a task as done, which takes it off the list.
    func complete(_ task: TaskItem) {
        if state.activeID == task.id { deactivate() }
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        now = Date()
        var completed = state.tasks[index]
        completed.completedAt = now
        completed.log(.completed, at: now)
        state.tasks[index] = completed
    }

    /// Puts a completed or archived task back on today's list, with the time it had left.
    func restore(_ task: TaskItem) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var restored = state.tasks[index]
        restored.completedAt = nil
        restored.archivedAt = nil
        restored.day = Date()
        restored.log(.restored, at: Date())
        state.tasks[index] = restored
    }

    /// Takes a task off the list. It stays saved.
    func archive(_ task: TaskItem) {
        if state.activeID == task.id { deactivate() }
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var archived = state.tasks[index]
        archived.archivedAt = Date()
        archived.log(.archived, at: Date())
        state.tasks[index] = archived
    }

    /// Removes a task for good.
    func delete(_ task: TaskItem) {
        if state.activeID == task.id { deactivate() }
        state.tasks.removeAll { $0.id == task.id }
    }

    /// Gives a task its full time back. A running task carries on from there.
    func reset(_ task: TaskItem) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        now = Date()
        var next = state
        next.tasks[index].tracked = 0
        next.tasks[index].log(.reset, at: now)
        if next.activeID == task.id {
            if next.startedAt != nil { next.startedAt = now }
            next.stoppedByItselfAt = nil
        }
        state = next
        if state.activeID == task.id { lastRemaining = remaining(of: state.tasks[index]) }
    }

    private func deactivate(as kind: TaskEvent.Kind? = nil) {
        pause(at: Date(), as: kind)
        state.stoppedByItselfAt = nil
        state.activeID = nil
    }

    /// Starts or resumes a task. Whatever was running is paused first.
    func start(_ task: TaskItem) {
        start(task, as: .started)
    }

    private func start(_ task: TaskItem, as kind: TaskEvent.Kind) {
        pause()
        var next = state
        if let index = next.tasks.firstIndex(where: { $0.id == task.id }) {
            if next.tasks[index].day >= startOfTomorrow { next.tasks[index].day = now }
            next.tasks[index].log(kind, at: now)
        }
        next.activeID = task.id
        next.startedAt = now
        next.stoppedByItselfAt = nil
        state = next
        startTicking()
    }

    func pause() {
        pause(at: Date(), as: .paused)
    }

    /// Without a kind, what comes next says why it stopped.
    private func pause(at date: Date, as kind: TaskEvent.Kind?, byItself: Bool = false) {
        now = date
        timer?.invalidate()
        timer = nil
        guard state.startedAt != nil else { return }
        var next = state
        if let index = next.tasks.firstIndex(where: { $0.id == next.activeID }) {
            next.tasks[index].tracked = elapsed(next.tasks[index])
            if let kind { next.tasks[index].log(kind, at: date) }
        }
        next.startedAt = nil
        next.stoppedByItselfAt = byItself ? date : nil
        state = next
    }

    /// The answer to whether the person is still working on it, unless that changed since.
    func stop(_ task: TaskItem, at date: Date) {
        if running?.id == task.id { stop(at: date) }
    }

    /// The answer to whether they are working on it, unless that changed since.
    func startIfNothingRuns(_ task: TaskItem) {
        if running == nil, today.contains(where: { $0.id == task.id }) { start(task) }
    }

    /// Stops the running task at an earlier moment, so what came after isn't counted.
    func stop(at date: Date) {
        guard let startedAt = state.startedAt else { return }
        pause(at: max(date, startedAt), as: .paused)
        now = Date()
    }

    // MARK: Recognizing

    /// Also what was learned from earlier tasks with the same name.
    func details(of task: TaskItem) -> [String] {
        let same = state.tasks.filter { $0.title.localizedCaseInsensitiveCompare(task.title) == .orderedSame }
        var details: [String] = []
        for detail in same.flatMap({ $0.details ?? [] }) where !details.contains(detail) { details.append(detail) }
        return details
    }

    func remember(_ detail: String, for task: TaskItem) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }), !details(of: task).contains(detail) else { return }
        // The latest ones say the most about what it is now.
        state.tasks[index].details = ((state.tasks[index].details ?? []) + [detail]).suffix(8)
    }

    func forgetDetails(of task: TaskItem, where isWrong: (String) -> Bool) {
        for index in state.tasks.indices
        where state.tasks[index].title.localizedCaseInsensitiveCompare(task.title) == .orderedSame {
            state.tasks[index].details?.removeAll(where: isWrong)
        }
    }

    /// macOS reopens the app after the person allowed it to see the screen. That isn't quitting.
    func continueAfterReopening() {
        guard state.startedAt == nil, let index = state.tasks.firstIndex(where: { $0.id == state.activeID }),
              let last = state.tasks[index].events?.last, last.kind == .quit,
              last.date.timeIntervalSinceNow > -60 else { return }
        var next = state
        next.tasks[index].events?.removeLast()
        next.startedAt = last.date
        state = next
        startTicking()
    }

    /// The app is about to be replaced by a newer version, which carries on with the timer.
    func prepareForRestart() {
        isRestarting = true
    }

    private func suspend() {
        if state.startedAt != nil {
            stopByItself(as: .slept)
        } else if state.stoppedByItselfAt != nil {
            // Away again before answering, so ask again next time.
            withdrawOffer()
            waitForReturn()
        }
    }

    /// Stops at the last input, so the time away isn't counted.
    private func stopByItself(as kind: TaskEvent.Kind) {
        pause(at: Date().addingTimeInterval(-idleTime), as: kind, byItself: true)
        now = Date()
        waitForReturn()
    }

    /// Input from before the start doesn't count, so starting begins a fresh wait.
    private var idleTime: TimeInterval {
        guard let startedAt = state.startedAt else { return 0 }
        return max(0, min(secondsSinceInput(), Date().timeIntervalSince(startedAt)))
    }

    private func waitForReturn() {
        returnTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.offerIfReturned() }
        }
        // The last touches while the Mac goes to sleep aren't a return.
        timer.fireDate = Date().addingTimeInterval(3)
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        returnTimer = timer
    }

    private func offerIfReturned() {
        guard let stoppedAt = state.stoppedByItselfAt, let active else { return withdrawOffer() }
        let lastInput = Date().addingTimeInterval(-secondsSinceInput())
        guard lastInput.timeIntervalSince(stoppedAt) > 1, isScreenInUse() else { return }
        returnTimer?.invalidate()
        if Date().timeIntervalSince(stoppedAt) <= Self.shortBreak { return keepTime() }
        onOffer?(.keepTime(active, since: stoppedAt))
    }

    private func withdrawOffer() {
        returnTimer?.invalidate()
        onOffer?(nil)
    }

    /// Carries on as if the task had never stopped.
    func keepTime() {
        guard let stoppedAt = state.stoppedByItselfAt,
              let index = state.tasks.firstIndex(where: { $0.id == state.activeID }) else { return }
        var next = state
        if let stop = next.tasks[index].events?.lastIndex(where: { [.idle, .slept].contains($0.kind) }) {
            next.tasks[index].events?.remove(at: stop)
        }
        next.startedAt = stoppedAt
        next.stoppedByItselfAt = nil
        state = next
        startTicking()
    }

    /// The time away stays off, so what remains to ask is whether to start again.
    func dropTime() {
        if state.stoppedByItselfAt != nil, let active { onOffer?(.resume(active)) }
    }

    func acceptOffer() {
        if state.stoppedByItselfAt != nil, let active { start(active, as: .resumed) }
    }

    /// The task stays stopped, and can still be started from the panel.
    func ignoreOffer() {
        state.stoppedByItselfAt = nil
    }

    /// For dev mode: as if the app had stopped the task a while ago, or as if it had taken longer.
    func pretend(_ task: TaskItem, stoppedAt: Date? = nil, tracked: TimeInterval? = nil) {
        pause()
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var next = state
        if let tracked { next.tasks[index].tracked = tracked }
        if let stoppedAt { next.tasks[index].log(.idle, at: stoppedAt) }
        next.activeID = task.id
        next.stoppedByItselfAt = stoppedAt
        state = next
    }

    func refresh() {
        now = Date()
        if state.startedAt != nil, idleTime >= Self.idleLimit { stopByItself(as: .idle) }
        if state.startedAt != nil, let active {
            let left = remaining(of: active)
            if let milestone = Milestone.reached(minutes: active.minutes, from: lastRemaining, to: left) {
                onMilestone?(milestone)
            }
            lastRemaining = left
        }
    }

    private func startTicking() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.1
        // Common modes, so it keeps going while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        now = Date()
        // Only what is reached from here on counts.
        lastRemaining = active.map(remaining) ?? 0
        refresh()
    }

    private func save() {
        guard !isTemporary, let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}
