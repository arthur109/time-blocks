import Foundation
import Observation

/// With dev mode on in Settings, the three dots can show everything that otherwise only
/// comes up at its own time. None of it changes a task.
@Observable
final class DevMode {
    static let key = "devMode"

    struct Trigger: Identifiable {
        let name: String
        let run: () -> Void
        var id: String { name }
    }

    /// In the order of the menu.
    private(set) var triggers: [Trigger] = []
    private let bubble: Bubble
    /// The last popup from here, which another may replace.
    private var shown = 0

    init(store: TaskStore, bubble: Bubble, request: PanelRequest) {
        self.bubble = bubble
        var title: String { (store.active ?? store.next)?.title ?? "Write report" }
        func offerToContinue(isOvertime: Bool = false) {
            bubble.offerToContinue(
                title, time: isOvertime ? "51:20" : "24:13", progress: isOvertime ? nil : 0.45, onPress: {}, onIgnore: {}
            )
        }

        add("Plan for today") { bubble.askForPlan(add: request.add) }
        add("Time left") { bubble.tell(Milestone.all(minutes: 45)[0], about: title) }
        add("Time’s up") { bubble.tell(Milestone.all(minutes: 45).last!, about: title) }
        add("Count the last minutes") {
            bubble.askToKeepTime(
                since: Date(timeIntervalSinceNow: -12 * 60), about: title, yes: {}, no: {
                    offerToContinue()
                    self.shown = bubble.count
                }, onIgnore: {}
            )
        }
        add("Continue") { offerToContinue() }
        add("Continue in overtime") { offerToContinue(isOvertime: true) }
        add("Still working") { bubble.ask(Bubble.stillWorking, about: title, yes: {}, no: {}, onIgnore: {}) }
        add("Screen recording") {
            bubble.ask(Bubble.screenOffer, about: Bubble.screenOfferCaption, yes: {}, no: {}, onIgnore: {})
        }
        add("Working on this") { bubble.ask(Bubble.workingOnThis, about: title, yes: {}, no: {}, onIgnore: {}) }
    }

    /// A popup waits until the panel is closed. One that is really asking something goes first.
    private func add(_ name: String, show: @escaping () -> Void) {
        triggers.append(Trigger(name: name) { [weak self] in
            guard let self else { return }
            MenuBarItem.close()
            guard !bubble.isBusy || bubble.count == shown else { return }
            show()
            shown = bubble.count
        })
    }
}
