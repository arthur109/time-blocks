import SwiftUI

/// A short message under the menu bar item that goes away by itself. It can't be clicked
/// and never takes focus from what the person is doing.
final class Bubble {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ text: String) {
        guard let item = Self.menuBarItemFrame, !Self.isPanelOpen else { return }
        hiding?.cancel()
        panel?.orderOut(nil)

        let content = NSHostingView(rootView: BubbleView(text: text))
        let size = content.fittingSize
        let panel = Panel(
            contentRect: NSRect(
                x: item.midX - size.width / 2, y: item.minY - size.height,
                width: size.width, height: size.height
            ),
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
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel

        fade(panel, to: 1)
        hiding = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            fade(panel, to: 0)
            try? await Task.sleep(for: .milliseconds(200))
            panel.orderOut(nil)
        }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = alpha
        }
    }

    /// SwiftUI doesn't expose its menu bar item, so this looks for the item's window. There
    /// can be spare ones that aren't on any screen.
    private static var menuBarItemFrame: NSRect? {
        NSApp.windows.first { window in
            window.className.contains("StatusBar")
                && NSScreen.screens.contains { $0.frame.contains(window.frame.insetBy(dx: 1, dy: 1)) }
        }?.frame
    }

    /// The panel already shows the time left.
    private static var isPanelOpen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.level == .popUpMenu }
    }
}

struct BubbleView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            // Room for the glass to cast its shadow.
            .padding(8)
    }
}
