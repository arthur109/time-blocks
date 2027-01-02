import SwiftUI

/// Today's tasks, then Tomorrow's. Rows are placed by hand so they can be dragged
/// anywhere, across the Tomorrow heading too, with the others moving out of the way.
struct TaskList: View {
    private enum Entry: Hashable {
        case task(UUID)
        case tomorrow
    }

    private struct Drag {
        var id: UUID
        var entries: [Entry]
        var top: CGFloat
        /// Where in the row it was picked up.
        let grip: CGFloat
    }

    @Environment(TaskStore.self) private var store
    @Environment(PanelRequest.self) private var request
    @Environment(PhoneOffer.self) private var phoneOffer
    @Binding var isDragging: Bool
    let width: CGFloat
    /// Tells someone new what to do next.
    let hint: String?
    /// Shows how to start a task without having to find it by hovering.
    let showsPlay: Bool
    let add: () -> Void
    let edit: (TaskItem) -> Void
    let showHistory: () -> Void
    let showPhone: () -> Void
    let isFeedbackSent: Bool
    let showFeedback: () -> Void
    @State private var hovered: UUID?
    @State private var drag: Drag?
    /// The task that was running when the list came up. It is shown first until the list
    /// comes up again, so nothing moves on starting or pausing. Its own place stays saved.
    @State private var first: UUID?
    /// The task whose checkbox has the tip about completing.
    @State private var tip: UUID?
    @State private var completing = Completing()

    private static let tipKey = "hasSeenCompleteTip"
    private static let headingHeight: CGFloat = 40
    private static let doneHeight: CGFloat = 72
    private static let barGap: CGFloat = 6
    private static let dividerHeight: CGFloat = 1

    static func size(in store: TaskStore, isDragging: Bool, hint: String?) -> CGSize {
        let tasks = store.today + store.tomorrow
        let width = RowSize.panelWidth(for: tasks.map { ($0.title, TaskRow.trailingWidth(of: $0, in: store)) })
        let height = tasks.reduce(0) { $0 + TaskRow.height(of: $1, in: store, panelWidth: width) }
            + (store.isDoneForToday ? doneHeight : 0)
            + (hint != nil ? RowSize.height : 0)
            + (isDragging || !store.tomorrow.isEmpty ? headingHeight : 0)
            + barGap + dividerHeight + IconButton.barHeight
        return CGSize(width: width, height: height)
    }

    /// The Tomorrow heading only shows when it has tasks, or as a place to drag to.
    private var showsTomorrow: Bool { drag != nil || !store.tomorrow.isEmpty }

    private var today: [UUID] {
        let ids = store.today.map(\.id)
        guard let first, ids.contains(first) else { return ids }
        return [first] + ids.filter { $0 != first }
    }

    private var entries: [Entry] {
        drag?.entries
            ?? today.map(Entry.task) + [.tomorrow] + store.tomorrow.map { .task($0.id) }
    }

    private func height(of entry: Entry) -> CGFloat {
        switch entry {
        case .task(let id):
            (store.today + store.tomorrow).first { $0.id == id }
                .map { TaskRow.height(of: $0, in: store, panelWidth: width) } ?? RowSize.height
        case .tomorrow: showsTomorrow ? Self.headingHeight : 0
        }
    }

    /// "Done for today" takes the place of today's tasks. It keeps its space during a drag,
    /// so nothing jumps under the pointer.
    private var firstRowTop: CGFloat { store.isDoneForToday ? Self.doneHeight : 0 }

    private func top(of entry: Entry, in entries: [Entry]) -> CGFloat {
        entries.prefix { $0 != entry }.reduce(firstRowTop) { $0 + height(of: $1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    rows
                    if let hint {
                        Text(hint)
                            .font(.system(size: RowSize.text))
                            // Or it would look like a task.
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: RowSize.height)
                            // The next one comes in once this one is gone.
                            .id(hint)
                            .transition(.asymmetric(
                                insertion: .opacity.animation(.smooth(duration: 0.4).delay(0.35)),
                                removal: .opacity.animation(.smooth(duration: 0.3))
                            ))
                    }
                }
                .padding(.horizontal, PanelView.inset)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, Self.barGap)

