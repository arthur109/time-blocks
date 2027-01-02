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

    init(store: TaskStore, bubble: Bubble, request: PanelRequest, phoneOffer: PhoneOffer) {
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
        /// Runs the task from just before, so it comes up by itself.
        func reach(_ milestone: Milestone, in task: TaskItem) {
            store.pretend(task, tracked: task.duration - TimeInterval(milestone.remaining) - 1)
            if let task = store.active { store.start(task) }
        }
        func offerToContinue(_ task: TaskItem) {
            bubble.offerToContinue(task, in: store, onPress: { store.start(task) })
        }

        add("Plan for today") { bubble.askForPlan(add: request.add) }
        add("Get on iPhone") {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                phoneOffer.showNext()
                MenuBarItem.open()
            }
        }
        addForTask("Check it off") { task in
            request.tipFor = task.id
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                MenuBarItem.open()
            }
        }
        addForTask("Now running") { task in
            if store.running == nil { store.start(task) }
            bubble.showRunning(in: store, edit: request.edit)
        }
        addForTask("Time left") { reach(Milestone.all(minutes: $0.minutes)[0], in: $0) }
        addForTask("Time’s up") { reach(Milestone.all(minutes: $0.minutes).last!, in: $0) }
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
            bubble.askIfStillWorking(on: task, in: store) { if $0 == false { store.stop(task, at: Date()) } }
        }
        addForTask("Working on this") { task in
            store.pause()
            bubble.ask(.workingOn(task.title), yes: { store.startIfNothingRuns(task) })
        }
        add("Screen recording") { bubble.ask(.seeScreen, yes: ScreenAccess.ask, no: ScreenAccess.refuse) }
    }
}
