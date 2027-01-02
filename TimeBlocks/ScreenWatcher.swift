import AppKit
import os

/// Looks at the screen when the person switches apps, and now and then. If the running task isn't what the person is doing, it
/// asks whether they still are, and without one it offers to start the task they are doing.
@available(macOS 27.0, *)
final class ScreenWatcher {
    typealias Ask = (
        _ question: Bubble.Question,
        _ yes: @escaping () -> Void, _ no: @escaping () -> Void, _ onIgnore: @escaping () -> Void
    ) -> Void
    typealias AskIfStillWorking = (
        _ task: TaskItem, _ isOver: @escaping () -> Bool, _ onEnd: @escaping (_ answer: Bool?) -> Void
    ) -> Void

    private enum Finding {
        case onTask
        /// Clearly something else: another task, or entertainment.
        case elsewhere
        /// Nothing says it is the task, which isn't proof that it isn't.
        case unclear
    }

    /// Only what came of each look, never what was on screen.
    private static let log = Logger(subsystem: "com.arthur109.timeblocks", category: "screen")

    private static let interval: TimeInterval = 5 * 60
    /// To find out whether something new lasts.
    private static let secondLook: TimeInterval = 60
    /// A switch counts once the person has stayed in the app this long.
    private static let settling: TimeInterval = 3
    /// Going back and forth doesn't bring more looks than this.
    private static let pause: TimeInterval = 20
    /// Without input for this long, the person may not be at the Mac.
    private static let presence: TimeInterval = 2 * 60
    /// How long a task runs before the first question about seeing the screen.
    private static let usefulAfter: TimeInterval = 5 * 60

    private let store: TaskStore
    private let ask: Ask
    private let askIfStillWorking: AskIfStillWorking
    private let look: () async -> Look?
    private let isPresent: () -> Bool
    private let isAtMac: () -> Bool
    private let now: () -> Date
    private var watching: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var switching: Task<Void, Never>?
    private var hasSwitched = false
    private var lookedAt = Date.distantPast
    /// The app in front at the last look.
    private var seenApp: pid_t?

    /// The running task these are about, or nil.
    private var watchedID: UUID?
    private var unsure = 0
    private var strayedSince: Date?
    /// The last windows that were the running task, and those since then that weren't.
    private var onTask: [Look] = []
    private var away: [Look] = []
    private var putOff = 0.0
    private var backSince: Date?
    /// The question is up, until the person answers or is back on the task.
    private var isAsking = false
    /// Windows the person said are part of the running task, until it stops.
    private var confirmed: Set<String> = []
    /// No questions until then.
    private var quietUntil = Date.distantPast

    private var offeringSince: (id: UUID, date: Date)?
    private var candidateID: UUID?
    private var candidateSince = Date.distantPast
    /// Offers that were turned down, and until when they aren't made again.
    private var declined: [String: Date] = [:]

    init(
        store: TaskStore, ask: @escaping Ask, askIfStillWorking: @escaping AskIfStillWorking,
        look: @escaping () async -> Look? = ScreenReader.look,
        isPresent: (() -> Bool)? = nil,
        now: @escaping () -> Date = { Date() },
        isAtMac: (() -> Bool)? = nil
    ) {
        self.store = store
        self.ask = ask
        self.askIfStillWorking = askIfStillWorking
        self.look = look
        self.isPresent = isPresent ?? Self.systemIsPresent
        self.now = now
        self.isAtMac = isAtMac ?? Self.systemIsAtMac
    }

    /// Someone is using the Mac, and not this app.
    static func systemIsPresent() -> Bool {
        ScreenAccess.isAllowed && !MenuBarItem.isPanelOpen && TaskStore.systemIsScreenInUse()
            && TaskStore.systemSecondsSinceInput() < presence
    }

    /// Likely to see a question that only stays for a few seconds.
    static func systemIsAtMac() -> Bool {
        !MenuBarItem.isPanelOpen && TaskStore.systemIsScreenInUse() && TaskStore.systemSecondsSinceInput() < 10
    }

    func start() {
        watching = Task { [weak self] in
            // The model may still be loading or downloading.
            while !ScreenReader.isAvailable { try? await Task.sleep(for: .seconds(30), tolerance: .seconds(5)) }
            while ScreenAccess.isOpenQuestion {
                self?.offerWhenUseful()
                try? await Task.sleep(for: .seconds(10), tolerance: .seconds(2))
            }
            self?.followSwitches()
            var wait = Self.interval
            while !Task.isCancelled {
                await self?.wait(wait)
                guard let self else { return }
                wait = await self.check()
            }
        }
    }

