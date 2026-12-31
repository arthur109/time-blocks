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
    @Binding var isDragging: Bool
    let width: CGFloat
    /// Tells someone new what to do next.
    let hint: String?
    /// Shows how to start a task without having to find it by hovering.
    let showsPlay: Bool
    let add: () -> Void
    let edit: (TaskItem) -> Void
    let showHistory: () -> Void
    @State private var hovered: UUID?
    @State private var drag: Drag?
    /// The task that was running when the list came up. It is shown first until the list
    /// comes up again, so nothing moves on starting or pausing. Its own place stays saved.
    @State private var first: UUID?
    /// Tasks showing their check before they leave the list.
    @State private var completing: [UUID: Task<Void, Never>] = [:]

    private static let headingHeight: CGFloat = 40
    private static let doneHeight: CGFloat = 72
    private static let hintHeight: CGFloat = 72
    private static let barHeight: CGFloat = 36
    private static let barGap: CGFloat = 6
    private static let dividerHeight: CGFloat = 1

    static func size(in store: TaskStore, isDragging: Bool, hint: String?) -> CGSize {
        let tasks = store.today + store.tomorrow
        let width = RowSize.panelWidth(for: tasks.map { ($0.title, TaskRow.trailingWidth(of: $0, in: store)) })
        let height = tasks.reduce(0) { $0 + TaskRow.height(of: $1, in: store, panelWidth: width) }
            + (store.isDoneForToday ? doneHeight : 0)
            + (hint != nil ? hintHeight : 0)
            + (isDragging || !store.tomorrow.isEmpty ? headingHeight : 0)
            + barGap + dividerHeight + barHeight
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
                            .font(.system(size: 13))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.hintHeight)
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
                IconButton(title: "Add Task", symbol: "plus", size: 15, edge: .leading, action: add)
                Spacer()
                MoreMenu(showHistory: showHistory).equatable()
            }
            .padding(.horizontal, 10 + PanelView.inset)
            .frame(height: Self.barHeight)
        }
        .onAppear(perform: putRunningFirst)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification), perform: panelChanged)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification), perform: panelChanged)
    }

    /// Once as the panel closes, so it is right from the first moment it opens, and once as
    /// it opens, in case the timer stopped in between.
    private func panelChanged(_ notification: Notification) {
        if (notification.object as? NSWindow)?.level == .popUpMenu, drag == nil { putRunningFirst() }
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
                Text("Tomorrow")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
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
                    isCompleting: completing[task.id] != nil,
                    panelWidth: width,
                    complete: { complete(task) }
                )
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

    /// The check pops in and stays for a moment. Then the task fades while the ones below
    /// slide up, slower than the app's other movements so it can be enjoyed.
    /// Clicking again before that cancels it.
    private func complete(_ task: TaskItem) {
        if let pending = completing[task.id] {
            pending.cancel()
            withAnimation(.quick) { completing[task.id] = nil }
            return
        }
        let pending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.45)) { store.complete(task) }
            completing[task.id] = nil
        }
        withAnimation(.spring(duration: 0.3, bounce: 0.5)) { completing[task.id] = pending }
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

                // Settle above the first entry whose middle is below the dragged row's middle.
                let middle = current.top + height(of: entry) / 2
                var reordered = current.entries.filter { $0 != entry }
                var y = firstRowTop
                var index = 0
                while index < reordered.count, middle > y + height(of: reordered[index]) / 2 {
                    y += height(of: reordered[index])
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

/// A task and its time. Once the task is started, that is the time left, then in overtime
/// all the time spent. Hovering slides the name over for the checkbox, and turns the time
/// into a button that starts the task. The started task keeps its symbol, and shows its
/// progress under the time, as in the menu bar.
private struct TaskRow: View {
    @Environment(TaskStore.self) private var store
    let task: TaskItem
    let isHighlighted: Bool
    let showsPlay: Bool
    let isCompleting: Bool
    let panelWidth: CGFloat
    let complete: () -> Void
    @State private var isOnPill = false

    private var isActive: Bool { store.active?.id == task.id }
    private var isOvertime: Bool { store.remaining(of: task) < 0 }
    private var showsBar: Bool { isActive && !isOvertime && !isCompleting }
    private var pillHeight: CGFloat { isOvertime ? Self.tallPillHeight : Self.pillHeight }
    private var isPill: Bool { (isHighlighted || showsPlay) && !store.isRunning(task) && !isCompleting }

    var body: some View {
        let showsCheckbox = isHighlighted || isCompleting

        Row(
            title: task.title,
            titleStyle: isCompleting ? .secondary : .primary,
            showsMark: showsCheckbox,
            trailingWidth: Self.trailingWidth(of: task, in: store),
            panelWidth: panelWidth
        ) {
            Checkbox(isChecked: isCompleting, action: complete)
                .scaleEffect(showsCheckbox ? 1 : 0.5)
                .opacity(showsCheckbox ? 1 : 0)
                .allowsHitTesting(showsCheckbox)
        } trailing: {
            timeButton
        }
        .animation(.quick, value: showsCheckbox)
        .rowHighlight(isHighlighted)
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
                    .font(.system(size: 10, weight: .medium))
                    .frame(width: showsSymbol ? Self.symbolWidth : 0, alignment: .trailing)
                    .opacity(showsSymbol ? 1 : 0)
            }
            // Makes room for the bar along the bottom of the pill.
            .offset(y: isPill && showsBar ? -1 : 0)
            .padding(.leading, isPill ? Self.pillPadding : 0)
            // The point of the symbol leaves some space of its own.
            .padding(.trailing, isPill ? Self.pillPadding - 1 : 0)
            .frame(height: isPill ? pillHeight : RowSize.line)
            .overlay(alignment: .bottomLeading) {
                if showsBar {
                    ProgressBar(value: store.progress(of: task))
                        .frame(maxWidth: isPill ? .infinity : Self.timeWidth(of: task, in: store))
                        .offset(y: isPill ? 0 : ProgressBar.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                        .clipShape(PillClip(isPill: isPill))
                        .transition(.opacity)
                }
            }
            .background {
                Capsule().fill(isOnPill ? .tertiary : .quaternary).opacity(isPill ? 1 : 0)
            }
            // The running task has no pill, so only its symbol pauses it.
            .contentShape(TrailingArea(width: isPill ? nil : Self.symbolWidth + 6))
        }
        .buttonStyle(.plain)
        // As in a menu, everything on the highlighted row stands out.
        .foregroundStyle(isHighlighted || isPill ? .primary : .secondary)
        .onHover { isOnPill = $0 }
        .allowsHitTesting(showsSymbol)
        // The same space around the pill on three sides.
        .padding(.trailing, isPill ? -Self.overhang(of: pillHeight) : 0)
        .opacity(isCompleting ? 0 : 1)
        .accessibilityLabel(running ? "Pause" : "Start")
        .animation(.quick, value: isPill)
        .animation(.quick, value: showsSymbol)
    }

    private var time: some View {
        let left = store.remaining(of: task)
        return Text(store.timeText(of: task))
            .contentTransition(.numericText(countsDown: left >= 0))
            .animation(.quick, value: left)
            .frame(width: Self.timeWidth(of: task, in: store), alignment: .trailing)
            // Two lines of text sit higher than a line over a bar.
            .offset(y: isOvertime ? (isPill ? -5.75 : -5) : 0)
            .overlay(alignment: .bottomTrailing) {
                if isOvertime {
                    Text("overtime")
                        .font(.system(size: Self.overtimeSize))
                        .fixedSize()
                        // Closer in the pill, for even space above and below.
                        .offset(y: isPill ? 3 : 6)
                        .transition(.opacity)
                }
            }
    }

    private static let symbolWidth: CGFloat = 13.5
    private static let overtimeSize: CGFloat = 9
    private static let pillHeight: CGFloat = 22
    private static let pillPadding: CGFloat = 10
    /// With "overtime" under the time.
    private static let tallPillHeight: CGFloat = 27

    /// How far a pill reaches into the row's margin, to have the same space on three sides.
    private static func overhang(of pillHeight: CGFloat) -> CGFloat { 10 - (RowSize.height - pillHeight) / 2 }

    private static func timeWidth(of task: TaskItem, in store: TaskStore) -> CGFloat {
        let width = RowSize.width(of: store.timeText(of: task))
        return store.remaining(of: task) < 0
            ? max(width, RowSize.width(of: "overtime", size: overtimeSize)) : width
    }

    /// Room for the pill, and for a clock before the task is started, so that neither
    /// hovering nor starting changes the panel's width.
    static func trailingWidth(of task: TaskItem, in store: TaskStore) -> CGFloat {
        let clock = RowSize.width(of: DurationText.clock(seconds: task.minutes * 60))
        return max(timeWidth(of: task, in: store), clock) + symbolWidth + 2 * pillPadding - overhang(of: pillHeight)
    }

    static func height(of task: TaskItem, in store: TaskStore, panelWidth: CGFloat) -> CGFloat {
        RowSize.height(of: task.title, trailingWidth: trailingWidth(of: task, in: store), panelWidth: panelWidth)
    }
}

/// Keeps the bar within the round ends of the pill, or leaves it alone.
private nonisolated struct PillClip: Shape {
    let isPill: Bool

    func path(in rect: CGRect) -> Path {
        isPill ? Capsule().path(in: rect) : Path(rect.insetBy(dx: -6, dy: -6))
    }
}

/// The trailing part of a view, with some space around it, or all of it.
private nonisolated struct TrailingArea: Shape {
    let width: CGFloat?

    func path(in rect: CGRect) -> Path {
        guard let width else { return Path(rect.insetBy(dx: -6, dy: -6)) }
        return Path(CGRect(x: rect.maxX - width, y: rect.minY - 6, width: width + 6, height: rect.height + 12))
    }
}

/// A menu that changes while it is open closes its submenus and forgets what is highlighted,
/// so this one ignores the running clock.
private struct TaskMenu: View, Equatable {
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
            .font(.system(size: 14))
            .frame(width: 14, height: 16)
            // Easier to hit than it looks.
            .padding(8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-8)
        .accessibilityLabel("Complete")
    }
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
