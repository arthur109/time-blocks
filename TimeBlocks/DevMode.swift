import Foundation
import Observation

/// With dev mode on in Settings, the three dots can bring up everything that otherwise only
/// comes at its own time. These are the real popups with their real answers, for the running
/// task or else the first one. Only what has to be true before is made up.
@Observable
final class DevMode {
    static let key = "devMode"

    struct Trigger: Identifiable {
        let name: String
        let needsTask: Bool
        let run: () -> Void
        var id: String { name }
    }

    /// In the order of the menu.
    private(set) var triggers: [Trigger] = []

    init(store: TaskStore, bubble: Bubble, request: PanelRequest) {
        func add(_ name: String, show: @escaping () -> Void) {
            triggers.append(Trigger(name: name, needsTask: false) {
                MenuBarItem.close()
                show()
            })
        }
        func addForTask(_ name: String, show: @escaping (TaskItem) -> Void) {
            triggers.append(Trigger(name: name, needsTask: true) {
                guard let task = store.running ?? store.today.first ?? store.tomorrow.first else { return }
                MenuBarItem.close()
                show(task)
            })
        }
        func offerToContinue(_ task: TaskItem) {
            bubble.offerToContinue(task, in: store, onPress: { store.start(task) })
        }

        add("Plan for today") { bubble.askForPlan(add: request.add) }
        addForTask("Check it off") { task in
            request.tipFor = task.id
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                MenuBarItem.open()
            }
        }
        addForTask("Time left") { bubble.tell(Milestone.all(minutes: $0.minutes)[0], about: $0.title) }
        addForTask("Time’s up") { bubble.tell(Milestone.all(minutes: $0.minutes).last!, about: $0.title) }
        addForTask("Count the last minutes") { task in
            let stoppedAt = Date(timeIntervalSinceNow: -12 * 60)
            store.pretend(task, stoppedAt: stoppedAt)
            bubble.show(.keepTime(task, since: stoppedAt), in: store)
        }
        addForTask("Continue") { task in
            store.pretend(task)
            if let task = store.active { offerToContinue(task) }
        }
        addForTask("Continue in overtime") { task in
            store.pretend(task, tracked: max(task.tracked, task.duration + 6 * 60))
            if let task = store.active { offerToContinue(task) }
        }
        addForTask("Still working") { task in
            if store.running == nil { store.start(task) }
            bubble.ask(.stillWorking(on: task.title), no: { store.stop(task, at: Date()) })
        }
        addForTask("Working on this") { task in
            store.pause()
            bubble.ask(.workingOn(task.title), yes: { store.startIfNothingRuns(task) })
        }
        add("Screen recording") { bubble.ask(.seeScreen, yes: ScreenAccess.ask, no: ScreenAccess.refuse) }
    }
}
