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
    /// How much taller than usual a row showing a long name in full is.
    @Binding var extraHeight: CGFloat
    let add: () -> Void
    let edit: (TaskItem) -> Void
    let showHistory: () -> Void
    @State private var hovered: UUID?
    /// The row showing a long name in full.
    @State private var expanded: UUID?
    @State private var drag: Drag?
    /// The task that was running when the list came up. It is shown first until the list
    /// comes up again, so nothing moves on starting or pausing. Its own place stays saved.
    @State private var first: UUID?
    /// Tasks showing their check before they leave the list.
    @State private var completing: [UUID: Task<Void, Never>] = [:]

    private static let rowHeight = RowExpansion.rowHeight
    private static let headingHeight: CGFloat = 40
    private static let doneHeight: CGFloat = 72
    private static let barHeight: CGFloat = 36
    private static let barGap: CGFloat = 6
    private static let dividerHeight: CGFloat = 1

    static func height(tasks: Int, isDone: Bool, showsTomorrow: Bool) -> CGFloat {
        (isDone ? doneHeight : 0) + CGFloat(tasks) * rowHeight
            + (showsTomorrow ? headingHeight : 0)
            + barGap + dividerHeight + barHeight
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

    private func expansion(of id: UUID) -> RowExpansion? {
        guard drag == nil, expanded == id,
              let task = (store.today + store.tomorrow).first(where: { $0.id == id })
        else { return nil }
        return TaskRow.expansion(of: task, in: store)
    }

    private var grownBy: CGFloat {
        (expanded.flatMap(expansion)?.height ?? Self.rowHeight) - Self.rowHeight
    }

    private func height(of entry: Entry) -> CGFloat {
        switch entry {
        case .task(let id): expansion(of: id)?.height ?? Self.rowHeight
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
                rows.padding(.horizontal, PanelView.inset)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, Self.barGap)

            Divider().frame(height: Self.dividerHeight)

            HStack {
                IconButton(title: "Add Task", symbol: "plus", size: 15, edge: .leading, action: add)
                Spacer()
                MoreMenu(showHistory: showHistory)
            }
            .padding(.horizontal, 10 + PanelView.inset)
            .frame(height: Self.barHeight)
        }
        .onAppear(perform: putRunningFirst)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification), perform: panelChanged)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification), perform: panelChanged)
        .onChange(of: grownBy, initial: true) { _, height in
            withAnimation(.quick) { extraHeight = height }
        }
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
                    isCompleting: completing[task.id] != nil,
                    expansion: expansion(of: task.id),
                    complete: { complete(task) }
                )
                    .rowHover(task.id, hovered: $hovered, expanded: $expanded)
                    .gesture(pressing(task))
                    .contextMenu {
                        if store.progress(of: task) > 0 {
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
                    // A tall row shrinks to one line when it is picked up.
                    grip: min(value.startLocation.y - top(of: entry, in: entries), Self.rowHeight - 4)
                )
                current.top = value.location.y - current.grip
                if drag == nil {
                    withAnimation(.quick) { isDragging = true }
                }
                drag = current

                // Settle above the first entry whose middle is below the dragged row's middle.
                let middle = current.top + Self.rowHeight / 2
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
                    expanded = nil
                }
            }
    }
}

/// A task and its time. Once the task is started, that is the time left, then in overtime
/// all the time spent. Hovering slides both over, for the checkbox and for Start. The
/// started task keeps its button, and shows its progress under the time, as in the menu bar.
private struct TaskRow: View {
    @Environment(TaskStore.self) private var store
    let task: TaskItem
    let isHighlighted: Bool
    let isCompleting: Bool
    let expansion: RowExpansion?
    let complete: () -> Void

    private var isActive: Bool { store.active?.id == task.id }
    private var isOvertime: Bool { store.remaining(of: task) < 0 }

    var body: some View {
        let running = store.isRunning(task)
        let showsButton = !isCompleting && (isActive || isHighlighted)
        let showsCheckbox = isHighlighted || isCompleting
        // As in a menu, everything on the highlighted row stands out.
        let detailStyle: HierarchicalShapeStyle = isHighlighted ? .primary : .secondary

        ExpandingRow(
            title: task.title,
            titleStyle: isCompleting ? .secondary : .primary,
            expansion: expansion,
            markWidth: showsCheckbox ? RowExpansion.markWidth : 0,
            trailingWidth: Self.trailingWidth(of: task, in: store, showsButton: showsButton)
        ) {
            Checkbox(isChecked: isCompleting, action: complete)
                .scaleEffect(showsCheckbox ? 1 : 0.5)
                .opacity(showsCheckbox ? 1 : 0)
                .allowsHitTesting(showsCheckbox)
        } trailing: {
            HStack(spacing: 0) {
                time
                    .foregroundStyle(detailStyle)
                    .frame(width: Self.timeWidth(of: task, in: store), alignment: .trailing)
                    // Two lines of text sit higher than a line over a bar.
                    .offset(y: isOvertime ? -5 : 0)
                    .overlay(alignment: isOvertime ? .bottomTrailing : .bottom) {
                        if isOvertime {
                            Text("overtime")
                                .font(.system(size: Self.overtimeSize))
                                .foregroundStyle(detailStyle)
                                .fixedSize()
                                .offset(y: 6)
                                .transition(.opacity)
                        } else if isActive {
                            ProgressBar(value: store.progress(of: task))
                                .offset(y: ProgressBar.height)
                                .transition(.opacity)
                        }
                    }
                    .opacity(isCompleting ? 0 : 1)

                IconButton(
                    title: running ? "Pause" : "Start",
                    symbol: running ? "pause.fill" : "play.fill",
                    size: 12,
                    edge: .trailing
                ) {
                    guard !NSApp.isRepeatClick else { return }
                    withAnimation(.quick) {
                        running ? store.pause() : store.start(task)
                    }
                }
                .foregroundStyle(detailStyle)
                .opacity(showsButton ? 1 : 0)
                .frame(width: showsButton ? Self.buttonWidth : 0, alignment: .trailing)
                .allowsHitTesting(showsButton)
            }
        }
        .animation(.quick, value: showsButton)
        .animation(.quick, value: showsCheckbox)
        .rowHighlight(isHighlighted)
    }

    private var time: some View {
        let left = store.remaining(of: task)
        return Text(store.timeText(of: task))
            .contentTransition(.numericText(countsDown: left >= 0))
            .animation(.quick, value: left)
    }

    private static let buttonWidth: CGFloat = 20
    private static let overtimeSize: CGFloat = 9

    private static func timeWidth(of task: TaskItem, in store: TaskStore) -> CGFloat {
        let width = RowExpansion.width(of: store.timeText(of: task))
        return store.remaining(of: task) < 0
            ? max(width, RowExpansion.width(of: "overtime", size: overtimeSize)) : width
    }

    private static func trailingWidth(of task: TaskItem, in store: TaskStore, showsButton: Bool) -> CGFloat {
        timeWidth(of: task, in: store) + (showsButton ? buttonWidth : 0)
    }

    /// How the row grows while hovered, or nil if the name fits.
    static func expansion(of task: TaskItem, in store: TaskStore) -> RowExpansion? {
        RowExpansion(title: task.title, trailingWidth: trailingWidth(of: task, in: store, showsButton: true))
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
