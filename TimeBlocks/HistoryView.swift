import SwiftUI

/// Completed and archived tasks under the day that happened, the latest first.
struct HistoryView: View {
    @Environment(TaskStore.self) private var store
    /// How much taller than usual a row showing a long name in full is.
    @Binding var extraHeight: CGFloat
    @Binding var showsGraph: Bool
    /// The day to start at, when coming back from a task's details.
    let initialDay: Date?
    let back: () -> Void
    let showDetails: (TaskItem) -> Void
    @State private var hovered: Date?
    @State private var hoveredTask: UUID?
    /// The row showing a long name in full.
    @State private var expanded: UUID?

    private static let rowHeight = RowExpansion.rowHeight
    private static let barHeight: CGFloat = 32
    private static let headingHeight: CGFloat = 28
    private static let dayGap: CGFloat = 12
    private static let gridGap: CGFloat = 10
    private static let emptyDaysHeight: CGFloat = 28

    static func height(of days: [HistoryDay], showsGraph: Bool) -> CGFloat {
        let tasks = days.reduce(0) { $0 + $1.tasks.count }
        return barHeight + (showsGraph ? HistoryGrid.height + gridGap : 0) + CGFloat(tasks) * rowHeight + CGFloat(days.count) * headingHeight
            + CGFloat(max(days.count - 1, 0)) * dayGap
            + CGFloat(days.count { $0.emptyDays > 0 }) * emptyDaysHeight + PanelView.inset
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                IconButton(title: "Back", symbol: "chevron.left", size: 13, edge: .leading, action: back)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Graph") {
                    hovered = nil
                    withAnimation(.quick) { showsGraph.toggle() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(showsGraph ? .primary : .secondary)
            }
            .overlay {
                if let hovered {
                    Text(HistoryDay.name(of: hovered, exact: true))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.barHeight)

            ScrollViewReader { scroller in
                if showsGraph {
                    HistoryGrid(days: store.history, hovered: $hovered) { date in
                        withAnimation(.quick) { scroll(scroller, to: date) }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, Self.gridGap)
                    .transition(.opacity)
                }

                list.onAppear {
                    if let initialDay { scroller.scrollTo(initialDay, anchor: .top) }
                }
            }
        }
        .onChange(of: grownBy, initial: true) { _, height in
            withAnimation(.quick) { extraHeight = height }
        }
    }

    private var grownBy: CGFloat {
        guard let expanded, let task = store.history.lazy.flatMap(\.tasks).first(where: { $0.id == expanded })
        else { return 0 }
        return (HistoryRow.expansion(of: task)?.height ?? Self.rowHeight) - Self.rowHeight
    }

    /// A day without history is covered by the line under the next day that has some.
    private func scroll(_ scroller: ScrollViewProxy, to date: Date) {
        let days = store.history
        if days.contains(where: { $0.date == date }) {
            scroller.scrollTo(date, anchor: .top)
        } else if let covering = days.last(where: { $0.date > date }) {
            scroller.scrollTo(covering.date, anchor: .bottom)
        } else if let first = days.first {
            scroller.scrollTo(first.date, anchor: .top)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: Self.dayGap) {
                ForEach(store.history) { day in
                    VStack(spacing: 0) {
                        HStack {
                            Text(HistoryDay.name(of: day.date))
                            Spacer()
                            Text(DurationText.string(spent: day.spent))
                                .monospacedDigit()
                                .accessibilityLabel("Total \(DurationText.string(spent: day.spent))")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: Self.headingHeight)

                        ForEach(day.tasks) { task in
                            HistoryRow(
                                task: task,
                                isHovered: hoveredTask == task.id,
                                expansion: expanded == task.id ? HistoryRow.expansion(of: task) : nil,
                                restore: {
                                    withAnimation(.quick) {
                                        expanded = nil
                                        store.restore(task)
                                    }
                                },
                                showDetails: { showDetails(task) }
                            )
                            .rowHover(task.id, hovered: $hoveredTask, expanded: $expanded)
                            .transition(.opacity)
                        }

                        if day.emptyDays > 0 {
                            Text("No activity for \(day.emptyDays) \(day.emptyDays == 1 ? "day" : "days")")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: Self.emptyDaysHeight, alignment: .bottom)
                        }
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}

extension HistoryDay {
    static func name(of day: Date, exact: Bool = false) -> String {
        let calendar = Calendar.current
        if !exact {
            if calendar.isDateInToday(day) { return "Today" }
            if calendar.isDateInYesterday(day) { return "Yesterday" }
        }
        let format = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        return day.formatted(
            calendar.isDate(day, equalTo: .now, toGranularity: .year) ? format : format.year()
        )
    }
}

/// A task and the time spent on it. Clicking shows the details.
/// Clicking the mark undoes it, just as clicking the checkbox in the list completes a task.
private struct HistoryRow: View {
    let task: TaskItem
    let isHovered: Bool
    let expansion: RowExpansion?
    let restore: () -> Void
    let showDetails: () -> Void

    var body: some View {
        ExpandingRow(
            title: task.title,
            titleStyle: .primary,
            expansion: expansion,
            markWidth: RowExpansion.markWidth,
            trailingWidth: RowExpansion.width(of: Self.spent(on: task))
        ) {
            Button {
                // The next task may have just moved up under the pointer.
                if !NSApp.isRepeatClick { restore() }
            } label: {
                Image(systemName: task.archivedAt == nil ? "checkmark.app.fill" : "archivebox")
                    .font(.system(size: task.archivedAt == nil ? 14 : 12))
                    .foregroundStyle(detailStyle)
                    .frame(width: 14, height: 16)
                    .padding(8)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(-8)
            .accessibilityLabel("Restore")
        } trailing: {
            Text(Self.spent(on: task)).foregroundStyle(detailStyle)
        }
        .rowHighlight(isHovered)
        .onTapGesture { if !NSApp.isRepeatClick { showDetails() } }
        .accessibilityAction(named: "Details", showDetails)
        .contextMenu {
            Button("Restore", systemImage: "arrow.uturn.backward", action: restore)
        }
    }

    private static func spent(on task: TaskItem) -> String {
        DurationText.string(spent: task.tracked)
    }

    /// How the row grows while hovered, or nil if the name fits.
    static func expansion(of task: TaskItem) -> RowExpansion? {
        RowExpansion(title: task.title, trailingWidth: RowExpansion.width(of: spent(on: task)))
    }

    private var detailStyle: HierarchicalShapeStyle { isHovered ? .primary : .secondary }
}
