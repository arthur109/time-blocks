import SwiftUI

@main
struct TimeBlocksApp: App {
    @State private var store: TaskStore
    @State private var updater: Updater
    private let hoverOpener = HoverOpener()
    /// A ScreenWatcher, which needs macOS 27.
    private let watcher: AnyObject?

    init() {
        let store = TaskStore()
        let bubble = Bubble()
        store.onMilestone = { bubble.show(BubbleMessage(caption: store.active?.title, text: $0.text)) }
        store.onOffer = { offer in
            switch offer {
            case .keepTime(let task, let since):
                bubble.ask(
                    "Count the last \(DurationText.span(seconds: Int(-since.timeIntervalSinceNow)))?",
                    about: task.title,
                    yes: store.keepTime, no: store.dropTime, onIgnore: store.ignoreOffer
                )
            case .resume(let task):
                let isOvertime = store.remaining(of: task) < 0
                bubble.show(
                    BubbleMessage(
                        caption: "Continue?", text: task.title, time: store.timeText(of: task),
                        progress: isOvertime ? nil : store.progress(of: task), symbol: "play.fill"
                    ),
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
        _store = State(initialValue: store)
        _updater = State(initialValue: Updater { store.prepareForRestart() })
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(updater)
        }
    }
}
