import Foundation

/// What each popup says. Dev mode shows the same ones.
extension Bubble {
    static let stillWorking = "Still working on this?"
    static let workingOnThis = "Working on this?"
    static let screenOffer = "Tell you when you’re off task?"
    static let screenOfferCaption = "Looks at your screen, only on this Mac"

    func tell(_ milestone: Milestone, about title: String?) {
        show(BubbleMessage(caption: title, text: milestone.text))
    }

    func askToKeepTime(
        since: Date, about title: String,
        yes: @escaping () -> Void, no: @escaping () -> Void, onIgnore: @escaping () -> Void
    ) {
        ask(
            "Count the last \(DurationText.span(seconds: Int(-since.timeIntervalSinceNow)))?", about: title,
            yes: yes, no: no, onIgnore: onIgnore
        )
    }

    /// Without progress, the time is overtime.
    func offerToContinue(
        _ title: String, time: String, progress: Double?,
        onPress: @escaping () -> Void, onIgnore: @escaping () -> Void
    ) {
        show(
            BubbleMessage(caption: "Continue?", text: title, time: time, progress: progress, symbol: "play.fill"),
            onPress: onPress, onIgnore: onIgnore
        )
    }
}
