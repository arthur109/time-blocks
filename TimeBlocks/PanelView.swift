import SwiftUI

/// The panel under the menu bar item. It slides between the task list and what opens over
/// it: the form for adding or editing a task, and the history with each task's details.
struct PanelView: View {
    private enum Screen { case list, form, history, details }

    @Environment(TaskStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var requested = Screen.list
    @State private var editing: TaskItem?
    @State private var viewing: TaskItem?
    @State private var showsGraph = false
    /// New for every opening, so a form that is still sliding away is never reused.
    @State private var formID = UUID()
    @State private var isDragging = false
    @State private var extraHeight: CGFloat = 0
    @State private var detailsHeight: CGFloat = 0

    /// Space between the panel's edge and its rows. The screens apply it at the sides, so
    /// they slide, and draw their divider, from edge to edge.
    static let inset: CGFloat = 6
    /// What macOS gives the panel. There is no way to ask for it.
    static let cornerRadius: CGFloat = 16

    /// With nothing to show, the panel goes straight to the form. History closes once
    /// everything in it has been brought back.
    private var hasList: Bool { !store.isEmpty || store.isDoneForToday }
    private var screen: Screen {
        switch requested {
        case .form: .form
        case .details where viewing != nil: .details
        case .history where !store.history.isEmpty: .history
        case .list, .history, .details: hasList ? .list : .form
        }
    }

    private var height: CGFloat {
        let content = switch screen {
        case .history: HistoryView.height(of: store.history, showsGraph: showsGraph)
        case .details: detailsHeight
        case .list, .form: TaskList.height(
            tasks: store.today.count + store.tomorrow.count,
            isDone: store.isDoneForToday,
            showsTomorrow: isDragging || !store.tomorrow.isEmpty
        )
        }
        let height = min(max(content, 114), screen == .history || screen == .details ? 480 : 400)
        guard screen == .list || screen == .history else { return height }
        // Long names shown in full may push it past its usual limit, but not off the screen.
        let slack = max(0, height - content)
        return min(height + max(0, extraHeight - slack), max(height, (NSScreen.main?.visibleFrame.height ?? 800) - 40))
    }

    var body: some View {
        ZStack(alignment: .top) {
            switch screen {
            case .list:
                TaskList(
                    isDragging: $isDragging,
                    extraHeight: $extraHeight,
                    add: { openForm(nil) },
                    edit: { openForm($0) },
                    showHistory: showHistory
                )
                .transition(slide(from: .leading))
            case .form:
                let task = requested == .form ? editing : nil
                TaskForm(
                    task: task,
                    back: hasList ? { show(.list) } : nil,
                    showHistory: showHistory
                ) { title, minutes in
                    save(task, title: title, minutes: minutes)
                }
                .padding([.horizontal, .bottom], Self.inset)
                .id(formID)
                .transition(slide(from: .trailing))
            case .history:
                HistoryView(
                    extraHeight: $extraHeight,
                    showsGraph: $showsGraph,
                    initialDay: viewing.map { Calendar.current.startOfDay(for: $0.closedAt) },
                    back: { show(.list) },
                    showDetails: {
                        viewing = $0
                        show(.details)
                    }
                )
                .padding([.horizontal, .bottom], Self.inset)
                .transition(slide(from: requested == .details ? .leading : .trailing))
            case .details:
                if let viewing {
                    TaskDetails(task: viewing, fullHeight: $detailsHeight, back: { show(.history) })
                        .padding([.horizontal, .bottom], Self.inset)
                        .transition(slide(from: .trailing))
                }
            }
        }
        .frame(height: height, alignment: .top)
        .clipped()
        .padding(.top, Self.inset)
        .frame(width: 260)
        .onAppear { store.refresh() }
    }

    private func slide(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private func show(_ screen: Screen) {
        withAnimation(.quick) { requested = screen }
    }

    private func showHistory() {
        viewing = nil
        showsGraph = false
        show(.history)
    }

    private func openForm(_ task: TaskItem?) {
        editing = task
        formID = UUID()
        show(.form)
    }

    private func save(_ task: TaskItem?, title: String, minutes: Int) {
        withAnimation(.quick) {
            if let task {
                store.update(task, title: title, minutes: minutes)
            } else {
                store.add(title: title, minutes: minutes)
            }
            requested = .list
        }
    }
}
