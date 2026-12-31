import SwiftUI

struct BubbleMessage {
    var caption: String?
    let text: String
    var detail: String?
    /// A task's time, over its progress or, without that, over "overtime".
    var time: String?
    var progress: Double?
    /// Shows what pressing it does.
    var symbol: String?
    /// Has two answers to press instead.
    var answers: Answers?

    /// Points at the menu bar item, and stays until it is pressed.
    var isExplanation = false

    struct Answers {
        var no: String? = "No"
        var yes = "Yes"
        var yesSymbol: String?
        /// Under the text rather than beside it.
        var isBelow = false
    }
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
        show({ BubbleMessage(caption: caption, text: question(), answers: .init()) }, onAnswer: { $0 ? yes() : no() }, onIgnore: onIgnore)
    }

    func askForPlan(add: @escaping () -> Void) {
        let answers = BubbleMessage.Answers(no: "Nothing", yes: "Add something", yesSymbol: "plus", isBelow: true)
        show({ BubbleMessage(text: "What’s the plan for today?", answers: answers) }, onAnswer: { if $0 { add() } }, onIgnore: nil)
    }

    /// Nothing else is shown until the person closes it.
    func explain(_ text: String, detail: String, then: @escaping () -> Void) {
        let answers = BubbleMessage.Answers(no: nil, yes: "OK")
        show({ BubbleMessage(text: text, detail: detail, answers: answers, isExplanation: true) }, onAnswer: { _ in then() }, onIgnore: nil)
        isExplaining = true
    }

    private var isExplaining = false

    /// Showing something, or waiting to.
    private(set) var isBusy = false
    /// How many there have been, to tell whether another one took over.
    private(set) var count = 0

    /// The message is made when it appears, so times in it are right.
    private func show(_ message: @escaping () -> BubbleMessage, onAnswer: ((Bool) -> Void)?, onIgnore: (() -> Void)?) {
        guard !isExplaining else { return onIgnore?() ?? () }
        showing?.cancel()
        panel?.orderOut(nil)
        isBusy = true
        count += 1
        showing = Task {
            defer { if !Task.isCancelled { isBusy = false } }
            let reached = Date()
            await leaving?.value
            guard !Task.isCancelled else { return }
            while MenuBarItem.isPanelOpen || MenuBarItem.window == nil {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            guard onAnswer != nil || reached.timeIntervalSinceNow > -30 else { return }
            let state = BubbleState()
            let message = message()
            guard let panel = present(message, state, onAnswer: onAnswer) else { return }
            // From the next moment on, so it is seen coming in.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            state.isShown = true
            if onAnswer == nil {
                try? await Task.sleep(for: .seconds(Self.stay))
            } else {
                await waitForAnswer(panel, state, until: message.isExplanation ? .distantFuture : Date() + Self.stay)
            }
            guard !Task.isCancelled else { return }
            onIgnore?()
            hide()
        }
    }

    func hide() {
        guard !isExplaining else { return }
        showing?.cancel()
        isBusy = false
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
    private func waitForAnswer(_ panel: NSPanel, _ state: BubbleState, until end: Date) async {
        var end = end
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
            self?.isExplaining = false
            self?.hide()
            onAnswer?(answer)
        })
        let size = content.fittingSize
        let x = min(max(window.frame.midX - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width)
        state.arrow = message.isExplanation ? window.frame.midX - x - size.width / 2 : nil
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
    /// Where an arrow points at the menu bar item, from the middle.
    var arrow: CGFloat?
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
        let isBelow = message.answers?.isBelow == true
        let hasSmallLine = message.caption != nil || message.detail != nil
        let layout = isBelow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 20))
        return layout {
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
                if let detail = message.detail {
                    Text(detail)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            // In line with the text inside the buttons, and clear of the round corners.
            .padding(.leading, isBelow ? AnswerButton.padding : 0)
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
            if let answers = message.answers {
                HStack(spacing: 8) {
                    // Beside the text, Yes is at the end, as in any dialog. Below it, reading starts at the left.
                    if let no = answers.no, !isBelow {
                        AnswerButton(title: no, pointer: state.pointer) { answer(false) }
                    }
                    AnswerButton(title: answers.yes, symbol: answers.yesSymbol, pointer: state.pointer) { answer(true) }
                    if let no = answers.no, isBelow {
                        AnswerButton(title: no, pointer: state.pointer) { answer(false) }
                    }
                }
            }
        }
        .fixedSize()
        .padding(.leading, isBelow ? Self.belowInset : 28)
        .padding(.trailing, isBelow ? Self.belowInset : message.answers != nil ? 16 : 28)
        .padding(.top, isBelow ? 18 : hasSmallLine ? 11 : 15)
        .padding(.bottom, isBelow ? Self.belowInset : hasSmallLine ? 11 : 15)
        .glassEffect(.regular, in: PanelGlass(
            cornerRadius: isBelow ? AnswerButton.height / 2 + Self.belowInset : nil, arrow: state.arrow
        ))
    }

    /// The same around the buttons on three sides, so their round ends follow the corners.
    private static let belowInset: CGFloat = 14
}

private struct AnswerButton: View {
    static let height: CGFloat = 34
    static let padding: CGFloat = 16

    let title: String
    var symbol: String?
    let pointer: CGPoint?
    let action: () -> Void
    @State private var frame = CGRect.zero

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, Self.padding)
            .frame(minWidth: 56, minHeight: Self.height, maxHeight: Self.height)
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
/// below the shape, makes this one count as big as the panel, so both look the same.
private nonisolated struct PanelGlass: Shape {
    /// Nil for a capsule.
    let cornerRadius: CGFloat?
    /// Where an arrow points up, from the middle.
    var arrow: CGFloat?

    func path(in rect: CGRect) -> Path {
        var path = cornerRadius.map { RoundedRectangle(cornerRadius: $0).path(in: rect) } ?? Capsule().path(in: rect)
        if let arrow { path = path.union(Self.arrow(at: CGPoint(x: rect.midX + arrow, y: rect.minY))) }
        let point = CGPoint(x: rect.midX, y: rect.minY + 240)
        path.move(to: point)
        path.addLine(to: point)
        path.closeSubpath()
        return path
    }

    /// Flows out of the edge and has a round tip, as on a popover.
    private static func arrow(at base: CGPoint) -> Path {
        let half: CGFloat = 13, height: CGFloat = 8
        return Path { path in
            path.move(to: CGPoint(x: base.x - half, y: base.y + 1))
            path.addLine(to: CGPoint(x: base.x - half, y: base.y))
            path.addCurve(
                to: CGPoint(x: base.x, y: base.y - height),
                control1: CGPoint(x: base.x - half * 0.45, y: base.y), control2: CGPoint(x: base.x - half * 0.35, y: base.y - height)
            )
            path.addCurve(
                to: CGPoint(x: base.x + half, y: base.y),
                control1: CGPoint(x: base.x + half * 0.35, y: base.y - height), control2: CGPoint(x: base.x + half * 0.45, y: base.y)
            )
            path.addLine(to: CGPoint(x: base.x + half, y: base.y + 1))
            path.closeSubpath()
        }
    }
}
