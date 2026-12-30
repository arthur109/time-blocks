import SwiftUI

/// Sizes of the rows with a task's name and time. The panel gets as wide as the longest name
/// needs. Names that don't fit even then continue on more lines.
enum RowSize {
    static let height: CGFloat = 35
    static let line: CGFloat = 16
    static let markWidth: CGFloat = 22
    static let gap: CGFloat = 8
    static let panelWidths: ClosedRange<CGFloat> = 260...390
    /// The panel's and the row's own margins.
    static let margins: CGFloat = 2 * (PanelView.inset + 10)

    private static var widths: [String: CGFloat] = [:]
    private static var lineCounts: [String: Int] = [:]

    /// The panel's width for these rows, each with a name and what it needs beside it.
    static func panelWidth(for rows: [(title: String, trailingWidth: CGFloat)]) -> CGFloat {
        let widest = rows.map { nameSpace(width(of: $0.title) + 1, trailingWidth: $0.trailingWidth) }.max() ?? 0
        return min(max(widest, panelWidths.lowerBound), panelWidths.upperBound)
    }

    private static func nameSpace(_ name: CGFloat, trailingWidth: CGFloat) -> CGFloat {
        margins + markWidth + name + gap + trailingWidth
    }

    static func height(of title: String, trailingWidth: CGFloat, panelWidth: CGFloat) -> CGFloat {
        CGFloat(lines(of: title, trailingWidth: trailingWidth, panelWidth: panelWidth) - 1) * line + height
    }

    static func lines(of title: String, trailingWidth: CGFloat, panelWidth: CGFloat) -> Int {
        // A little less than there is, so rounding never cuts off a word.
        let width = panelWidth - nameSpace(1, trailingWidth: trailingWidth)
        if Self.width(of: title) <= width + 1 { return 1 }
        let key = "\(width) \(title)"
        if let known = lineCounts[key] { return known }
        let bounds = NSAttributedString(string: title, attributes: [.font: font(size: 13)]).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let count = max(1, Int((bounds.height / line).rounded()))
        lineCounts[key] = count
        return count
    }

    static func width(of text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular) -> CGFloat {
        let key = "\(size) \(weight.rawValue) \(text)"
        if let known = widths[key] { return known }
        let font = font(size: size, weight: weight)
        let width = ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
        // Running clocks would add to this forever.
        if widths.count > 2000 { widths = [:] }
        widths[key] = width
        return width
    }

    private static func font(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

/// The shape of every task row: a mark at the top left, the name, and the time at the right.
struct Row<Mark: View, Trailing: View>: View {
    let title: String
    let titleStyle: HierarchicalShapeStyle
    let showsMark: Bool
    /// The most room the trailing part ever takes, so a name never wraps differently.
    let trailingWidth: CGFloat
    let panelWidth: CGFloat
    @ViewBuilder let mark: Mark
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let markWidth = showsMark ? RowSize.markWidth : 0
        ZStack(alignment: .topLeading) {
            Text(title)
                .foregroundStyle(titleStyle)
                .lineLimit(RowSize.lines(of: title, trailingWidth: trailingWidth, panelWidth: panelWidth))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, markWidth)
                .padding(.trailing, RowSize.markWidth - markWidth + RowSize.gap + trailingWidth)

            mark.frame(width: markWidth, height: RowSize.line, alignment: .leading)

            trailing
                .fixedSize()
                .frame(height: RowSize.line)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 13).monospacedDigit())
        .padding(.horizontal, 10)
        .padding(.vertical, (RowSize.height - RowSize.line) / 2)
        .frame(
            height: RowSize.height(of: title, trailingWidth: trailingWidth, panelWidth: panelWidth), alignment: .top
        )
        .contentShape(.rect)
    }
}

/// What a menu shows behind an item while its submenu is open.
private struct SelectionMaterial: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .selection
        view.isEmphasized = false
        view.blendingMode = .withinWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension View {
    func rowHover(_ id: UUID, hovered: Binding<UUID?>) -> some View {
        onPointer { inside in
            if inside { hovered.wrappedValue = id } else if hovered.wrappedValue == id { hovered.wrappedValue = nil }
        }
    }

    /// There at once and gone at once, as in a menu. Its corners share their center with the
    /// panel's.
    func rowHighlight(_ isHighlighted: Bool) -> some View {
        background {
            SelectionMaterial(cornerRadius: PanelView.cornerRadius - PanelView.inset)
                .opacity(isHighlighted ? 1 : 0)
                .animation(nil, value: isHighlighted)
        }
    }
}
