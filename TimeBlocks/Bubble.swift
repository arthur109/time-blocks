import SwiftUI

struct BubbleMessage {
    var caption: String?
    let text: String
    var detail: String?
    /// A task's time, read again whenever it changes.
    var timer: (() -> Timer)?
    /// Shows what pressing it does.
    var symbol: String?
    /// Has two answers to press instead.
    var answers: Answers?

    /// A task as in the list, instead of everything above. It works like there, too.
    var row: PillRow?

    /// After No, it shrinks to say that the task is paused before it leaves.
    var pausesOnNo = false

    /// Points at the menu bar item, and stays until it is pressed.
    var isExplanation = false

    struct Timer {
        let time: String
        /// Under the time. Without it, that is "overtime".
        let progress: Double?
        /// The room it takes, so the message keeps its size while the time runs.
        let width: CGFloat
    }

    struct Answers {
        var no: String? = "No"
        var yes = "Yes"
        var yesSymbol: String?
        /// Under the text rather than beside it.
        var isBelow = false
    }
}

/// A message that drops out of the menu bar item and goes back up by itself. What the
/// messages say is in Popups.
final class Bubble {
    private static let stay: TimeInterval = 5
    /// How long it says that the task is paused.
    private static let pausedStay: TimeInterval = 1.6

    /// That time is up, until someone is there.
    var missedAlert: MissedAlert?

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

    /// Nothing else is shown until the person closes it.
    func explain(_ text: String, detail: String, then: @escaping () -> Void) {
        let answers = BubbleMessage.Answers(no: nil, yes: "OK")
        show({ BubbleMessage(text: text, detail: detail, answers: answers, isExplanation: true) }, onAnswer: { _ in then() }, onIgnore: nil)
        isExplaining = true
    }

    private var isExplaining = false

    /// A question that stays until it is answered or there is nothing left to ask. Anything else
    /// comes up in its place, and then it is back.
    private struct Lasting {
        let message: () -> BubbleMessage
        let isOver: () -> Bool
        /// Nil when nothing was left to ask.
        let onEnd: (Bool?) -> Void
    }

    private var lasting: Lasting?
    /// That is what is up, if anything is.
    private var isLastingUp = false

    func keepAsking(_ message: @escaping () -> BubbleMessage, isOver: @escaping () -> Bool, onEnd: @escaping (Bool?) -> Void) {
        endLasting(nil)
        lasting = Lasting(message: message, isOver: isOver, onEnd: onEnd)
        if !isBusy { showLasting() }
    }

    private func endLasting(_ answer: Bool?) {
        let ended = lasting
        lasting = nil
        ended?.onEnd(answer)
    }

    private func showLasting() {
        guard let lasting else { return }
        if lasting.isOver() { return endLasting(nil) }
        show(lasting.message, onAnswer: { _ in }, onIgnore: nil, isLasting: true)
    }

    /// Showing something that leaves by itself, or waiting to.
    private(set) var isBusy = false
    /// What that is can be answered.
    private var isAsking = false
    private var waiting: Task<Void, Never>?