            Divider().frame(height: Self.dividerHeight)

            HStack {
                IconButton(title: "Add task", symbol: "plus", size: 15, edge: .leading, action: add)
                Spacer()
                MoreMenu(hasTasks: !store.isEmpty, showHistory: showHistory).equatable()
            }
            .overlay {
                if hint != nil {
                    // Only what to do next.
                } else if phoneOffer.isShown {
                    PhoneOfferButton(isPanelOpen: phoneOffer.isPanelOpen, action: showPhone)
                } else {
                    FeedbackButton(isJustSent: isFeedbackSent, action: showFeedback)
                }
            }
            .padding(.horizontal, 10 + PanelView.inset)
            .frame(height: IconButton.barHeight)
        }
        .onAppear(perform: putRunningFirst)
        .onAppear(perform: showTip)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification), perform: panelChanged)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification), perform: panelChanged)
    }

    /// Once as the panel closes, so it is right from the first moment it opens, and once as
    /// it opens, in case the timer stopped in between.
    private func panelChanged(_ notification: Notification) {
        guard (notification.object as? NSWindow)?.level == .popUpMenu, drag == nil else { return }
        putRunningFirst()
        if notification.name == NSWindow.didBecomeKeyNotification { showTip() } else { tip = nil }
    }

    /// Once ever, the first time the panel is opened with a task that is almost done.
    private func showTip() {
        guard tip == nil, hint == nil, MenuBarItem.isPanelOpen else { return }
        guard let id = request.tipFor ?? dueTip else { return }
        if request.tipFor == nil { UserDefaults.standard.set(true, forKey: Self.tipKey) }
        request.tipFor = nil
        Task {
            // Once the panel has come down.
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation(.quick) { tip = id }
        }
    }

    private var dueTip: UUID? {
        UserDefaults.standard.bool(forKey: Self.tipKey) ? nil : store.almostDone?.id
    }

    private func closeTip() {
        withAnimation(.quick) { tip = nil }
    }

    private func putRunningFirst() {
        first = store.active.flatMap { store.isRunning($0) ? $0.id : nil }
    }

    private var rows: some View {
        let entries = entries
        return ZStack(alignment: .top) {
            if store.isDoneForToday {
                VStack(spacing: 4) {
                    Text("Done for today")
                        .font(.system(size: 13, weight: .semibold))
                    Button("View history", action: showHistory)
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.doneHeight)
                .opacity(entries.first == .tomorrow ? 1 : 0)
                .transition(.opacity)
            }

            if showsTomorrow {
                TomorrowHeading(showsLine: drag != nil)
                    .padding(.leading, 10)
                    // To the edge of the panel, like the line above the buttons.
                    .padding(.trailing, -PanelView.inset)
                    .padding(.bottom, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Self.headingHeight, alignment: .bottom)
                    .offset(y: top(of: .tomorrow, in: entries))
                    .transition(.opacity)
            }

            ForEach(store.today + store.tomorrow) { task in
                let isDragged = drag?.id == task.id
                TaskRow(
                    task: task,
                    isHighlighted: isDragged || (drag == nil && hovered == task.id),
                    showsPlay: showsPlay && drag == nil,
                    isCompleting: completing.contains(task),
                    showsTip: tip == task.id,
                    closeTip: closeTip,
                    panelWidth: width,
                    complete: { completing.toggle(task, in: store) }
                )
                    .rowHighlight(isDragged || (drag == nil && hovered == task.id))
                    .rowHover(task.id, hovered: $hovered)
                    .gesture(pressing(task))
                    .contextMenu {
                        TaskMenu(task: task, canReset: store.progress(of: task) > 0, store: store).equatable()
                    }
                    .accessibilityAction(named: "Edit") { edit(task) }
                    .offset(y: isDragged ? drag!.top : top(of: .task(task.id), in: entries))
                    .zIndex(isDragged ? 1 : 0)
                    .transition(.opacity)
            }
        }
        .frame(height: entries.reduce(firstRowTop) { $0 + height(of: $1) }, alignment: .top)
        .coordinateSpace(.named("rows"))
    }

    /// Clicking edits and dragging moves. One gesture does both, because separate tap and
    /// drag gestures compete and drop clicks.
    private func pressing(_ task: TaskItem) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("rows"))
            .onChanged { value in
                guard drag != nil || abs(value.translation.height) > 4 else { return }
                let entry = Entry.task(task.id)
                var current = drag ?? Drag(
                    id: task.id, entries: entries, top: 0,
                    grip: value.startLocation.y - top(of: entry, in: entries)
                )
                current.top = value.location.y - current.grip
                if drag == nil {
                    withAnimation(.quick) { isDragging = true }
                }
                drag = current

                // A row makes way once the edge moving toward it passes its middle. In the list
                // without the dragged row, that is its top edge in both directions. Going back
                // takes a little more, so a row doesn't flicker when held right there.
                let place = current.entries.firstIndex(of: entry)!
                var reordered = current.entries.filter { $0 != entry }
                var y = firstRowTop
                var index = 0
                while index < reordered.count {
                    let height = height(of: reordered[index])
                    guard current.top > y + height / 2 + (index < place ? -3 : 3) else { break }
                    y += height
                    index += 1
                }
                reordered.insert(entry, at: index)
                if reordered != current.entries {
                    withAnimation(.quick) { drag?.entries = reordered }
                }
            }
            .onEnded { _ in
                guard let drag else {
                    if !NSApp.isRepeatClick { edit(task) }
                    return
                }
                let ids = drag.entries.split(separator: .tomorrow, omittingEmptySubsequences: false).map {
                    $0.compactMap { if case .task(let id) = $0 { id } else { nil } }
                }
                withAnimation(.quick) {
                    if drag.id == first {
                        self.first = nil
                        store.arrange(today: ids[0], tomorrow: ids[1])
                    } else {
                        store.arrange(today: ids[0], tomorrow: ids[1], keeping: first)
                    }
                    self.drag = nil
                    isDragging = false
                }
            }
    }
}

