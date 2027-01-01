import SwiftUI

/// Everything known about a task: its times, and each start, stop and change.
struct TaskDetails: View {
    let task: TaskItem
    /// The height that shows everything without scrolling.
    @Binding var fullHeight: CGFloat
    let back: () -> Void


    static func width(for task: TaskItem) -> CGFloat {
        let title = RowSize.width(of: task.title, size: 17, weight: .semibold) + 1 + RowSize.margins
        return min(max(title, RowSize.panelWidths.lowerBound), RowSize.panelWidths.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            IconButton(title: "Back", symbol: "chevron.left", size: 13, edge: .leading, action: back)
                .keyboardShortcut(.cancelAction)
                .padding(.leading, 10)
                .frame(height: IconButton.barHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(task.title)
                        .font(.system(size: 17, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 8) {
                        ForEach(TaskFacts.times(of: task), id: \.name) { fact in
                            line(fact.name, fact.value)
                        }
                    }

                    ForEach(TaskFacts.timeline(of: task)) { day in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(HistoryDay.name(of: day.date))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ForEach(day.entries) { entry in
                                line(entry.text, entry.date.formatted(date: .omitted, time: .shortened))
                            }
                        }
                    }

                    if TaskFacts.missesBeginning(task) {
                        Text("Earlier times not recorded")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                    withAnimation(.quick) { fullHeight = IconButton.barHeight + height + PanelView.inset }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func line(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
    }
}
