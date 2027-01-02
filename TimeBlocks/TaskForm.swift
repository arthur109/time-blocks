import SwiftUI

/// Adds a task, or edits the one it is given.
struct TaskForm: View {
    private enum Field { case title, time }

    struct Remove {
        let archive: () -> Void
        let delete: () -> Void
    }

    /// The same for every task, whatever was open before.
    static let size = CGSize(width: 300, height: 104)

    /// Shown as the hint, and used when the time is left empty.
    static let defaultMinutes = 45

    /// Nil when there is no list to go back to.
    let back: (() -> Void)?
    let showHistory: () -> Void
    let save: (String, Int) -> Void
    /// Only for a task that already exists.
    var remove: Remove?
    @State private var title: String
    @State private var time: String
    @State private var isSaved = false
    @FocusState private var focus: Field?

    init(
        task: TaskItem?,
        back: (() -> Void)?,
        showHistory: @escaping () -> Void,
        remove: Remove? = nil,
        save: @escaping (String, Int) -> Void
    ) {
        self.remove = remove
        self.back = back
        self.showHistory = showHistory
        self.save = save
        _title = State(initialValue: task?.title ?? "")
        _time = State(initialValue: task.map { DurationText.string(minutes: $0.minutes) } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if let back {
                    IconButton(title: "Back", symbol: "chevron.left", size: 13, edge: .leading, action: back)
                        .keyboardShortcut(.cancelAction)
                        .padding(.leading, 10)
                }
                Spacer()
                if let remove {
                    HStack(spacing: 4) {
                        IconButton(title: "Archive", symbol: "archivebox", size: 13, edge: .trailing) { leave(by: remove.archive) }
                            .help("Archive")
                        IconButton(title: "Delete", symbol: "trash", size: 13, edge: .trailing) { leave(by: remove.delete) }
                            .help("Delete")
                    }
                    .padding(.trailing, 6)
                }
                // The system's own confirm button: a check mark on tinted glass.
                Button(role: .confirm, action: submit)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
                    .controlSize(.extraLarge)
                    .tint(.action)
                    .disabled(trimmedTitle.isEmpty)
                    .padding(.trailing, 3)
            }
            .frame(height: IconButton.barHeight)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Task", text: $title, prompt: Text(""))
                    .hint("Task", when: title.isEmpty)
                    .font(.system(size: 17, weight: .semibold))
                    .focused($focus, equals: .title)
                    .onSubmit { focus = .time }

                TextField("Time", text: $time, prompt: Text(""))
                    .hint(DurationText.string(minutes: Self.defaultMinutes), when: time.isEmpty)
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .focused($focus, equals: .time)
                    .onChange(of: time) { _, typed in
                        let tidy = DurationText.format(typed)
                        if tidy != typed { time = tidy }
                    }
                    .onSubmit(submit)
            }
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)
        }
        .overlay(alignment: .bottomTrailing) {
            if back == nil {
                MoreMenu(hasTasks: false, showHistory: showHistory).equatable().padding(.trailing, 10)
            }
        }
        .onChange(of: focus) { old, _ in
            // Leaving the field spells the time out: "90" becomes "1h 30m".
            if old == .time, let minutes = DurationText.minutes(from: time) {
                time = DurationText.string(minutes: minutes)
            }
        }
        .task {
            // The field can only take focus once it is in the window.
            try? await Task.sleep(for: .milliseconds(50))
            focus = .title
        }
        // It can also be there before the panel opens.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if (notification.object as? NSWindow)?.level == .popUpMenu, focus == nil { focus = .title }
        }
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func leave(by remove: () -> Void) {
        guard !isSaved else { return }
        isSaved = true
        remove()
    }

    /// Saves, or goes to whatever is still missing.
    private func submit() {
        // Still pressable while it slides away.
        guard !isSaved else { return }
        if trimmedTitle.isEmpty {
            focus = .title
        } else if let minutes = time.isEmpty ? Self.defaultMinutes : DurationText.minutes(from: time) {
            isSaved = true
            save(trimmedTitle, minutes)
        } else {
            focus = .time
        }
    }
}

extension View {
    /// A placeholder that stays gray. The system's own turns nearly white on glass.
    func hint(_ text: String, when isEmpty: Bool, alignment: Alignment = .leading) -> some View {
        overlay(alignment: alignment) {
            if isEmpty {
                Text(text)
                    .opacity(0.3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