/// A row of the list on its own, for a popup: larger, and as wide as its name needs.
struct PillRow: View {
    static let scale: CGFloat = 1.5
    /// Round ends with a name on one line, and the same corners with more.
    static let cornerRadius = RowSize.height * scale / 2

    let task: TaskItem
    let store: TaskStore
    let edit: (TaskItem) -> Void
    private let panelWidth: CGFloat
    private let height: CGFloat
    @Environment(BubbleState.self) private var state
    @State private var completing = Completing()

    init(task: TaskItem, store: TaskStore, edit: @escaping (TaskItem) -> Void) {
        self.task = task
        self.store = store
        self.edit = edit
        // Measured once, as the popup keeps its size.
        panelWidth = RowSize.panelWidth(for: [(task.title, TaskRow.trailingWidth(of: task, in: store))], atLeast: 0)
        height = TaskRow.height(of: task, in: store, panelWidth: panelWidth)
    }

    var body: some View {
        let task = store.current(task)
        let isThere = (store.today + store.tomorrow).contains { $0.id == task.id }
        let width = panelWidth - 2 * PanelView.inset
        TaskRow(
            task: task,
            isHighlighted: state.pointer != nil,
            showsPlay: false,
            // Keeps its check while it leaves.
            isCompleting: completing.contains(task) || task.completedAt != nil,
            showsTip: false,
            closeTip: {},
            panelWidth: panelWidth,
            pointer: state.pointer,
            scale: Self.scale,
            complete: {
                state.usedAt = Date()
                completing.toggle(task, in: store)
            }
        )
        .onTapGesture {
            state.isDone = true
            edit(task)
        }
        .contextMenu {
            TaskMenu(task: task, canReset: store.progress(of: task) > 0, store: store).equatable()
        }
        .accessibilityAction(named: "Edit") { edit(task) }
        .environment(store)
        .frame(width: width * Self.scale, height: height * Self.scale)
        .onChange(of: store.isRunning(task)) { state.usedAt = Date() }
        .onChange(of: isThere) { if !isThere { state.isDone = true } }
    }
}

