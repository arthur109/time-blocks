import Foundation

/// How soon being away from the running task leads to a question. One task can take a map, a
/// calendar and a document, and such a side trip is over once the task is back on screen.
nonisolated enum Sensitivity: String, CaseIterable {
    case low, medium, high

    static let key = "switchSensitivity"

    static var chosen: Sensitivity {
        UserDefaults.standard.string(forKey: key).flatMap(Sensitivity.init) ?? .medium
    }

    var title: String { rawValue.capitalized }

    /// With something on screen that is clearly another task, or entertainment.
    var sideTrip: TimeInterval {
        switch self {
        case .low: 10 * 60
        case .medium: 5 * 60
        case .high: 2 * 60
        }
    }

    /// With something on screen that may or may not belong to the task.
    var unclearSideTrip: TimeInterval { 2 * sideTrip }
}
