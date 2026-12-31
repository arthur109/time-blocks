import SwiftUI

/// The window of everything the app shows outside its panel. It never takes focus from what
/// the person is doing, not even when it is pressed.
final class FloatingPanel: NSPanel {
    private final class Content<Body: View>: NSHostingView<Body> {
        /// The first click counts, although the window never has focus.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Glass is pale and flat in a window without focus. AppKit asks this to decide, so
    /// what is shown here gets the same background as the app's panel without taking focus.
    @objc func hasKeyAppearance() -> Bool { true }

    /// As big as its content, and keeps that size. Clicks go through it until that is changed.
    init(level: NSWindow.Level, content: some View) {
        let view = Content(rootView: content)
        let size = view.fittingSize
        view.sizingOptions = []
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        contentView = view
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }
}

/// Glass gets thinner and clearer the smaller its shape is. A point without any area, far
/// below the shape, makes this one count as big as the panel, so both look the same.
nonisolated struct PanelGlass: Shape {
    enum Arrow {
        /// Pointing up, this far from the middle.
        case top(CGFloat)
        case trailing
    }

    static let arrowHeight: CGFloat = 8

    /// Nil for a capsule.
    var cornerRadius: CGFloat?
    var arrow: Arrow?
    /// From 0 to 1, from the whole size to the small one, hanging from the top.
    var shrinking: CGFloat = 0

    static let small = CGSize(width: 112, height: 38)

    var animatableData: CGFloat {
        get { shrinking }
        set { shrinking = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = rect.width + (Self.small.width - rect.width) * shrinking
        let rect = CGRect(
            x: rect.midX - width / 2, y: rect.minY,
            width: width, height: rect.height + (Self.small.height - rect.height) * shrinking
        )
        var path = cornerRadius.map { RoundedRectangle(cornerRadius: $0).path(in: rect) } ?? Capsule().path(in: rect)
        switch arrow {
        case .top(let x):
            path = path.union(Self.arrow().offsetBy(dx: rect.midX + x, dy: rect.minY))
        case .trailing:
            let arrow = Self.arrow(half: 9, radius: rect.height / 2)
            path = path.union(arrow.applying(.init(rotationAngle: .pi / 2)).offsetBy(dx: rect.maxX, dy: rect.midY))
        case nil:
            break
        }
        let point = CGPoint(x: rect.midX, y: rect.minY + 240)
        path.move(to: point)
        path.addLine(to: point)
        path.closeSubpath()
        return path
    }

    /// Flows out of the edge, which may be round itself, and has a round tip, as on a
    /// popover. Points up from zero.
    private static func arrow(half: CGFloat = 13, radius: CGFloat = .infinity) -> Path {
        let sine = half / radius
        let foot = radius.isFinite ? radius * (1 - (1 - sine * sine).squareRoot()) : 0
        let lead = half * 0.55
        let control = CGPoint(x: half - lead, y: foot - lead * sine)
        return Path { path in
            path.move(to: CGPoint(x: -half, y: foot + 1))
            path.addLine(to: CGPoint(x: -half, y: foot))
            path.addCurve(
                to: CGPoint(x: 0, y: -arrowHeight),
                control1: CGPoint(x: -control.x, y: control.y), control2: CGPoint(x: -half * 0.35, y: -arrowHeight)
            )
            path.addCurve(
                to: CGPoint(x: half, y: foot),
                control1: CGPoint(x: half * 0.35, y: -arrowHeight), control2: control
            )
            path.addLine(to: CGPoint(x: half, y: foot + 1))
            path.closeSubpath()
        }
    }
}
