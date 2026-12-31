import SwiftUI

/// Lets other parts of the app open the panel on the form for a new task.
@Observable
final class PanelRequest {
    var wantsForm = false
    /// Dev mode shows the tip about completing at this task, whether or not it is time for it.
    var tipFor: UUID?

    func add() {
        wantsForm = true
        MenuBarItem.open()
    }
}

/// The panel with the person's own tasks, or while they look at the onboarding again, others.
struct OnboardedPanel: View {
    let store: TaskStore
    @Environment(Onboarding.self) private var onboarding

    var body: some View {
        PanelView()
            .environment(onboarding.trial ?? store)
            .id(onboarding.trial == nil)
    }
}

/// The panel under the menu bar item. It slides between the task list and what opens over
/// it: the form for adding or editing a task, and the history with each task's details.
struct PanelView: View {
    private enum Screen { case list, form, history, details, why }

    @Environment(TaskStore.self) private var store
    @Environment(PanelRequest.self) private var request
    @Environment(Onboarding.self) private var onboarding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var requested = Screen.list
    @State private var editing: TaskItem?
    @State private var viewing: TaskItem?
    @State private var showsGraph = false
    /// New for every opening, so a form that is still sliding away is never reused.
    @State private var formID = UUID()
    @State private var isDragging = false
    @State private var detailsHeight: CGFloat = 0

    /// Space between the panel's edge and its rows. The screens apply it at the sides, so
    /// they slide, and draw their divider, from edge to edge.
    static let inset: CGFloat = 6
    /// What macOS gives the panel. There is no way to ask for it.
    static let cornerRadius: CGFloat = 16

    /// With nothing to show, the panel goes straight to the form. History closes once
    /// everything in it has been brought back.
    private var hasList: Bool { onboarding.hint != nil || !store.isEmpty || store.isDoneForToday }
    private var screen: Screen {
        if onboarding.step == .why { return .why }
        return switch requested {
        case .form: .form
        case .details where viewing != nil: .details
        case .history where !store.history.isEmpty: .history
        case .list, .history, .details, .why: hasList ? .list : .form
        }
    }

    private var size: CGSize {
        var size = switch screen {
        case .list: TaskList.size(in: store, isDragging: isDragging, hint: onboarding.hint)
        case .form: TaskForm.size
        case .why: WhyView.size
        case .history: HistoryView.size(of: store.history, showsGraph: showsGraph)
        case .details: CGSize(width: viewing.map(TaskDetails.width) ?? 0, height: detailsHeight)
        }
        if screen != .form { size.height = min(max(size.height, 114), screen == .list ? 400 : 480) }
        return size
    }

    var body: some View {
        let size = size
        ZStack(alignment: .topLeading) {
            switch screen {
            case .list:
                TaskList(
                    isDragging: $isDragging,
                    width: size.width,
                    hint: onboarding.hint,
                    showsPlay: onboarding.step == .start,
                    add: { openForm(nil) },
                    edit: { openForm($0) },
                    showHistory: showHistory
                )
                .frame(width: size.width)
                .transition(slide(from: .leading))
            case .form:
                let task = requested == .form ? editing : nil
                TaskForm(
                    task: task,
                    back: hasList ? { show(.list) } : nil,
                    showHistory: showHistory,
                    remove: task.map { task in
                        .init(
                            archive: { leaveForm { store.archive(task) } },
                            delete: { leaveForm { store.delete(task) } }
                        )
                    }
                ) { title, minutes in
                    save(task, title: title, minutes: minutes)
                }
                .padding([.horizontal, .bottom], Self.inset)
                .frame(width: size.width, height: size.height)
                .id(formID)
                .transition(slide(from: .trailing))
            case .why:
                WhyView { withAnimation(.quick) { onboarding.understood() } }
                    .padding([.horizontal, .bottom], Self.inset)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            case .history:
                HistoryView(
                    width: size.width,
                    showsGraph: $showsGraph,
                    initialDay: viewing.map { Calendar.current.startOfDay(for: $0.closedAt) },
                    back: { show(.list) },
                    showDetails: {
                        viewing = $0
                        show(.details)
                    }
                )
                .padding([.horizontal, .bottom], Self.inset)
                .frame(width: size.width)
                .transition(slide(from: requested == .details ? .leading : .trailing))
            case .details:
                if let viewing {
                    TaskDetails(task: viewing, fullHeight: $detailsHeight, back: { show(.history) })
                        .padding([.horizontal, .bottom], Self.inset)
                        .frame(width: size.width)
                        .transition(slide(from: .trailing))
                }
            }
        }
        // Each screen keeps its own size while the panel changes to that of the next one.
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .padding(.top, Self.inset)
        .animation(.quick, value: size)
        .onAppear { store.refresh() }
        .onChange(of: store.today.count + store.tomorrow.count, initial: true) { _, tasks in onboarding.has(tasks: tasks) }
        .onChange(of: store.active?.id, initial: true) { if store.active != nil { onboarding.started() } }
        .onChange(of: request.wantsForm, initial: true) {
            guard request.wantsForm else { return }
            request.wantsForm = false
            openForm(nil)
        }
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
        leaveForm {
            if let task {
                store.update(task, title: title, minutes: minutes)
            } else {
                store.add(title: title, minutes: minutes)
            }
        }
    }

    private func leaveForm(after change: () -> Void) {
        withAnimation(.quick) {
            change()
            requested = .list
        }
    }
}
