import SwiftUI

@main
struct TimeBlocksApp: App {
    @State private var store: TaskStore
    @State private var updater: Updater
    @State private var request: PanelRequest
    @State private var devMode: DevMode
    private let hoverOpener = HoverOpener()
    private let dayPlan: DayPlan
    /// A ScreenWatcher, which needs macOS 27.
    private let watcher: AnyObject?

    init() {
        let store = TaskStore()
        let bubble = Bubble()
        store.onMilestone = { bubble.tell($0, about: store.active?.title) }
        store.onOffer = { offer in
            switch offer {
            case .keepTime(let task, let since):
                bubble.askToKeepTime(
                    since: since, about: task.title,
                    yes: store.keepTime, no: store.dropTime, onIgnore: store.ignoreOffer
                )
            case .resume(let task):
                let isOvertime = store.remaining(of: task) < 0
                bubble.offerToContinue(
                    task.title, time: store.timeText(of: task),
                    progress: isOvertime ? nil : store.progress(of: task),
                    onPress: store.acceptOffer, onIgnore: store.ignoreOffer
                )
            case nil:
                bubble.hide()
            }
        }
        if #available(macOS 27.0, *) {
            let screenWatcher = ScreenWatcher(store: store) { question, caption, yes, no, onIgnore in
                bubble.ask(question, about: caption, yes: yes, no: no, onIgnore: onIgnore)
            }
            screenWatcher.start()
            watcher = screenWatcher
        } else {
            watcher = nil
        }
        Task { ScreenAccess.continueAfterReopening(store) }
        TrainingData(store: store).start()
        let request = PanelRequest()
        dayPlan = DayPlan(store: store) {
            guard !MenuBarItem.isPanelOpen, !bubble.isBusy else { return false }
            bubble.askForPlan(add: request.add)
            return true
        }
        dayPlan.start()
        _devMode = State(initialValue: DevMode(store: store, bubble: bubble, request: request))
        _request = State(initialValue: request)
        _store = State(initialValue: store)
        _updater = State(initialValue: Updater { store.prepareForRestart() })
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(store)
                .environment(request)
                .environment(devMode)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(updater)
        }
    }
}
