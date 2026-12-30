import SwiftUI

/// How a row grows to show a name that would be cut off.
struct RowExpansion: Equatable {
    static let rowHeight: CGFloat = 35
    static let line: CGFloat = 16
    static let markWidth: CGFloat = 22
    static let gap: CGFloat = 8
    private static let belowGap: CGFloat = 4
    /// Inside the panel's and the row's own margins.
    private static let contentWidth: CGFloat = 260 - 2 * (PanelView.inset + 10)

    let lines: Int
    /// The time and buttons keep their place unless the name needs their room.
    let trailingIsBelow: Bool

    var trailingOffset: CGFloat { trailingIsBelow ? CGFloat(lines) * Self.line + Self.belowGap : 0 }
    var height: CGFloat {
        (trailingIsBelow ? trailingOffset + Self.line : CGFloat(lines) * Self.line)
            + Self.rowHeight - Self.line
    }

    /// Nil when the name fits.
    init?(title: String, trailingWidth: CGFloat) {
        let full = Self.contentWidth - Self.markWidth
        let beside = full - trailingWidth - Self.gap
        guard Self.width(of: title) > beside else { return nil }
        let linesBeside = beside >= 90 ? Self.lines(of: title, width: beside) : .max
        trailingIsBelow = linesBeside > 3
        lines = trailingIsBelow ? Self.lines(of: title, width: full) : linesBeside
    }

    static func width(of text: String, size: CGFloat = 13) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        return ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }

    private static func lines(of text: String, width: CGFloat) -> Int {
        let bounds = NSAttributedString(string: text, attributes: [.font: font]).boundingRect(
            // A little less than there is, so rounding never cuts off a word.
            with: NSSize(width: width - 1, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return max(1, Int((bounds.height / line).rounded()))
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
}

/// The shape of every task row: a mark at the top left, the name, and the time and buttons
/// at the right.
struct ExpandingRow<Mark: View, Trailing: View>: View {
    let title: String
    let titleStyle: HierarchicalShapeStyle
    let expansion: RowExpansion?
    let markWidth: CGFloat
    let trailingWidth: CGFloat
    @ViewBuilder let mark: Mark
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(title)
                .foregroundStyle(titleStyle)
                .lineLimit(expansion?.lines ?? 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, markWidth)
                .padding(.trailing, expansion?.trailingIsBelow == true ? 0 : trailingWidth + RowExpansion.gap)

            mark.frame(width: markWidth, height: RowExpansion.line, alignment: .leading)

            trailing
                .fixedSize()
                .frame(height: RowExpansion.line)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(y: expansion?.trailingOffset ?? 0)
        }
        .font(.system(size: 13).monospacedDigit())
        .padding(.horizontal, 10)
        .padding(.vertical, (RowExpansion.rowHeight - RowExpansion.line) / 2)
        .frame(height: expansion?.height ?? RowExpansion.rowHeight, alignment: .top)
        .contentShape(.rect)
    }
}

/// Highlights the row under the pointer, and shows a cut off name in full once the pointer
/// has rested there. Both end as soon as it leaves.
private struct RowHover: ViewModifier {
    let id: UUID
    @Binding var hovered: UUID?
    @Binding var expanded: UUID?
    @State private var expanding: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.onHover { inside in
            expanding?.cancel()
            withAnimation(.quick) {
                if inside {
                    hovered = id
                } else {
                    if hovered == id { hovered = nil }
                    if expanded == id { expanded = nil }
                }
            }
            guard inside else { return }
            expanding = Task {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                withAnimation(.quick) { expanded = id }
            }
        }
        .onDisappear { expanding?.cancel() }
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
    func rowHover(_ id: UUID, hovered: Binding<UUID?>, expanded: Binding<UUID?>) -> some View {
        modifier(RowHover(id: id, hovered: hovered, expanded: expanded))
    }

    /// Its corners share their center with the panel's.
    func rowHighlight(_ isHighlighted: Bool) -> some View {
        background {
            if isHighlighted {
                SelectionMaterial(cornerRadius: PanelView.cornerRadius - PanelView.inset)
            }
        }
    }
}
