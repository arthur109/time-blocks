import AuthenticationServices
import SwiftUI

/// The first launch: what the app is for and signing in, the screen check, then adding and
/// starting tasks on the normal screens, with one hint at a time. Quitting halfway keeps the place.
@Observable
final class Onboarding {
    enum Step: String { case why, screen, add, start }

    private static let key = "onboarding"

    private(set) var step: Step? {
        didSet { if trial == nil { UserDefaults.standard.set(step?.rawValue ?? "done", forKey: Self.key) } }
    }
    /// Stands in for the person's own tasks while someone who isn't new looks at this again.
    private(set) var trial: TaskStore?
    @ObservationIgnored private let bubble: Bubble?
    @ObservationIgnored private let canAskForScreen: () -> Bool

    /// Make this before anything else saves something. Whoever has any saved data isn't new.
    init(
        isNew: Bool = Onboarding.hasNoData, bubble: Bubble? = nil,
        canAskForScreen: @escaping () -> Bool = { ScreenAccess.canAskNewcomer },
        isBackFromAsking: Bool = ScreenAccess.isBackFromAsking
    ) {
        self.bubble = bubble
        self.canAskForScreen = canAskForScreen
        if let saved = UserDefaults.standard.string(forKey: Self.key) {
            // Signing in was a step of its own until 1.1.12.
            step = saved == "signIn" ? .why : Step(rawValue: saved)
            // Answered in System Settings meanwhile, or the Mac can't do it right now.
            if step == .screen, !canAskForScreen() { step = .add }
            // Back after quitting in the middle of this, or after macOS closed the app for the permission.
            if step != nil {
                let launch = Launch()
                Task { await openPanel { isBackFromAsking || launch.isByPerson } }
            }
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
        case .add: "Add two things to do today."
        case .start: "Press play when you’re ready."
        case .why, .screen, nil: nil
        }
    }

    /// Coming down by itself shows where the app lives.
    private func openPanel(if isWanted: () -> Bool = { true }) async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(200))
            guard MenuBarItem.window != nil else { continue }
            if isWanted() { MenuBarItem.open() }
            return
        }
    }

    func understood(hasTasks: Bool) {
        guard step == .why else { return }
        if trial != nil || canAskForScreen() { step = .screen } else { finishScreens(hasTasks: hasTasks) }
    }

    func answeredScreen(isAllowed: Bool, hasTasks: Bool) {
        guard step == .screen else { return }
        // Before macOS asks, as it may close the app, which then carries on from here.
        finishScreens(hasTasks: hasTasks)
        guard trial == nil else { return }
        guard isAllowed else { return ScreenAccess.offered() }
        ScreenAccess.ask()
        Task {
            // That took the focus, which closes the panel.
            await ScreenAccess.untilAnswered { step != nil }
            if step != nil { MenuBarItem.open() }
        }
    }

    /// Whoever already has tasks from another device knows how it works.
    private func finishScreens(hasTasks: Bool) {
        step = hasTasks && trial == nil ? nil : .add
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

/// What opened the app: the person, and not the Mac as it started or an update. Make this
/// before the app has finished launching.
private final class Launch {
    private(set) var isByPerson = false

    init() {
        guard !TaskStore.isBackFromUpdate else { return }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                let reason = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)
                self?.isByPerson = reason?.enumCodeValue != keyAELaunchedAsLogInItem
            }
        }
    }
}

/// A sentence or a question that has the panel to itself, over its answers. These share the
/// width like in a macOS alert, with the main one at the right.
private struct Statement<Answers: View>: View {
    var title: String?
    let text: String
    /// The three dots, for whoever can't get to the list that has them.
    var hasMenu = false
    @ViewBuilder let answers: Answers

    private static var width: CGFloat { 300 }
    private static var margin: CGFloat { 16 }
    private static var textSize: CGFloat { 14 }
    private static var titleGap: CGFloat { 2 }
    private static var answerGap: CGFloat { 18 }
    private static var answerHeight: CGFloat { 30 }
    private static var menuWidth: CGFloat { 20 }

    /// Without the inset that the panel adds at the top.
    static func size(title: String? = nil, text: String, hasMenu: Bool = false) -> CGSize {
        var height = height(of: text, hasMenu: hasMenu)
        if let title { height += self.height(of: title) + titleGap }
        return CGSize(width: width, height: margin - PanelView.inset + height + answerGap + answerHeight + margin)
    }

    private static func height(of text: String, hasMenu: Bool = false) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: textSize)]).boundingRect(
            with: NSSize(width: width - 2 * margin - (hasMenu ? menuWidth : 0), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: Self.textSize, weight: .semibold))
                    .padding(.bottom, Self.titleGap)
            }
            Text(text)
                .font(.system(size: Self.textSize))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, hasMenu ? Self.menuWidth : 0)
            Spacer(minLength: 0)
            HStack(spacing: 8) { answers.frame(maxWidth: .infinity) }
                .buttonSizing(.flexible)
                .controlSize(.large)
                .buttonBorderShape(.capsule)
                .frame(height: Self.answerHeight)
        }
        .overlay(alignment: .topTrailing) {
            if hasMenu {
                // In line with the first line of text.
                MoreMenu(hasTasks: false, showHistory: nil).equatable().frame(height: 17)
            }
        }
        .padding(.top, Self.margin - PanelView.inset)
        .padding([.horizontal, .bottom], Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The look of Apple's own button, which it wants for this: black, or white in dark mode, and
/// in the language of the Mac. A button around it does the work, as signing in happens on
/// Apple's page.
private struct AppleLabel: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Its color is set for good when it is made.
        AppleButton(style: colorScheme == .dark ? .white : .black).id(colorScheme)
            .allowsHitTesting(false)
            .contentShape(.capsule)
    }
}