    /// Runs this once the question that is up is gone, if there is one. It is dropped like any
    /// message when that takes long.
    func afterQuestion(_ show: @escaping () -> Void) {
        waiting?.cancel()
        guard isBusy, isAsking else { return show() }
        waiting = Task {
            let since = Date()
            while isBusy, isAsking {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            if since.timeIntervalSinceNow > -Self.patience { show() }
        }
    }

    /// How long a message that only tells something stays true.
    private static let patience: TimeInterval = 30

    /// The message is made when it appears, so times in it are right.
    func show(_ message: @escaping () -> BubbleMessage, onAnswer: ((Bool) -> Void)?, onIgnore: (() -> Void)?) {
        show(message, onAnswer: onAnswer, onIgnore: onIgnore, isLasting: false)
    }

    private func show(
        _ message: @escaping () -> BubbleMessage, onAnswer: ((Bool) -> Void)?, onIgnore: (() -> Void)?, isLasting: Bool
    ) {
        guard !isExplaining else { return onIgnore?() ?? () }
        showing?.cancel()
        panel?.orderOut(nil)
        isBusy = !isLasting
        isAsking = onAnswer != nil
        isLastingUp = isLasting
        showing = Task {
            defer {
                if !Task.isCancelled {
                    isBusy = false
                    // It was dropped before it came up.
                    if !isLasting { showLasting() }
                }
            }
            let reached = Date()
            await leaving?.value
            guard !Task.isCancelled else { return }
            while MenuBarItem.isPanelOpen || MenuBarItem.window == nil {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            if isLasting, lasting?.isOver() != false { return endLasting(nil) }
            guard onAnswer != nil || reached.timeIntervalSinceNow > -Self.patience else { return }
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
                await waitForAnswer(
                    panel, state, until: message.isExplanation || isLasting ? .distantFuture : Date() + Self.stay,
                    isOver: { isLasting && self.lasting?.isOver() == true }
                )
            }
            guard !Task.isCancelled else { return }
            onIgnore?()
            if isLasting { endLasting(nil) }
            leave()
        }
    }

    /// Takes back what no longer makes sense. A question that stays knows that by itself.
    func hide() {
        if !isLastingUp { leave() }
    }

    private func leave() {
        guard !isExplaining else { return }
        showing?.cancel()
        isBusy = false
        isLastingUp = false
        defer { showLasting() }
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

    private func showPaused() {
        guard let panel, let state else { return }
        showing?.cancel()
        panel.ignoresMouseEvents = true
        state.isPaused = true
        showing = Task {
            try? await Task.sleep(for: .seconds(Self.pausedStay))
            if !Task.isCancelled { leave() }
        }
    }

    /// Only the capsule takes clicks, not the empty space around it. Moving over it keeps
    /// it there, but a pointer that happens to be left in that spot does not.
    private func waitForAnswer(
        _ panel: NSPanel, _ state: BubbleState, until end: Date, isOver: () -> Bool
    ) async {
        var end = end
        var pointer = NSEvent.mouseLocation
        var screen = MenuBarItem.window?.screen?.frame
        while Date() < end, !state.isDone, !isOver(), !Task.isCancelled {
            // The displays may change while it stays.
            if let now = MenuBarItem.window?.screen?.frame, now != screen {
                screen = now
                place(panel, state)
            }
            let room = BubbleView.room
            let frame = panel.frame
            let capsule = NSRect(
                x: frame.minX + room.leading, y: frame.minY + room.bottom,
                width: frame.width - room.leading - room.trailing, height: frame.height - room.top - room.bottom
            )
            // Nobody can see it behind the panel, so it comes back after that.
            let isCovered = MenuBarItem.isPanelOpen && !isExplaining
            if state.isShown == isCovered { state.isShown = !isCovered }
            if isCovered { end = max(end, Date().addingTimeInterval(Self.stay)) }
            let isHovered = !isCovered && capsule.contains(NSEvent.mouseLocation)
            let hasMoved = pointer != NSEvent.mouseLocation
            pointer = NSEvent.mouseLocation
            // SwiftUI measures from the top.
            let spot = isHovered ? CGPoint(x: pointer.x - frame.minX, y: frame.maxY - pointer.y) : nil
            if state.pointer != spot { state.pointer = spot }
            if panel.ignoresMouseEvents == isHovered { panel.ignoresMouseEvents = !isHovered }
            if isHovered, hasMoved { end = max(end, Date().addingTimeInterval(Self.stay)) }
            if let usedAt = state.usedAt { end = max(end, usedAt.addingTimeInterval(Self.stay)) }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func present(_ message: BubbleMessage, _ state: BubbleState, onAnswer: ((Bool) -> Void)?) -> NSPanel? {
        guard MenuBarItem.window?.screen != nil else { return nil }
        let panel = FloatingPanel(level: .statusBar, content: BubbleView(message: message, state: state) { [weak self] answer in
            self?.isExplaining = false
            // Or it would come back.
            if self?.isLastingUp == true { self?.endLasting(answer) }
            if message.pausesOnNo, !answer { self?.showPaused() } else { self?.leave() }
            onAnswer?(answer)
        })
        state.hasArrow = message.isExplanation
        place(panel, state)
        panel.orderFrontRegardless()
        self.panel = panel
        self.state = state
        return panel
    }

    private func place(_ panel: NSPanel, _ state: BubbleState) {
        guard let window = MenuBarItem.window, let screen = window.screen else { return }
        let size = panel.frame.size
        let x = min(max(window.frame.midX - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width)
        state.arrow = state.hasArrow ? window.frame.midX - x - size.width / 2 : nil
        panel.setFrameOrigin(NSPoint(x: x, y: window.frame.minY - size.height))
    }
}

@Observable
final class BubbleState {
    var isShown = false
    var isPaused = false
    /// When something on it was last pressed that doesn't close it.
    var usedAt: Date?
    /// Nothing is left to do here, so it leaves.
    var isDone = false
    var hasArrow = false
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Not before the question is nearly gone, which would stick out.
            .animation(.smooth(duration: 0.4).delay(0.08), value: state.isPaused)
    }

    @ViewBuilder private var capsule: some View {
        if message.symbol == nil {
            label
        } else {
            Button { answer(true) } label: { label.contentShape(.capsule) }.buttonStyle(.plain)
        }
    }

    /// The glass stays the same one and shrinks around what is left.
    private var label: some View {
        content
            .opacity(state.isPaused ? 0 : 1)
            .animation(.smooth(duration: 0.12), value: state.isPaused)
            .overlay(alignment: .top) {
                if message.pausesOnNo {
                    HStack(spacing: 7) {
                        Image(systemName: "pause.fill").font(.system(size: 13))
                        Text("Paused").font(.system(size: 15, weight: .semibold))
                    }
                    .fixedSize()
                    .frame(width: PanelGlass.small.width, height: PanelGlass.small.height)
                    .opacity(state.isPaused ? 1 : 0)
                    .animation(.smooth(duration: 0.2).delay(0.2), value: state.isPaused)
                    .accessibilityHidden(!state.isPaused)
                }
            }
            .glassEffect(.regular, in: PanelGlass(
                cornerRadius: cornerRadius, arrow: state.arrow.map(PanelGlass.Arrow.top), shrinking: state.isPaused ? 1 : 0
            ))
    }

    private var cornerRadius: CGFloat? {
        if message.row != nil { return PillRow.cornerRadius }
        return message.answers?.isBelow == true ? AnswerButton.height / 2 + Self.belowInset : nil
    }

    @ViewBuilder private var content: some View {
        if let row = message.row { row.environment(state) } else { text }
    }

    private var text: some View {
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
                        .frame(maxWidth: Self.nameWidth, alignment: .leading)
                }
                Text(message.text)
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: Self.nameWidth, alignment: .leading)
                if let detail = message.detail {
                    Text(detail)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            // In line with the text inside the buttons, and clear of the round corners.
            .padding(.leading, isBelow ? AnswerButton.padding : 0)
            if let timer = message.timer?() {
                // At the end, as in the list.
                VStack(alignment: .trailing, spacing: 4) {
                    Text(timer.time)
                        .font(.system(size: Self.timeSize, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(countsDown: timer.progress != nil))
                        .animation(.quick, value: timer.time)
                        .frame(width: timer.width, alignment: .trailing)
                    if let progress = timer.progress {
                        let blank = RowSize.blank(around: timer.time, in: timer.width, size: Self.timeSize, weight: .medium)
                        ProgressBar(value: progress)
                            .padding(.leading, blank.leading)
                            .padding(.trailing, blank.trailing)
                            .frame(width: timer.width)
                    } else {
                        Text("overtime")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
                // There is empty space above the digits, but none below the bar.
                .offset(y: timer.progress == nil ? -1 : -2.5)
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
    }

    static let timeSize: CGFloat = 17
    /// Longer names are cut off.
    private static let nameWidth: CGFloat = 360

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