    /// Once someone has worked on a task for a while, it makes sense to them why the app wants
    /// to see the screen.
    func offerWhenUseful() {
        guard let running = store.running, !store.isAway else { return offeringSince = nil }
        if offeringSince?.id != running.id { offeringSince = (running.id, now()) }
        guard let since = offeringSince?.date, now().timeIntervalSince(since) >= Self.usefulAfter,
              ScreenAccess.canOffer, isAtMac() else { return }
        ScreenAccess.offered()
        ask(
            .seeScreen,
            ScreenAccess.ask, ScreenAccess.refuse, {}
        )
    }

    private func wait(_ seconds: TimeInterval) async {
        if !hasSwitched {
            let sleep = Task { _ = try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 20)) }
            waiting = sleep
            await sleep.value
            waiting = nil
        }
        hasSwitched = false
    }

    private func followSwitches() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.lookAfterSwitch() }
        }
    }

    /// Looks once the person has settled in the app, unless it is still the one from the last look.
    private func lookAfterSwitch() {
        switching?.cancel()
        switching = Task {
            let rest = Self.pause + lookedAt.timeIntervalSinceNow
            try? await Task.sleep(for: .seconds(max(Self.settling, rest)))
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier != seenApp else { return }
            hasSwitched = true
            waiting?.cancel()
        }
    }

    /// One look, and how long to wait for the next.
    func check() async -> TimeInterval {
        let running = store.running
        if running?.id != watchedID {
            watchedID = running?.id
            confirmed = []
            onTask = []
            // Whoever just stopped a task doesn't want to hear about one right away.
            quietUntil = running == nil ? now().addingTimeInterval(Self.interval) : .distantPast
            settle()
        }
        let tasks = store.today
        guard canLook, !tasks.isEmpty else { return Self.interval }
        let start = now()
        lookedAt = Date()
        seenApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let look = await look() else { return Self.interval }
        Self.log.info("Looked at a window, described: \(look.activity != nil)")
        let shown = tasks.filter { task in
            store.details(of: task).contains { KeyDetail.isShown($0, app: look.app, title: look.title) }
        }
        if let running {
            if shown.contains(where: { $0.id == running.id }) || confirmed.contains(look.window) {
                Self.log.info("Recognized the running task by a detail")
                note(look, in: &onTask, limit: 2)
                return back(at: start)
            }
        }
        let votes = shown.isEmpty ? await votes(for: tasks, in: look) : nil
        // It may all have changed while the model was thinking.
        guard store.running?.id == running?.id, canLook, let votes = votes ?? (shown.isEmpty ? nil : [:]) else {
            return Self.interval
        }
        if let running {
            return await follow(running, look, at: start, votes: votes, isOther: !shown.isEmpty)
        }
        let best = shown.count == 1 ? shown[0] : tasks.first { votes[$0.id, default: 0] >= 2 }
        // Without a description there is only the title to go by, which is too little to interrupt for.
        let isClear = shown.count == 1 || (look.activity != nil && !look.isEntertainment)
        return consider(isClear ? best : nil, look, at: start)
    }

    /// While the app is asking about time away, that question comes first.
    private var canLook: Bool { isPresent() && !store.isAway }

    private func votes(for tasks: [TaskItem], in look: Look) async -> [UUID: Int]? {
        // More would make the choice harder, and the list is in order of importance.
        var tasks = Array(tasks.prefix(12))
        if let running = store.running, !tasks.contains(where: { $0.id == running.id }) {
            tasks = tasks.dropLast() + [running]
        }
        var names: [String] = []
        for task in tasks {
            var name = String(task.title.prefix(80))
            let details = store.details(of: task)
            if !details.isEmpty { name += " (\(details.suffix(3).joined(separator: ", ")))" }
            while names.contains(name) { name += "′" }
            names.append(name)
        }
        guard let votes = await ScreenReader.votes(for: names, in: look) else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(tasks.map(\.id), votes))
    }

    // MARK: With a task running

    private func follow(
        _ task: TaskItem, _ look: Look, at time: Date, votes: [UUID: Int], isOther: Bool
    ) async -> TimeInterval {
        let finding: Finding = if votes[task.id, default: 0] > 0 {
            .onTask
        } else if isOther || look.isEntertainment || votes.values.contains(3) {
            .elsewhere
        } else {
            .unclear
        }
        Self.log.info("The running task: \(String(describing: finding), privacy: .public)")
        if finding == .onTask {
            note(look, in: &onTask, limit: 2)
            return back(at: time)
        }
        note(look, in: &away, limit: 6)
        backSince = nil
        guard !isAsking else { return Self.interval }
        let since = strayedSince ?? time
        strayedSince = since
        unsure += 1
        let limit = finding == .elsewhere ? SwitchTiming.clear : SwitchTiming.unsure
        let rest = limit * (1 + putOff) - time.timeIntervalSince(since)
        guard unsure >= 2, rest <= 0 else { return min(max(rest, Self.secondLook), Self.interval) }
        guard now() >= quietUntil else { return Self.interval }
        // One piece of work can take many windows, so look at them together before interrupting.
        // That puts the question off, but no more than twice.
        if putOff < 2, await ScreenReader.isPart(of: task.title, seen: onTask, later: away) {
            putOff += 1
            return min(limit, Self.interval)
        }
        guard store.running?.id == task.id, canLook else { return Self.interval }
        settle()
        quietUntil = now().addingTimeInterval(Self.interval)
        isAsking = true
        // Still away, for when they come back.
        strayedSince = since
        away = [look]
        askIfStillWorking(task, { [weak self] in
            guard let self, isAsking else { return true }
            // Nothing stops a task here that was started on another device, when the person leaves.
            return store.isStartedElsewhere && TaskStore.systemSecondsSinceInput() > TaskStore.idleLimit
        }, { [weak self] answer in
            guard let self else { return }
            switch answer {
            // What they are in now, which may not be what led to the question.
            case true?: confirm(away.last ?? look, for: task)
            case false?: store.stop(task, at: since)
            case nil: break
            }
            settle()
        })
        return Self.interval
    }

    /// Only a stay of a minute ends a side trip. A glance at the task in between doesn't.
    private func back(at time: Date) -> TimeInterval {
        let since = backSince ?? time
        backSince = since
        let rest = Self.secondLook - time.timeIntervalSince(since)
        guard strayedSince != nil, rest > 0 else {
            settle()
            return Self.interval
        }
        return rest
    }

    private func note(_ look: Look, in looks: inout [Look], limit: Int) {
        looks = (looks.filter { $0.window != look.window } + [look]).suffix(limit)
    }

    private func settle() {
        unsure = 0
        away = []
        putOff = 0
        backSince = nil
        strayedSince = nil
        candidateID = nil
        isAsking = false
    }

    private func confirm(_ look: Look, for task: TaskItem) {
        confirmed.insert(look.window)
        let details = KeyDetail.candidates(app: look.app, title: look.title)
        Task {
            guard let detail = await ScreenReader.keyDetail(of: details, task: task.title, in: look) else { return }
            store.remember(detail, for: task)
        }
    }

    // MARK: Without one

    private func consider(_ task: TaskItem?, _ look: Look, at time: Date) -> TimeInterval {
        guard let task, declined["\(task.id)\n\(look.window)", default: .distantPast] < now() else {
            candidateID = nil
            return Self.interval
        }
        guard candidateID == task.id else {
            candidateID = task.id
            candidateSince = time
            return Self.secondLook
        }
        let rest = Self.secondLook - time.timeIntervalSince(candidateSince)
        guard rest <= 0 else { return rest }
        guard now() >= quietUntil else { return Self.interval }
        candidateID = nil
        quietUntil = now().addingTimeInterval(Self.interval)
        let key = "\(task.id)\n\(look.window)"
        ask(
            .workingOn(task.title),
            { [store] in store.startIfNothingRuns(task) },
            { [weak self] in
                guard let self else { return }
                self.declined[key] = self.now().addingTimeInterval(24 * 60 * 60)
                // If a detail led here, it isn't what gives this task away after all.
                self.store.forgetDetails(of: task) { KeyDetail.isShown($0, app: look.app, title: look.title) }
            },
            { [weak self] in
                guard let self else { return }
                self.declined[key] = self.now().addingTimeInterval(60 * 60)
            }
        )
        return Self.interval
    }
}
