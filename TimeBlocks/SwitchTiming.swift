import Foundation

/// How many minutes away from the running task lead to a question. One task can take a map, a
/// calendar and a document, and such a side trip is over once the task is back on screen.
nonisolated enum SwitchTiming {
    /// With something on screen that is clearly another task, or entertainment.
    static let clearKey = "minutesOffTask"
    static let clearDefault = 5.0
    /// With something on screen that may or may not belong to the task.
    static let unsureKey = "minutesUnsure"
    static let unsureDefault = 10.0

    static let range = 1.0...60

    static var clear: TimeInterval { seconds(clearKey, clearDefault) }
    static var unsure: TimeInterval { seconds(unsureKey, unsureDefault) }

    private static func seconds(_ key: String, _ usual: Double) -> TimeInterval {
        let minutes = UserDefaults.standard.object(forKey: key) as? Double ?? usual
        return min(max(minutes, range.lowerBound), range.upperBound) * 60
    }
}
