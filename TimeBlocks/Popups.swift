import Foundation

/// Every popup, once: what it says and shows. What the answers do is up to whoever shows it.
extension Bubble {
    enum Question {
        case stillWorking(on: String)
        case workingOn(String)
        case seeScreen

        var message: BubbleMessage {
            switch self {
            case .stillWorking(let title):
                BubbleMessage(caption: title, text: "Still working on this?", answers: .init(), pausesOnNo: true)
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

    func askForPlan(add: @escaping () -> Void) {
        let answers = BubbleMessage.Answers(no: "Nothing", yes: "Add something", yesSymbol: "plus", isBelow: true)
        show({ BubbleMessage(text: "What’s the plan for today?", answers: answers) }, onAnswer: { if $0 { add() } }, onIgnore: nil)
    }

    func tell(_ milestone: Milestone, about title: String?) {
        show(BubbleMessage(caption: title, text: milestone.text))
    }

    func offerToContinue(
        _ task: TaskItem, in store: TaskStore,
        onPress: @escaping () -> Void, onIgnore: @escaping () -> Void = {}
    ) {
        show(
            BubbleMessage(
                caption: "Continue?", text: task.title, time: store.timeText(of: task),
                progress: store.remaining(of: task) < 0 ? nil : store.progress(of: task), symbol: "play.fill"
            ),
            onPress: onPress, onIgnore: onIgnore
        )
    }

    private func askToKeepTime(
        since: Date, about title: String,
        yes: @escaping () -> Void, no: @escaping () -> Void, onIgnore: @escaping () -> Void
    ) {
        show({
            BubbleMessage(
                caption: title, text: "Count the last \(DurationText.span(seconds: Int(-since.timeIntervalSinceNow)))?",
                answers: .init()
            )
        }, onAnswer: { $0 ? yes() : no() }, onIgnore: onIgnore)
    }

    // MARK: From a store

    /// Shows what comes up in a store, and does there what the person answers.
    func follow(_ store: TaskStore) {
        store.onMilestone = { [unowned store] in self.tell($0, about: store.active?.title) }
        store.onOffer = { [unowned store] in self.show($0, in: store) }
    }

    func show(_ offer: TaskStore.Offer?, in store: TaskStore) {
        switch offer {
        case .keepTime(let task, let since):
            askToKeepTime(
                since: since, about: task.title,
                yes: store.keepTime, no: store.dropTime, onIgnore: store.ignoreOffer
            )
        case .resume(let task):
            offerToContinue(task, in: store, onPress: store.acceptOffer, onIgnore: store.ignoreOffer)
        case nil:
            hide()
        }
    }
}
