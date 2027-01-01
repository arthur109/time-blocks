import Foundation

/// Whether this Mac knows what happened on the person's other devices while it was asleep or
/// the app wasn't running.
final class Freshness {
    private(set) var isFresh: Bool
    private var round = 0

    /// Without an account, there is nothing to wait for.
    init(isNeeded: Bool) { isFresh = !isNeeded }

    func expire(isNeeded: Bool) {
        round += 1
        isFresh = !isNeeded
    }

    /// Fresh again once the server has answered. If it doesn't, nobody waits for long.
    func renew(_ ask: @escaping () async -> Bool) {
        round += 1
        let round = round
        Task {
            let hasAnswered = await ask()
            if round == self.round { isFresh = isFresh || hasAnswered }
        }
    }
}