private struct AppleButton: NSViewRepresentable {
    let style: ASAuthorizationAppleIDButton.Style

    func makeNSView(context: Context) -> ASAuthorizationAppleIDButton {
        let button = ASAuthorizationAppleIDButton(type: .signIn, style: style)
        // A capsule.
        button.cornerRadius = 100
        return button
    }

    func updateNSView(_ button: ASAuthorizationAppleIDButton, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ASAuthorizationAppleIDButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
    }
}

/// As high as Apple's button, which has to be a little larger than the usual ones.
private struct AnswerLabel: View {
    let title: String
    var body: some View { Text(title).frame(height: 18) }
}

private extension View {
    /// Return presses it, but not while it slides away, or the next screen's wouldn't get it.
    func mainAnswer(isCurrent: Bool) -> some View {
        buttonStyle(.glassProminent).tint(.action).keyboardShortcut(isCurrent ? .defaultAction : nil)
    }
}

/// Asks for what the screen check needs. macOS asks once more after Allow.
struct ScreenQuestion: View {
    private static let title = "Screen Check"
    private static let text = "Want a nudge when you get distracted?"
    static var size: CGSize { Statement<EmptyView>.size(title: title, text: text) }

    let answer: (Bool) -> Void
    @Environment(Onboarding.self) private var onboarding

    var body: some View {
        Statement(title: Self.title, text: Self.text) {
            Button { if !NSApp.isRepeatClick { answer(false) } } label: { AnswerLabel(title: "Not now") }.buttonStyle(.glass)
            Button { if !NSApp.isRepeatClick { answer(true) } } label: { AnswerLabel(title: "Allow") }
                .mainAnswer(isCurrent: onboarding.step == .screen)
        }
    }
}

/// The first screen, and the only one after signing out.
struct SignInView: View {
    /// What the sentence is about, which also decides the buttons.
    private enum Topic {
        case purpose, tasks, otherTasks, failure

        var text: String {
            switch self {
            case .purpose: "Plan your day in tasks.\nSet a target time for each."
            case .tasks: "Sign in to see your tasks."
            case .otherTasks: "Add this Mac’s tasks to this account?\nThey’re from another account."
            case .failure: "That didn’t work. Try again."
            }
        }
    }

    static func size(isNew: Bool, sync: Sync) -> CGSize {
        Statement<EmptyView>.size(text: topic(isNew: isNew, hasFailed: false, sync: sync).text, hasMenu: !isNew)
    }

    private static func topic(isNew: Bool, hasFailed: Bool, sync: Sync) -> Topic {
        if hasFailed { .failure } else if sync.asksAboutTasks { .otherTasks } else { isNew ? .purpose : .tasks }
    }

    /// Whether the account already has tasks.
    let next: (Bool) -> Void

    @Environment(Sync.self) private var sync
    @Environment(Onboarding.self) private var onboarding
    /// The person's own, also while the panel shows others for a try.
    let store: TaskStore
    @State private var isBusy = false
    @State private var hasFailed = false

    /// Someone new sees the three dots for the first time with the list.
    private var isNew: Bool { onboarding.step == .why }
    private var isCurrent: Bool { isNew || sync.needsSignIn }
    /// Also while trying the onboarding again, when someone is signed in already.
    private var needsSignIn: Bool { sync.isAvailable && (!sync.isSignedIn || onboarding.trial != nil) }

    var body: some View {
        Statement(text: Self.topic(isNew: isNew, hasFailed: hasFailed, sync: sync).text, hasMenu: !isNew) {
            if sync.asksAboutTasks {
                Button { if !NSApp.isRepeatClick { finish(addingTasks: false) } } label: { AnswerLabel(title: "Don’t add") }.buttonStyle(.glass)
                Button { if !NSApp.isRepeatClick { finish(addingTasks: true) } } label: { AnswerLabel(title: "Add") }.mainAnswer(isCurrent: isCurrent)
            } else if needsSignIn {
                Button { if !NSApp.isRepeatClick { signIn() } } label: { AppleLabel() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(isCurrent ? .defaultAction : nil)
                    .accessibilityLabel("Sign in with Apple")
            } else {
                Button { if !NSApp.isRepeatClick { finish() } } label: { AnswerLabel(title: "Continue") }.mainAnswer(isCurrent: isCurrent)
            }
        }
        .disabled(isBusy)
        .onChange(of: sync.isSignedIn) {
            // Someone may also sign in from Settings.
            if sync.isSignedIn, !isBusy, onboarding.trial == nil { finish() }
        }
    }

    private func finish() { next(!store.state.tasks.isEmpty) }

    private func finish(addingTasks: Bool) {
        do {
            try sync.finishSignIn(addingTasks: addingTasks)
            finish()
        } catch {
            hasFailed = true
        }
    }

    private func signIn() {
        // While trying the onboarding again, someone may be signed in already.
        if sync.isSignedIn { return finish() }
        isBusy = true
        hasFailed = false
        Task {
            var isDone = false
            do {
                isDone = try await sync.signInOnWeb() && !sync.asksAboutTasks
                if isDone { await sync.flush() }
            } catch {
                hasFailed = true
            }
            // First, or the next screen's buttons can stay dead.
            isBusy = false
            if isDone { finish() }
            // Apple's page took the focus, which closes the panel.
            MenuBarItem.open()
        }
    }
}
