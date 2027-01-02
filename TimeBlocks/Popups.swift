import Foundation

/// Every popup, once: what it says and shows. What the answers do is up to whoever shows it.
extension Bubble {
    enum Question {
        case workingOn(String)
        case seeScreen

        var message: BubbleMessage {
            switch self {
            case .workingOn(let title):
                BubbleMessage(caption: title, text: "Working on this?", answers: .init())
            case .seeScreen:
                BubbleMessage(
                    caption: "Looks at your screen, only on this Mac", text: "Tell you when you’re off task?",
                    answers: .init()
                )
            }
        }
    }

    func ask(
        _ question: Question,
        yes: @escaping () -> Void = {}, no: @escaping () -> Void = {}, onIgnore: @escaping () -> Void = {}
    ) {
        show({ question.message }, onAnswer: { $0 ? yes() : no() }, onIgnore: onIgnore)
    }

    /// Stays until there is an answer, or the task is no longer running.
    func askIfStillWorking(
        on task: TaskItem, in store: TaskStore,
        isOver: @escaping () -> Bool = { false }, onEnd: @escaping (_ answer: Bool?) -> Void
    ) {
        keepAsking({
            BubbleMessage(
                caption: store.current(task).title, text: "Still working on this?",
                timer: BubbleMessage.Timer.untilStopped(task, in: store), answers: .init(), pausesOnNo: true
            )
        }, isOver: { isOver() || !store.isRunning(task) }, onEnd: onEnd)
    }

    func askForPlan(add: @escaping () -> Void) {
        let answers = BubbleMessage.Answers(no: "Nothing", yes: "Add something", yesSymbol: "plus", isBelow: true)
        show({ BubbleMessage(text: "What’s the plan for today?", answers: answers) }, onAnswer: { if $0 { add() } }, onIgnore: nil)
    }

    func tell(_ milestone: Milestone, about task: TaskItem, in store: TaskStore) {
        afterQuestion { [unowned self] in
            // The answer may have been that it doesn't go on.
            guard store.isRunning(task) else { return }
            show(BubbleMessage(caption: task.title, text: milestone.text, timer: { .init(of: task, in: store) }))
        }
    }

    func offerToContinue(
        _ task: TaskItem, in store: TaskStore,
        onPress: @escaping () -> Void, onIgnore: @escaping () -> Void = {}
    ) {
        // Stays as it was offered while it leaves, although the clock is running by then.
        let timer = BubbleMessage.Timer(of: task, in: store)
        show(
            BubbleMessage(caption: "Continue?", text: task.title, timer: { timer }, symbol: "play.fill"),
            onPress: onPress, onIgnore: onIgnore
        )
    }

    /// Shows what is running, as in the list, for when the person comes to this Mac and the
    /// task was started somewhere else.
    func showRunning(in store: TaskStore, edit: @escaping (TaskItem) -> Void) {
        guard let task = store.running else { return }
        // This shows it, too.
        missedAlert?.drop()
        show({
            BubbleMessage(text: task.title, row: PillRow(task: task, store: store, edit: edit))
        }, onAnswer: { _ in }, onIgnore: nil)
    }

    private func askToKeepTime(
        _ length: @escaping () -> TimeInterval, about title: String,
        yes: @escaping () -> Void, no: @escaping () -> Void, onIgnore: @escaping () -> Void
    ) {
        show({
            BubbleMessage(
                caption: title, text: "Count the last \(DurationText.span(seconds: Int(length())))?",
                answers: .init()
            )
        }, onAnswer: { $0 ? yes() : no() }, onIgnore: onIgnore)
    }

    // MARK: From a store

    /// Shows what comes up in a store, and does there what the person answers.
    func follow(_ store: TaskStore) {
        let missed = MissedAlert(store: store) { [unowned store] in self.tell($0, about: $1, in: store) }
        missedAlert = missed
        store.onMilestone = missed.reached
        store.onOffer = { [unowned store] in self.show($0, in: store) }
    }

    func show(_ offer: TaskStore.Offer?, in store: TaskStore) {
        switch offer {
        case .keepTime(let task, let since):
            askToKeepTime(
                { -since.timeIntervalSinceNow }, about: task.title,
                yes: store.keepTime, no: store.dropTime, onIgnore: store.ignoreOffer
            )
        case .keepBreak(let gap):
            askToKeepTime(
                { gap.length }, about: gap.task.title,
                yes: { store.keep(gap) }, no: { store.leaveOut(gap) }, onIgnore: { store.leaveOut(gap) }
            )
        case .resume(let task):
            offerToContinue(task, in: store, onPress: store.acceptOffer, onIgnore: store.ignoreOffer)
        case nil:
            hide()
        }
    }
}

private extension BubbleMessage.Timer {
    /// Stays at the last moment once the task stops, as No also takes time off while this leaves.
    static func untilStopped(_ task: TaskItem, in store: TaskStore) -> () -> Self {
        var last = Self(of: task, in: store)
        return {
            if store.isRunning(task) { last = .init(of: task, in: store) }
            return last
        }
    }

    init(of task: TaskItem, in store: TaskStore) {
        let task = store.current(task)
        let isOvertime = store.remaining(of: task) < 0
        let time = store.timeText(of: task)
        let longest = store.isRunning(task) ? DurationText.clock(seconds: max(task.minutes * 60, Int(task.tracked))) : time
        self.init(
            time: time, progress: isOvertime ? nil : store.progress(of: task),
            width: max(
                RowSize.width(of: longest, size: BubbleView.timeSize, weight: .medium),
                RowSize.width(of: time, size: BubbleView.timeSize, weight: .medium)
            )
        )
    }
}
