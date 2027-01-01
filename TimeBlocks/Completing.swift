import SwiftUI

/// Tasks showing their check before they are completed.
@Observable
final class Completing {
    private var pending: [UUID: Task<Void, Never>] = [:]

    func contains(_ task: TaskItem) -> Bool { pending[task.id] != nil }

    /// The check pops in and stays for a moment. Then the task fades while the ones below
    /// slide up, slower than the app's other movements so it can be enjoyed.
    /// Clicking again before that cancels it.
    func toggle(_ task: TaskItem, in store: TaskStore) {
        if let pending = pending[task.id] {
            pending.cancel()
            withAnimation(.quick) { self.pending[task.id] = nil }
            return
        }
        let completion = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.45)) { store.complete(task) }
            pending[task.id] = nil
        }
        withAnimation(.spring(duration: 0.3, bounce: 0.5)) { pending[task.id] = completion }
    }
}
