import SwiftUI

struct BubbleMessage {
    var caption: String?
    let text: String
    /// A task's time, over its progress or, without that, over "overtime".
    var time: String?
    var progress: Double?
    /// Shows what pressing it does.
    var symbol: String?
    /// Has a Yes and a No to press instead.
    var isQuestion = false
}

/// A message that drops out of the menu bar item and goes back up by itself. It never takes
/// focus from what the person is doing, not even when it is pressed.
final class Bubble {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        /// Glass is pale and flat in a window without focus. AppKit asks this to decide, so
        /// the message gets the same background as the app's panel without taking focus.
        @objc func hasKeyAppearance() -> Bool { true }
    }

    private final class Content: NSHostingView<BubbleView> {
        /// The first click counts, although the window never has focus.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private static let stay: TimeInterval = 5

    private var panel: NSPanel?
    private var state: BubbleState?
    private var showing: Task<Void, Never>?
    private var leaving: Task<Void, Never>?

    /// The panel covers this spot, so while it is open the message waits. If that takes so
    /// long that it isn't true anymore, it is dropped, but a question is still asked.
    func show(
        _ message: @autoclosure @escaping () -> BubbleMessage,
        onPress: (() -> Void)? = nil, onIgnore: (() -> Void)? = nil
    ) {
        show(message, onAnswer: onPress.map { press in { _ in press() } }, onIgnore: onIgnore)
    }

    func ask(
        _ question: @autoclosure @escaping () -> String, about caption: String,
        yes: @escaping () -> Void, no: @escaping () -> Void, onIgnore: @escaping () -> Void
    ) {
        show({ BubbleMessage(caption: caption, text: question(), isQuestion: true) }, onAnswer: { $0 ? yes() : no() }, onIgnore: onIgnore)
    }

    /// The message is made when it appears, so times in it are right.
    private func show(_ message: @escaping () -> BubbleMessage, onAnswer: ((Bool) -> Void)?, onIgnore: (() -> Void)?) {
        showing?.cancel()
        panel?.orderOut(nil)
        showing = Task {
            let reached = Date()
            await leaving?.value
            guard !Task.isCancelled else { return }
            while MenuBarItem.isPanelOpen || MenuBarItem.window == nil {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            guard onAnswer != nil || reached.timeIntervalSinceNow > -30 else { return }
            let state = BubbleState()
            guard let panel = present(message(), state, onAnswer: onAnswer) else { return }
            // From the next moment on, so it is seen coming in.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            state.isShown = true
            if onAnswer == nil {
                try? await Task.sleep(for: .seconds(Self.stay))
            } else {
                await waitForAnswer(panel, state)
            }
            guard !Task.isCancelled else { return }
            onIgnore?()
            hide()
        }
    }

    func hide() {
        showing?.cancel()
        guard let panel, let state else { return }
        self.panel = nil
        self.state = nil
        state.isShown = false
        panel.ignoresMouseEvents = true
        leaving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            panel.orderOut(nil)
        }
    }

    /// Only the capsule takes clicks, not the empty space around it. Moving over it keeps
    /// it there, but a pointer that happens to be left in that spot does not.
    private func waitForAnswer(_ panel: NSPanel, _ state: BubbleState) async {
        var end = Date().addingTimeInterval(Self.stay)
        var pointer = NSEvent.mouseLocation
        while Date() < end, !Task.isCancelled {
            let room = BubbleView.room
            let frame = panel.frame
            let capsule = NSRect(
                x: frame.minX + room.leading, y: frame.minY + room.bottom,
                width: frame.width - room.leading - room.trailing, height: frame.height - room.top - room.bottom
            )
            let isHovered = capsule.contains(NSEvent.mouseLocation)
            let hasMoved = pointer != NSEvent.mouseLocation
            pointer = NSEvent.mouseLocation
            // SwiftUI measures from the top.
            state.pointer = isHovered ? CGPoint(x: pointer.x - frame.minX, y: frame.maxY - pointer.y) : nil
            panel.ignoresMouseEvents = !isHovered
            if isHovered, hasMoved { end = max(end, Date().addingTimeInterval(Self.stay)) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func present(_ message: BubbleMessage, _ state: BubbleState, onAnswer: ((Bool) -> Void)?) -> NSPanel? {
        guard let window = MenuBarItem.window, let screen = window.screen else { return nil }
        let content = Content(rootView: BubbleView(message: message, state: state) { [weak self] answer in
            self?.hide()
            onAnswer?(answer)
        })
        let size = content.fittingSize
        let x = min(max(window.frame.midX - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width)
        let panel = Panel(
            contentRect: NSRect(x: x, y: window.frame.minY - size.height, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.contentView = content
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        self.panel = panel
        self.state = state
        return panel
    }
}

@Observable
final class BubbleState {
    var isShown = false
    /// Where the pointer is on the capsule.
    var pointer: CGPoint?
}

struct BubbleView: View {
    let message: BubbleMessage
    let state: BubbleState
    var answer: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// To bounce, and for the glass to cast its shadow.
    static let room = EdgeInsets(top: 12, leading: 40, bottom: 50, trailing: 40)

    var body: some View {
        let isAway = !state.isShown && !reduceMotion
        capsule
            .scaleEffect(isAway ? 0.3 : 1, anchor: .top)
            .offset(y: isAway ? -80 : 0)
            .opacity(state.isShown ? 1 : 0)
            // Drops in and bounces once.
            .animation(
                state.isShown ? .spring(duration: 0.5, bounce: 0.38) : .smooth(duration: 0.3), value: state.isShown
            )
            .padding(Self.room)
    }

    @ViewBuilder private var capsule: some View {
        if message.symbol == nil {
            label
        } else {
            Button { answer(true) } label: { label.contentShape(.capsule) }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 1) {
                if let caption = message.caption {
                    Text(caption)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: 300, alignment: .leading)
                }
                Text(message.text)
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: 360, alignment: .leading)
            }
            if let time = message.time {
                VStack(spacing: 4) {
                    Text(time)
                        .font(.system(size: 17, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    if let progress = message.progress {
                        ProgressBar(value: progress)
                    } else {
                        Text("overtime")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
            }
            if let symbol = message.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(state.pointer == nil ? .secondary : .primary)
            }
            if message.isQuestion {
                HStack(spacing: 8) {
                    AnswerButton(title: "No", pointer: state.pointer) { answer(false) }
                    AnswerButton(title: "Yes", pointer: state.pointer) { answer(true) }
                }
            }
        }
        .fixedSize()
        .padding(.leading, 28)
        .padding(.trailing, message.isQuestion ? 16 : 28)
        .padding(.vertical, message.caption == nil ? 15 : 11)
        .glassEffect(.regular, in: PanelGlassCapsule())
    }
}

private struct AnswerButton: View {
    let title: String
    let pointer: CGPoint?
    let action: () -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 56, height: 34)
                .background(isHovered ? .tertiary : .quaternary, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }

    /// Hovering isn't reported to a window without focus.
    private var isHovered: Bool { pointer.map(frame.contains) ?? false }
}

/// Glass gets thinner and clearer the smaller its shape is. A point without any area, far
/// below the capsule, makes this one count as big as the panel, so both look the same.
private nonisolated struct PanelGlassCapsule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Capsule().path(in: rect)
        let point = CGPoint(x: rect.midX, y: rect.minY + 240)
        path.move(to: point)
        path.addLine(to: point)
        path.closeSubpath()
        return path
    }
}
