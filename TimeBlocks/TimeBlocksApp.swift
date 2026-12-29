import SwiftUI

@main
struct TimeBlocksApp: App {
    @State private var store: TaskStore
    @State private var updater: Updater

    init() {
        let store = TaskStore()
        let bubble = Bubble()
        store.onMilestone = { bubble.show($0.text) }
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
