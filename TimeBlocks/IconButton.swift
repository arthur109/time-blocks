import SwiftUI

/// A plain icon whose visible edge, not its frame, lines up with the text around it.
struct IconButton: View {
    /// Of every bar with these buttons, so they stay where they are from screen to screen.
    static let barHeight: CGFloat = 36

    let title: String
    let symbol: String
    let size: CGFloat
    let edge: HorizontalEdge
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconLabel(symbol: symbol, size: size, edge: edge)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
    }
}

/// The icon itself, for buttons and menus.
struct IconLabel: View {
    let symbol: String
    let size: CGFloat
    let edge: HorizontalEdge

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .medium))
            .offset(x: edge == .leading ? -blankEdge : blankEdge)
            .frame(width: 28, height: 28, alignment: edge == .leading ? .leading : .trailing)
            .contentShape(.rect)
    }

    /// Blank space the symbol leaves on the aligned side, measured from the rendered
    /// symbols at the sizes used here.
    private var blankEdge: CGFloat {
        switch symbol {
        case "chevron.left": 0.8
        case "plus": 1.9
        case "play.fill": 0.2
        case "pause.fill": 1.5
        default: 0
        }
    }
}
