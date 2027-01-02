#if os(macOS)
import AppKit
import IOKit
#else
import Foundation
#endif
import Observation

nonisolated struct TaskItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minutes: Int
    /// The day it is planned for. It stays on the list after that, until archived. Written as
    /// `Date.calendarDay`, and before that was there, as some moment of the day.
    var day: Date
    var archivedAt: Date?
    var completedAt: Date?
    /// Oldest first. Tasks from before this was recorded have none, or miss the beginning.
    var events: [TaskEvent]?
    /// Seconds tracked in finished stretches, not counting the one in progress.
    var tracked: TimeInterval = 0
    /// Names seen on screen that give this task away, learned from the person's answers.
    var details: [String]?

    /// Far longer than any name, and short enough to sync.
    static let titleLimit = 300

    var duration: TimeInterval { TimeInterval(minutes * 60) }
    mutating func log(_ kind: TaskEvent.Kind, at date: Date, minutes: Int? = nil) {
        let device = [.started, .resumed].contains(kind) ? TaskStore.deviceID : nil
        events = (events ?? []) + [TaskEvent(kind: kind, date: date, minutes: minutes, device: device)]
    }

    var isOpen: Bool { archivedAt == nil && completedAt == nil }
    var closedAt: Date { archivedAt ?? completedAt ?? day }
}

