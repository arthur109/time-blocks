import SwiftUI

/// Where the pointer is in the panel. macOS can report movement there seconds late, and with
/// it SwiftUI's own hovering, so this looks for itself at every frame.
@Observable
final class Pointer {
    /// From the panel's top left, or nil when something else is under the pointer.
    fileprivate(set) var location: CGPoint?
}

/// Follows the pointer for as long as its window is on screen.
struct PointerReader: NSViewRepresentable {
    let pointer: Pointer

    func makeNSView(context: Context) -> NSView { Reader(pointer) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Reader: NSView {
        private let pointer: Pointer
        private var link: CADisplayLink?

        init(_ pointer: Pointer) {
            self.pointer = pointer
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            // Pauses by itself while the window isn't visible.
            link = displayLink(target: self, selector: #selector(look))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func look() {
            guard let window else { return }
            // Not through a menu that covers the panel.
            let isOnTop = window.isVisible && window.frame.contains(NSEvent.mouseLocation)
                && NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
            let point = window.mouseLocationOutsideOfEventStream
            let location = isOnTop ? CGPoint(x: point.x, y: window.frame.height - point.y) : nil
            if pointer.location != location { pointer.location = location }
        }
    }
}

private struct Hovering: ViewModifier {
    @Environment(Pointer.self) private var pointer
    let action: (Bool) -> Void
    /// The part that isn't scrolled out of sight.
    @State private var area = CGRect.null

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { proxy in
                let all = CGRect(origin: .zero, size: proxy.size)
                let seen = proxy.bounds(of: .scrollView).map(all.intersection) ?? all
                let origin = proxy.frame(in: .global).origin
                return seen.offsetBy(dx: origin.x, dy: origin.y)
            } action: { area = $0 }
            .onChange(of: pointer.location.map(area.contains) ?? false) { _, isInside in action(isInside) }
    }
}

extension View {
    /// Like `onHover`, for views in the panel.
    func onPointer(_ action: @escaping (Bool) -> Void) -> some View {
        modifier(Hovering(action: action))
    }
}