/// While dragging, an arrow and a line make clear that everything below is for tomorrow.
private struct TomorrowHeading: View {
    let showsLine: Bool

    private static let size: CGFloat = 11
    private nonisolated static let middle = NSFont.systemFont(ofSize: 11, weight: .semibold).capHeight / 2

    var body: some View {
        // The arrow and the line are level with the middle of the capital.
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Tomorrow")
                .font(.system(size: Self.size, weight: .semibold))
            Group {
                Image(systemName: "arrow.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.middle }
                    .padding(.leading, 4)
                Rectangle()
                    .fill(.separator)
                    .frame(height: 1)
                    .alignmentGuide(.firstTextBaseline) { $0.height / 2 + Self.middle }
                    .padding(.leading, 7)
            }
            .opacity(showsLine ? 1 : 0)
            .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .animation(.quick, value: showsLine)
    }
}

/// A task and its time. Once the task is started, that is the time left, then in overtime
/// all the time spent. Hovering slides the name over for the checkbox, and turns the time
/// into a button: blue to start the task, clear to pause it. The started task keeps its
/// symbol, and shows its progress under the time, as in the menu bar.
struct TaskRow: View {
    @Environment(TaskStore.self) private var store
    let task: TaskItem
    let isHighlighted: Bool
    let showsPlay: Bool
    let isCompleting: Bool
    let showsTip: Bool
    let closeTip: () -> Void
    let panelWidth: CGFloat
    /// Where the pointer is, for a window without focus, which isn't told about hovering.
    var pointer: CGPoint?
    /// Everything is drawn this much larger. Scaling the finished row would make it soft.
    var scale: CGFloat = 1
    let complete: () -> Void
    @State private var isHoveringPill = false
    @State private var pillFrame = CGRect.zero

    private var isOnPill: Bool { isHoveringPill || pointer.map(pillFrame.contains) == true }

    private var isActive: Bool { store.active?.id == task.id }
    private var isOvertime: Bool { store.remaining(of: task) < 0 }
    private var showsBar: Bool { isActive && !isOvertime && !isCompleting }
    private var pillHeight: CGFloat { (isOvertime ? Self.tallPillHeight : Self.pillHeight) * scale }
    private var isPill: Bool { (isHighlighted || (showsPlay && !store.isRunning(task))) && !isCompleting }

    var body: some View {
        let showsCheckbox = isHighlighted || isCompleting || showsTip

        Row(
            title: task.title,
            titleStyle: isCompleting ? .secondary : .primary,
            showsMark: showsCheckbox,
            trailingWidth: Self.trailingWidth(of: task, in: store),
            panelWidth: panelWidth,
            scale: scale
        ) {
            Checkbox(isChecked: isCompleting, scale: scale, action: complete)
                .scaleEffect(showsCheckbox ? 1 : 0.5)
                .opacity(showsCheckbox ? 1 : 0)
                .allowsHitTesting(showsCheckbox)
                .tip("Done? Check it off here.", isShown: showsTip, close: closeTip)
        } trailing: {
            timeButton
        }
        .animation(.quick, value: showsCheckbox)
    }

