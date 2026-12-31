import SwiftUI

@main
struct TimeBlocksApp: App {
    @State private var store: TaskStore
    @State private var updater: Updater
    @State private var request: PanelRequest
    @State private var devMode: DevMode
    @State private var onboarding: Onboarding
    private let hoverOpener = HoverOpener()
    private let dayPlan: DayPlan
    private let returnReminder: ReturnReminder
    /// A ScreenWatcher, which needs macOS 27.
    private let watcher: AnyObject?

    init() {
        let bubble = Bubble()
        let onboarding = Onboarding(bubble: bubble)
        let store = TaskStore()
        bubble.follow(store)
        if #available(macOS 27.0, *) {
            let screenWatcher = ScreenWatcher(store: store) { bubble.ask($0, yes: $1, no: $2, onIgnore: $3) }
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
        returnReminder = ReturnReminder(store: store) { task in
            guard !MenuBarItem.isPanelOpen, !bubble.isBusy else { return false }
            bubble.offerToContinue(task, in: store, onPress: { store.start(task) })
            return true
        }
        returnReminder.start()
        _devMode = State(initialValue: DevMode(store: store, bubble: bubble, request: request))
        _onboarding = State(initialValue: onboarding)
        _request = State(initialValue: request)
        _store = State(initialValue: store)
        _updater = State(initialValue: Updater { store.prepareForRestart() })
    }

    var body: some Scene {
        MenuBarExtra {
            OnboardedPanel(store: store)
                .environment(request)
                .environment(devMode)
                .environment(onboarding)
        } label: {
            MenuBarLabel(store: store, onboarding: onboarding)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(updater)
        }
    }
}
