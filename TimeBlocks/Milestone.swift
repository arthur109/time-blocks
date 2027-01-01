import Foundation

/// A point worth mentioning while a task runs.
nonisolated struct Milestone: Equatable {
    /// Seconds left when it is reached.
    let remaining: Int
    let text: String

    /// The milestones of a task, first to last. When two would come close together, only
    /// the more important one stays.
    static func all(minutes: Int) -> [Milestone] {
        let total = minutes * 60
        let tenth = max(1, Int((Double(minutes) / 10).rounded()))
        // Halfway, on a whole minute so the time left it shows is exact.
        let half = (minutes + 1) / 2
        let byImportance = [
            Milestone(remaining: 0, text: "Time’s up"),
            minutes == 1
                ? Milestone(remaining: 30, text: "30 seconds left")
                : Milestone(remaining: half * 60, text: left(half)),
            Milestone(remaining: tenth * 60, text: left(tenth)),
            Milestone(remaining: 15 * 60, text: left(15)),
        ]
        var kept: [Milestone] = []
        for (index, milestone) in byImportance.enumerated() where milestone.remaining < total {
            // The last one only helps where there is a long time without any.
            let closest = index == 3 ? 5 * 60 : min(max(20, total / 20), 5 * 60)
            if kept.allSatisfy({ abs($0.remaining - milestone.remaining) >= closest }) {
                kept.append(milestone)
            }
        }
        return kept.sorted { $0.remaining > $1.remaining }
    }

    /// The latest one reached as the time left went from one value to another.
    static func reached(minutes: Int, from before: Int, to now: Int) -> Milestone? {
        all(minutes: minutes).last { before > $0.remaining && now <= $0.remaining }
    }

    private static func left(_ minutes: Int) -> String {
        DurationText.words(seconds: minutes * 60) + " left"
    }
}
