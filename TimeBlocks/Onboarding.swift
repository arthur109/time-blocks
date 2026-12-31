import SwiftUI

/// The first launch: why someone would use the app, then adding and starting tasks on the
/// normal screens, with one hint at a time. Quitting halfway keeps the place.
@Observable
final class Onboarding {
    enum Step: String { case why, add, start }

    private static let key = "onboarding"

    private(set) var step: Step? {
        didSet { if trial == nil { UserDefaults.standard.set(step?.rawValue ?? "done", forKey: Self.key) } }
    }
    /// Stands in for the person's own tasks while someone who isn't new looks at this again.
    private(set) var trial: TaskStore?
    @ObservationIgnored private let bubble: Bubble?

    /// Make this before anything else saves something. Whoever has any saved data isn't new.
    init(isNew: Bool = Onboarding.hasNoData, bubble: Bubble? = nil) {
        self.bubble = bubble
        if let saved = UserDefaults.standard.string(forKey: Self.key) {
            step = Step(rawValue: saved)
        } else if isNew {
            step = .why
            Task { await openPanel() }
        }
    }

    static var hasNoData: Bool {
        Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain)?.isEmpty ?? true
    }

    /// What the list says below the tasks.
    var hint: String? {
        switch step {
        case .add: "Add two things you want to do today, and how long you think they’ll take."
        case .start: "When you’re ready to start one, press play next to it."
        case .why, nil: nil
        }
    }

    /// Coming down by itself shows where the app lives.
    private func openPanel() async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(200))
            if MenuBarItem.window != nil { return MenuBarItem.open() }
        }
    }

    func understood() {
        if step == .why { step = .add }
    }

    func has(tasks: Int) {
        guard step == .add || step == .start, tasks == 0 || tasks >= 2 else { return }
        let next: Step = tasks == 0 ? .add : .start
        guard next != step else { return }
        Task {
            // The new task is seen first.
            try? await Task.sleep(for: .milliseconds(500))
            if step != nil { withAnimation(.smooth) { step = next } }
        }
    }

    func started() {
        guard step == .add || step == .start else { return }
        step = nil
        Task {
            // The clock is seen starting before the panel goes back up to it.
            try? await Task.sleep(for: .seconds(1))
            MenuBarItem.close()
            bubble?.explain(
                "Time has started. Go!",
                detail: "Click above to pause or switch tasks",
                then: stopTrial
            )
        }
    }

    // MARK: Looking at it again

    func startTrial() {
        trial = TaskStore(isTemporary: true)
        step = .why
        MenuBarItem.open()
    }

    func stopTrial() {
        guard let trial else { return }
        trial.pause()
        step = nil
        self.trial = nil
    }
}

struct WhyView: View {
    static let size = CGSize(width: 300, height: 132)

    let next: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Don’t let one task take your whole day. Set a time limit for each, and keep sight of what’s next.")
                .font(.system(size: 14))
                .multilineTextAlignment(.center)
                .frame(maxHeight: .infinity)
            Button { if !NSApp.isRepeatClick { next() } } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(.action)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
    }
}
