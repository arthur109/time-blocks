import SwiftUI

extension View {
    /// Text beside this view with an arrow pointing at it, on the same glass as the popups.
    /// Any click means it has been seen.
    func tip(_ text: String, isShown: Bool, close: @escaping () -> Void) -> some View {
        background(TipAnchor(text: text, isShown: isShown, close: close))
    }
}

private struct TipView: View {
    /// For the glass to cast its shadow.
    static let room: CGFloat = 40

    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .fixedSize()
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: PanelGlass(arrow: .trailing))
            .padding(Self.room)
    }
}

private struct TipAnchor: NSViewRepresentable {
    let text: String
    let isShown: Bool
    let close: () -> Void

    final class Coordinator {
        private var panel: FloatingPanel?
        private var clicks: Any?

        func show(_ text: String, at view: NSView, close: @escaping () -> Void) {
            guard panel == nil, let window = view.window else { return }
            let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
            let panel = FloatingPanel(level: window.level, content: TipView(text: text))
            panel.setFrameOrigin(NSPoint(
                x: anchor.minX - PanelGlass.arrowHeight - panel.frame.width + TipView.room,
                y: anchor.midY - panel.frame.height / 2
            ))
            panel.alphaValue = 0
            // Leaves together with the app's panel.
            window.addChildWindow(panel, ordered: .above)
            fade(panel, to: 1)
            self.panel = panel
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                close()
                return event
            }
        }

        func hide() {
            guard let panel else { return }
            self.panel = nil
            if let clicks { NSEvent.removeMonitor(clicks) }
            clicks = nil
            fade(panel, to: 0) {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        }

        private func fade(_ panel: NSPanel, to alpha: CGFloat, then: @escaping @MainActor @Sendable () -> Void = {}) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = alpha
            } completionHandler: {
                MainActor.assumeIsolated(then)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        if isShown { context.coordinator.show(text, at: view, close: close) } else { context.coordinator.hide() }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.hide() }
}
