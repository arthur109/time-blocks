import SwiftUI

/// What someone is writing to the developer. It stays until it is sent, also while the panel
/// is closed or shows something else.
@Observable
final class Feedback {
    enum Problem {
        case failure, tooMuch

        var text: String {
            switch self {
            case .failure: "That didn’t work. Try again."
            case .tooMuch: "Try again tomorrow."
            }
        }
    }

    /// As much as the server takes.
    private static let limit = 5000

    var text = "" {
        didSet {
            guard text != oldValue else { return }
            if text.unicodeScalars.count > Self.limit {
                text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(Self.limit)))
            }
            id = UUID()
            problem = nil
        }
    }
    /// The same for sending the same text again, so it can't arrive twice.
    @ObservationIgnored private var id = UUID()
    private(set) var isSending = false
    private(set) var problem: Problem?
    /// For a moment, as nothing else shows that it worked.
    private(set) var isJustSent = false

    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }

    func send(with sync: Sync, then finish: @escaping () -> Void) {
        guard !isSending, !isEmpty else { return }
        isSending = true
        problem = nil
        Task {
            defer { isSending = false }
            do {
                try await sync.sendFeedback(text, id: id)
            } catch Sync.Problem.server(429) {
                return problem = .tooMuch
            } catch {
                return problem = .failure
            }
            text = ""
            isJustSent = true
            finish()
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.smooth) { isJustSent = false }
        }
    }
}

/// Between the two buttons under the list, when the iPhone app isn't offered there.
struct FeedbackButton: View {
    let isJustSent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(isJustSent ? "Sent" : "Feedback")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize()
                .contentTransition(.opacity)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct FeedbackForm: View {
    static let size = CGSize(width: TaskForm.size.width, height: 160)
    /// What a text editor leaves free at its sides.
    private static let blankEdge: CGFloat = 5

    @Bindable var feedback: Feedback
    let back: () -> Void
    @Environment(Sync.self) private var sync
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                IconButton(title: "Back", symbol: "chevron.left", size: 13, edge: .leading, action: back)
                    .keyboardShortcut(.cancelAction)
                    .padding(.leading, 10)
                Spacer()
                Button(role: .confirm) { feedback.send(with: sync, then: back) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .tint(.action)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel("Send")
                    .disabled(feedback.isEmpty)
                    .opacity(feedback.isSending ? 0 : 1)
                    .overlay { if feedback.isSending { ProgressView().controlSize(.small) } }
                    .padding(.trailing, 3)
            }
            .overlay {
                if let problem = feedback.problem {
                    Text(problem.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: IconButton.barHeight)

            TextEditor(text: $feedback.text)
                .font(.system(size: RowSize.text))
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .focused($isFocused)
                .accessibilityLabel("Feedback")
                .padding(.horizontal, -Self.blankEdge)
                // Nobody can answer otherwise, as nothing else says who wrote it.
                .hint("Feedback, and your email for a reply", when: feedback.text.isEmpty, alignment: .topLeading)
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .disabled(feedback.isSending)
        }
        .task {
            // The field can only take focus once it is in the window.
            try? await Task.sleep(for: .milliseconds(50))
            isFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if (notification.object as? NSWindow)?.level == .popUpMenu { isFocused = true }
        }
    }
}