    private var timeButton: some View {
        let running = store.isRunning(task)
        let showsSymbol = !isCompleting && (isActive || isHighlighted || showsPlay)
        return Button {
            guard !NSApp.isRepeatClick else { return }
            withAnimation(.quick) {
                running ? store.pause() : store.start(task)
            }
        } label: {
            HStack(spacing: 0) {
                time
                Image(systemName: running ? "pause.fill" : "play.fill")
                    .font(.system(size: 10 * scale, weight: .medium))
                    .staysItself(value: isHighlighted)
                    .frame(width: showsSymbol ? Self.symbolWidth * scale : 0, alignment: .trailing)
                    .opacity(showsSymbol ? 1 : 0)
            }
            // Makes room for the bar along the bottom of the pill.
            .offset(y: isPill && showsBar ? -scale : 0)
            .padding(.leading, isPill ? Self.pillPadding * scale : 0)
            .padding(.trailing, isPill ? pillTrailing : 0)
            .frame(height: isPill ? pillHeight : RowSize.line * scale)
            .overlay(alignment: .bottomLeading) {
                if showsBar {
                    let time = timeWidth
                    let blank = RowSize.blank(around: store.timeText(of: task), in: time, size: RowSize.text * scale)
                    StretchingBar(
                        value: store.progress(of: task), isHighlighted: isHighlighted,
                        width: isPill
                            ? time + (Self.symbolWidth + Self.pillPadding) * scale + pillTrailing
                            : time - blank.leading - blank.trailing,
                        hiddenEnd: isPill ? Self.hiddenEnd * scale : 0,
                        height: ProgressBar.height * scale
                    )
                        .offset(x: isPill ? 0 : blank.leading, y: isPill ? 0 : ProgressBar.height * scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .clipShape(PillClip(isPill: isPill))
                        .transition(.opacity)
                }
            }
            .background {
                if isPill {
                    Color.clear
                        .glassEffect(.regular.tint(running ? nil : .action), in: .capsule)
                        .brightness(isOnPill ? 0.03 : 0)
                        .transition(.opacity)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // As in a menu, everything on the highlighted row stands out.
        .foregroundStyle(isPill && !running ? AnyShapeStyle(.white) : isHighlighted ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
        .onHover { isHoveringPill = $0 }
        .onGeometryChange(for: CGRect.self) { [pointer] in pointer == nil ? .zero : $0.frame(in: .global) } action: { pillFrame = $0 }
        .allowsHitTesting(showsSymbol)
        // The same space around the pill on three sides.
        .padding(.trailing, isPill ? -Self.overhang(of: pillHeight / scale) * scale : 0)
        .opacity(isCompleting ? 0 : 1)
        .accessibilityLabel(running ? "Pause" : "Start")
        .animation(.quick, value: isPill)
        .animation(.quick, value: showsSymbol)
    }

    /// The point of the symbol leaves some space of its own. A taller pill reaches further,
    /// which keeps the symbols in line.
    private var pillTrailing: CGFloat {
        (Self.pillPadding - 1 + Self.overhang(of: pillHeight / scale) - Self.overhang(of: Self.pillHeight)) * scale
    }

    private var timeWidth: CGFloat { Self.timeWidth(of: task, in: store, scale: scale) }

    private var time: some View {
        let left = store.remaining(of: task)
        return Text(store.timeText(of: task))
            .contentTransition(.numericText(countsDown: left >= 0))
            .animation(.quick, value: left)
            .staysItself(value: isHighlighted)
            .frame(width: timeWidth, alignment: .trailing)
            // Two lines of text sit higher than a line over a bar.
            .offset(y: isOvertime ? (isPill ? -5.25 : -5) * scale : 0)
            .overlay(alignment: .bottomTrailing) {
                if isOvertime {
                    Text("overtime")
                        .font(.system(size: Self.overtimeSize * scale))
                        .fixedSize()
                        .staysItself(value: isHighlighted)
                        // Closer in the pill, for even space above and below.
                        .offset(y: (isPill ? 2.5 : 6) * scale)
                        .transition(.opacity)
                }
            }
    }

    private static let symbolWidth: CGFloat = 13.5
    private static let overtimeSize: CGFloat = 9
    private static let pillHeight: CGFloat = 22
    private static let pillPadding: CGFloat = 10
    /// What the round end of the pill takes off the bar, halfway up the bar.
    private static let hiddenEnd: CGFloat = 5.5
    /// With "overtime" under the time.
    private static let tallPillHeight: CGFloat = 28

    /// How far a pill reaches into the row's margin, to have the same space on three sides.
    private static func overhang(of pillHeight: CGFloat) -> CGFloat { 10 - (RowSize.height - pillHeight) / 2 }

    private static func timeWidth(of task: TaskItem, in store: TaskStore, scale: CGFloat = 1) -> CGFloat {
        let width = RowSize.width(of: store.timeText(of: task), size: RowSize.text * scale)
        return store.remaining(of: task) < 0
            ? max(width, RowSize.width(of: "overtime", size: overtimeSize * scale)) : width
    }

    /// Room for the pill, and for the time with and without seconds, so that hovering, starting
    /// and pausing don't change the panel's width.
    static func trailingWidth(of task: TaskItem, in store: TaskStore) -> CGFloat {
        let clock = RowSize.width(of: DurationText.clock(seconds: task.minutes * 60))
        let minutes = RowSize.width(of: DurationText.string(minutes: task.minutes > 60 ? task.minutes / 60 * 60 + 59 : task.minutes))
        return max(timeWidth(of: task, in: store), clock, minutes) + symbolWidth + 2 * pillPadding - overhang(of: pillHeight)
    }

    static func height(of task: TaskItem, in store: TaskStore, panelWidth: CGFloat) -> CGFloat {
        RowSize.height(of: task.title, trailingWidth: trailingWidth(of: task, in: store), panelWidth: panelWidth)
    }
}

/// Keeps the bar within the round ends of the pill, or leaves it alone. In between, it
/// closes in as the pill forms, so the bar is never cut off on its way.
private nonisolated struct PillClip: Shape {
    var animatableData: CGFloat

    init(isPill: Bool) { animatableData = isPill ? 1 : 0 }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: -6 * (1 - animatableData), dy: -6 * (1 - animatableData))
        return Path(roundedRect: rect, cornerRadius: rect.height / 2 * animatableData)
    }
}

/// The bar at a width that stretches, which it doesn't do by itself when it keeps its color.
private struct StretchingBar: View, Animatable {
    let value: Double
    let isHighlighted: Bool
    var width: CGFloat
    var hiddenEnd: CGFloat
    let height: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, hiddenEnd) }
        set { (width, hiddenEnd) = (newValue.first, newValue.second) }
    }

