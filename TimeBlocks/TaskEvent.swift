import Foundation

/// Something that happened to a task, kept for its details in History.
nonisolated struct TaskEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case created, started, paused, completed, archived, restored, reset
        /// Stopped by the app: no input, nobody at the Mac, or the app quit.
        case idle, slept, quit
        /// Started again after the app had stopped it.
        case resumed
        /// The planned time was edited.
        case planned
    }

    let kind: Kind
    let date: Date
    /// The planned time from here on, for `created` and `planned`.
    var minutes: Int?
    /// The device it happened on, for `started` and `resumed`.
    var device: String?
}