nonisolated extension Date {
    /// The day this is on here, as midnight in UTC. That is the same day in every time zone.
    var calendarDay: Date {
        // It already is one.
        if timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) == 0 { return self }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = Calendar.current.timeZone
        return utc.date(from: gregorian.dateComponents([.year, .month, .day], from: self)) ?? self
    }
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
        /// Whether to count the time until the person started it again without having answered.
        case keepBreak(Break)
    }

    /// Between when the app stopped a task and when the person started it again.
    struct Break {
        let task: TaskItem
        let stoppedAt: Date
        let restartedAt: Date
        var length: TimeInterval { restartedAt.timeIntervalSince(stoppedAt) }
    }

    /// Everything that is saved. The start date is stored rather than a countdown,
    /// so the timer stays right however often it is refreshed.
    nonisolated struct State: Codable {
        var tasks: [TaskItem] = []
        var activeID: UUID?
        var startedAt: Date?
        /// The device it was started on. Only that one may stop it by itself.
        var startedOn: String?
        /// When the timer was last started, paused or cleared. Across devices, the latest counts.
        var timerChangedAt: Date?
        /// Until when the active task ran, if the app stopped it. Set until the person is
        /// back and has answered, or ignored, what to do about it.
        var stoppedByItselfAt: Date?
    }

    /// Without any input for this long, the timer stops.
    static let idleLimit: TimeInterval = 10 * 60

    /// Being away for no longer than this counts as working, without asking. Closing the lid
    /// always means stopping.
    static let shortBreak: TimeInterval = 30

    /// Nobody works on through this long away, so there is no asking about it.
    static let longBreak: TimeInterval = 4 * 3600

    private static let key = "state"

    /// When the app was last running with a task, which is all that is known after a crash or
    /// an empty battery.
    private static let aliveKey = "aliveAt"
    private static let aliveInterval: TimeInterval = 30
    /// When the app made way for a newer version, which has this long to take over.
    private static let restartKey = "restartedAt"
    private static let restartLimit: TimeInterval = 120

    nonisolated static var deviceID: String { DeviceID.current }

    private(set) var state = State() {
        didSet {
            save()
            onChange?()
            if oldValue.stoppedByItselfAt != nil, state.stoppedByItselfAt == nil { withdrawOffer() }
            if let gap = askedBreak, isOver(gap) {
                askedBreak = nil
                onOffer?(nil)
            }
        }
    }
    private var now = Date()
    @ObservationIgnored private var timer: Timer?
    /// Runs while waiting for the person to come back.
    @ObservationIgnored private var returnTimer: Timer?
    @ObservationIgnored private var lastRemaining = 0
    @ObservationIgnored private var isRestarting = false
    @ObservationIgnored private var aliveAt = Date.distantPast
    @ObservationIgnored var onMilestone: ((Milestone) -> Void)?
    /// Called after every change, for syncing.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Asks the person who is back what to do about the stopped task. Nil when that no
    /// longer makes sense.
    @ObservationIgnored var onOffer: ((Offer?) -> Void)?
    /// Another Mac stopped the running task by itself, as nobody was there.
    @ObservationIgnored var onLeftElsewhere: ((TaskItem) -> Void)?
    /// False until this device has heard what happened on the others while it was asleep.
    @ObservationIgnored var isUpToDate: () -> Bool = { true }
    /// How long someone who is back waits for that, at most.
    static let patience: TimeInterval = 4
    @ObservationIgnored private var cameBackAt: Date?
    /// The person said that the time away doesn't count.
    @ObservationIgnored private var hasDropped = false
    /// The one that the person is asked about, until they answer.
    @ObservationIgnored private var askedBreak: Break?
    @ObservationIgnored private let isTemporary: Bool
    @ObservationIgnored private let secondsSinceInput: () -> TimeInterval
    @ObservationIgnored private let isScreenInUse: () -> Bool
    @ObservationIgnored private let isLidClosed: () -> Bool
    /// As of the last look, as someone may also start a task with the lid closed.
    @ObservationIgnored private var wasLidClosed = false
    /// The task stopped because the lid was closed.
    @ObservationIgnored private var stoppedByLid = false

    /// A temporary one starts empty and never saves anything.
    init(
        isTemporary: Bool = false,
        secondsSinceInput: @escaping () -> TimeInterval = TaskStore.systemSecondsSinceInput,
        isScreenInUse: @escaping () -> Bool = TaskStore.systemIsScreenInUse,
        isLidClosed: @escaping () -> Bool = TaskStore.systemIsLidClosed
    ) {
        self.isLidClosed = isLidClosed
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
        #if os(macOS)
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
                guard let self, !self.isRestarting, !self.isStartedElsewhere else { return }
                self.pause(at: Date(), as: .quit)
            }
        }
        #endif

        #if os(macOS)
        stopIfCutOff()
        #endif
        if state.startedAt != nil { startTicking() }
        if state.stoppedByItselfAt != nil { waitForReturn() }
    }

    /// Keyboard, mouse and trackpad. Reading this needs no permission.
    nonisolated static func systemSecondsSinceInput() -> TimeInterval {
        #if os(macOS)
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        #else
        return 0
        #endif
    }

    /// Not while the screen is off or locked, or someone else is logged in.
    nonisolated static func systemIsScreenInUse() -> Bool {
        #if os(macOS)
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0
            && session["CGSSessionScreenIsLocked"] as? Bool != true
            && session[kCGSessionOnConsoleKey] as? Bool != false
        #else
        return true
        #endif
    }

    /// Always false on Macs without a lid.
    nonisolated static func systemIsLidClosed() -> Bool {
        #if os(macOS)
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, nil, 0)
        return state?.takeRetainedValue() as? Bool == true
        #else
        return false
        #endif
    }

    // MARK: Reading

    /// Tasks planned for today, and any left over from earlier days.
    var today: [TaskItem] {
        let today = now.calendarDay
        return state.tasks.filter { $0.isOpen && $0.day.calendarDay <= today }
    }

    /// These join today's tasks at midnight.
    var tomorrow: [TaskItem] {
        let today = now.calendarDay
        return state.tasks.filter { $0.isOpen && $0.day.calendarDay > today }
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

    private func isForTomorrow(_ task: TaskItem) -> Bool { task.day.calendarDay > now.calendarDay }

    /// The task shown in the menu bar, running or paused.
    var active: TaskItem? {
        state.tasks.first { $0.id == state.activeID }
    }

    /// When the running stretch began.
    var startedAt: Date? { state.startedAt }

    var running: TaskItem? { state.startedAt == nil ? nil : active }

    /// Running since it was started on another device.
    var isStartedElsewhere: Bool {
        state.startedAt != nil && state.startedOn.map { $0 != Self.deviceID } == true
    }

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

    /// The task as it is now, for when it may have changed since.
    func current(_ task: TaskItem) -> TaskItem {
        state.tasks.first { $0.id == task.id } ?? task
    }

    /// Whether it is still on the list, as another device may have finished or deleted it.
    func isOpen(_ task: TaskItem) -> Bool {
        state.tasks.first { $0.id == task.id }?.isOpen == true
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
        var task = TaskItem(title: String(title.prefix(TaskItem.titleLimit)), minutes: minutes, day: now.calendarDay)
        task.log(.created, at: now, minutes: minutes)
        state.tasks.append(task)
    }

    /// Changes a task and keeps the time already tracked on it. Give it the task as it was when
    /// the form opened: what the person left as it was then may have changed elsewhere since.
    func update(_ task: TaskItem, title: String, minutes: Int) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        now = Date()
        var edited = state.tasks[index]
        if title != task.title { edited.title = String(title.prefix(TaskItem.titleLimit)) }
        if minutes != task.minutes, edited.minutes != minutes {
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
                if isForTomorrow(task) != isTomorrow { task.day = now.calendarDay.addingTimeInterval(isTomorrow ? 86_400 : 0) }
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
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }), state.tasks[index].isOpen else { return }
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
        restored.day = Date().calendarDay
        restored.log(.restored, at: Date())
        state.tasks[index] = restored
    }

    /// Takes a task off the list. It stays saved.
    func archive(_ task: TaskItem) {
        if state.activeID == task.id { deactivate() }
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }), state.tasks[index].isOpen else { return }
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

    /// Gives a task its full time back. A running task carries on from there, and a finished one
    /// keeps the time that was spent on it.
    func reset(_ task: TaskItem) {
        guard let index = state.tasks.firstIndex(where: { $0.id == task.id }), state.tasks[index].isOpen else { return }
        now = Date()
        var next = state
        next.tasks[index].tracked = 0
        next.tasks[index].log(.reset, at: now)
        if next.activeID == task.id {
            if next.startedAt != nil {
                next.startedAt = now
                next.timerChangedAt = now
            }
            next.stoppedByItselfAt = nil
        }
        state = next
        if state.activeID == task.id { lastRemaining = remaining(of: state.tasks[index]) }
    }

    private func deactivate(as kind: TaskEvent.Kind? = nil) {
        pause(at: Date(), as: kind)
        state.stoppedByItselfAt = nil
        state.timerChangedAt = Date()
        state.activeID = nil
    }

    /// Starts or resumes a task. Whatever was running is paused first.
    func start(_ task: TaskItem) {
        let stoppedAt = state.activeID == task.id && !hasDropped ? state.stoppedByItselfAt : nil
        start(task, as: .started)
        // Whoever goes right on still hasn't said whether the time away counts.
        if let stoppedAt, let startedAt = state.startedAt, (Self.shortBreak...Self.longBreak).contains(startedAt.timeIntervalSince(stoppedAt)) {
            let gap = Break(task: task, stoppedAt: stoppedAt, restartedAt: startedAt)
            askedBreak = gap
            onOffer?(.keepBreak(gap))
        }
    }

    private func start(_ task: TaskItem, as kind: TaskEvent.Kind) {
        pause()
        var next = state
        if let index = next.tasks.firstIndex(where: { $0.id == task.id }) {
            if isForTomorrow(next.tasks[index]) { next.tasks[index].day = now.calendarDay }
            next.tasks[index].log(kind, at: now)
        }
        next.activeID = task.id
        next.startedAt = now
        next.startedOn = Self.deviceID
        next.timerChangedAt = now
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
        next.timerChangedAt = date
        next.stoppedByItselfAt = byItself ? date : nil
        hasDropped = false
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
        next.startedOn = Self.deviceID
        next.timerChangedAt = Date()
        state = next
        startTicking()
    }

    /// Until there is a store, which takes note of it.
    static var isBackFromUpdate: Bool { UserDefaults.standard.object(forKey: restartKey) != nil }

    /// The app is about to be replaced by a newer version, which carries on with the timer.
    func prepareForRestart() {
        isRestarting = true
        if !isTemporary { UserDefaults.standard.set(Date(), forKey: Self.restartKey) }
    }

    /// Without quitting, such as in a crash, nothing stopped the task. So that happens now, at
    /// the last moment the app was there, with the same question as after any other break.
    private func stopIfCutOff() {
        guard !isTemporary else { return }
        let restartedAt = UserDefaults.standard.object(forKey: Self.restartKey) as? Date
        UserDefaults.standard.removeObject(forKey: Self.restartKey)
        guard let startedAt = state.startedAt, !isStartedElsewhere,
              let aliveAt = UserDefaults.standard.object(forKey: Self.aliveKey) as? Date else { return }
        if let restartedAt, Date().timeIntervalSince(restartedAt) < Self.restartLimit { return }
        pause(at: min(max(aliveAt, startedAt), Date()), as: .slept, byItself: true)
        now = Date()
    }

    private func stayAlive() {
        guard !isTemporary, now.timeIntervalSince(aliveAt) >= Self.aliveInterval else { return }
        aliveAt = now
        UserDefaults.standard.set(now, forKey: Self.aliveKey)
    }

    private func suspend() {
        if isLidClosed(), !wasLidClosed { stoppedByLid = true }
        if state.startedAt != nil {
            if !isStartedElsewhere { stopByItself(as: .slept) }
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
        cameBackAt = nil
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
        if !stoppedByLid, Date().timeIntervalSince(stoppedAt) <= Self.shortBreak {
            returnTimer?.invalidate()
            return keepTime()
        }
        // The person may have gone on with something else on their phone.
        let since = cameBackAt ?? Date()
        cameBackAt = since
        guard isUpToDate() || Date().timeIntervalSince(since) >= Self.patience else { return }
        returnTimer?.invalidate()
        if Date().timeIntervalSince(stoppedAt) > Self.longBreak { return dropTime() }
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
        next.startedOn = Self.deviceID
        next.timerChangedAt = Date()
        next.stoppedByItselfAt = nil
        let before = remaining(of: state.tasks[index])
        state = next
        startTicking()
        tellIfTimeRanOut(since: before)
    }

    /// Counts the break after all. What the timer does now, here or on another device, stays.
    func keep(_ gap: Break) {
        askedBreak = nil
        guard let index = state.tasks.firstIndex(where: { $0.id == gap.task.id }), !isOver(gap) else { return }
        now = Date()
        let before = remaining(of: state.tasks[index])
        var next = state
        next.tasks[index].tracked += gap.length
        // The stop and the start after it never happened then.
        if let start = next.tasks[index].events?.lastIndex(where: {
            $0.kind == .started && $0.date.milliseconds == gap.restartedAt.milliseconds
        }), let stop = next.tasks[index].events?[..<start].lastIndex(where: { [.idle, .slept].contains($0.kind) }), stop == start - 1 {
            next.tasks[index].events?.removeSubrange(stop...start)
        }
        state = next
        if running?.id == gap.task.id {
            tellIfTimeRanOut(since: before)
            lastRemaining = remaining(of: state.tasks[index])
        }
    }

    func leaveOut(_ gap: Break) {
        askedBreak = nil
    }

    /// The task is finished or gone, or its time was given back since.
    private func isOver(_ gap: Break) -> Bool {
        guard let task = state.tasks.first(where: { $0.id == gap.task.id }), task.isOpen else { return true }
        return task.events?.contains { $0.kind == .reset && $0.date > gap.stoppedAt } == true
    }

    /// Time that is counted later can be what the task had left.
    private func tellIfTimeRanOut(since before: Int) {
        guard let running, before > 0, remaining(of: running) <= 0,
              let end = Milestone.all(minutes: running.minutes).last else { return }
        onMilestone?(end)
    }

    /// The time away stays off, so what remains to ask is whether to start again.
    func dropTime() {
        hasDropped = true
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
        if state.startedAt != nil, !isStartedElsewhere {
            // With another display, the Mac stays awake and nothing else tells.
            if isLidClosed() != wasLidClosed {
                if wasLidClosed { wasLidClosed = false } else { suspend() }
            }
            if state.startedAt != nil, idleTime >= Self.idleLimit { stopByItself(as: .idle) }
        }
        if state.startedAt != nil, !isStartedElsewhere { stayAlive() }
        if state.startedAt != nil, let active {
            let left = remaining(of: active)
            if let milestone = Milestone.reached(minutes: active.minutes, from: lastRemaining, to: left) {
                onMilestone?(milestone)
            }
            lastRemaining = left
        }
    }

    /// Takes over what came from other devices.
    func replace(tasks: [TaskItem], activeID: UUID?, startedAt: Date?, startedOn: String?, timerChangedAt: Date?) {
        var next = state
        let isSameTimer = next.activeID == activeID && next.startedAt == startedAt
        func tracked(_ tasks: [TaskItem]) -> TimeInterval? { tasks.first { $0.id == activeID }?.tracked }
        let ran = running
        let hasMovedOn = !isSameTimer || next.timerChangedAt?.milliseconds != timerChangedAt?.milliseconds
            || tracked(next.tasks) != tracked(tasks)
        next.tasks = tasks
        next.activeID = activeID
        next.startedAt = startedAt
        next.startedOn = startedOn
        next.timerChangedAt = timerChangedAt
        // Someone has moved on elsewhere, so there is nothing left to ask here.
        if hasMovedOn { next.stoppedByItselfAt = nil }
        state = next
        now = Date()
        if startedAt == nil {
            timer?.invalidate()
            timer = nil
            if let ran, let task = state.tasks.first(where: { $0.id == ran.id }), task.isOpen,
               let last = task.events?.last, [.idle, .slept].contains(last.kind) { onLeftElsewhere?(task) }
        } else if !isSameTimer || timer == nil {
            startTicking()
        } else if let active {
            // Its planned time may be different now, which isn't reaching a milestone.
            lastRemaining = remaining(of: active)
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
        wasLidClosed = isLidClosed()
        stoppedByLid = false
        aliveAt = .distantPast
        // Only what is reached from here on counts.
        lastRemaining = active.map(remaining) ?? 0
        refresh()
    }

    private func save() {
        guard !isTemporary, let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}