    var body: some View {
        ProgressBar(value: value, hiddenEnd: hiddenEnd, height: height).staysItself(value: isHighlighted).frame(width: width)
    }
}

private extension View {
    /// Takes on its new color at once and only slides to its new place. macOS would otherwise
    /// fade out the old text or symbol and bring in the new one, although only the color differs.
    func staysItself(value: Bool) -> some View {
        transaction(value: value) { $0.animation = nil }.geometryGroup()
    }
}

/// A menu that changes while it is open closes its submenus and forgets what is highlighted,
/// so this one ignores the running clock.
struct TaskMenu: View, Equatable {
    let task: TaskItem
    let canReset: Bool
    let store: TaskStore

    nonisolated static func == (a: Self, b: Self) -> Bool { a.task.id == b.task.id && a.canReset == b.canReset }

    var body: some View {
        if canReset {
            Button("Reset", systemImage: "arrow.counterclockwise") {
                withAnimation(.quick) { store.reset(task) }
            }
        }
        Button("Archive", systemImage: "archivebox") {
            withAnimation(.quick) { store.archive(task) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) {
            withAnimation(.quick) { store.delete(task) }
        }
    }
}

private struct Checkbox: View {
    let isChecked: Bool
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        Button {
            // The next task may have just moved up under the pointer.
            if !NSApp.isRepeatClick { action() }
        } label: {
            ZStack {
                if isChecked {
                    Image(systemName: "checkmark.app.fill")
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                } else {
                    Image(systemName: "app")
                }
            }
            .font(.system(size: 14 * scale))
            .frame(width: 14 * scale, height: 16 * scale)
            // Easier to hit than it looks.
            .padding(8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-8)
        .accessibilityLabel("Complete")
    }
}

extension Color {
    /// The one blue in the app, for what to press. The system's own is too loud on glass.
    static let action = Color.blue.mix(with: .gray, by: 0.12).opacity(0.9)
}

extension Animation {
    /// Used for every movement in the app, except a completed task leaving.
    static let quick = Animation.snappy(duration: 0.18)
}

extension NSApplication {
    /// True for the second click of a double click. The first may have just brought this
    /// screen in under the pointer, so the second was never meant for it.
    var isRepeatClick: Bool {
        guard let event = currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
        return event.clickCount > 1
    }
}
