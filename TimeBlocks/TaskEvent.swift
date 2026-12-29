import Foundation

/// Something that happened to a task, kept for its details in History.
nonisolated struct TaskEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case created, started, paused, completed, archived, restored, reset
        /// Paused by the app: no input, the Mac asleep or off, or the app quit.
        case idle, slept, quit
        /// Started again by the app after sleep.
        case resumed
        /// The planned time was edited.
        case planned
    }

    let kind: Kind
    let date: Date
    /// The planned time from here on, for `created` and `planned`.
    var minutes: Int?
}
