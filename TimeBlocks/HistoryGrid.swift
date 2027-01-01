import SwiftUI

/// As many of the last weeks as fit, as columns of days, shaded by the time spent, with the hours inside.
struct HistoryGrid: View {
    let days: [HistoryDay]
    let width: CGFloat
    @Binding var hovered: Date?
    /// Everything is drawn this much larger, for fingers.
    var scale: CGFloat = 1
    let select: (Date) -> Void

    private static let cell: CGFloat = 18
    private static let gap: CGFloat = 3
    static let height = cell * 7 + gap * 6

    private var cell: CGFloat { Self.cell * scale }
    private var gap: CGFloat { Self.gap * scale }

    var body: some View {
        let weeks = Int((width + gap) / (cell + gap))
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)!.start
        let spent = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0.spent) })

        HStack(alignment: .top, spacing: gap) {
            ForEach(0..<weeks, id: \.self) { week in
                VStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { weekday in
                        let offset = (week - weeks + 1) * 7 + weekday
                        let date = calendar.date(byAdding: .day, value: offset, to: thisWeek)!
                        if date <= today {
                            square(date, spent: spent[date] ?? 0)
                        }
                    }
                }
            }
        }
        .frame(height: Self.height * scale, alignment: .top)
    }

    private func square(_ date: Date, spent: TimeInterval) -> some View {
        let hours = Int((spent / 3600).rounded())
        return Button { select(date) } label: {
            RoundedRectangle(cornerRadius: 4 * scale)
                .fill(.primary.opacity(Self.shade(spent)))
                .strokeBorder(.primary.opacity(hovered == date ? 0.6 : 0), lineWidth: 1)
                .overlay {
                    if hours > 0 {
                        Text("\(hours)").font(.system(size: 10 * scale, weight: .medium).monospacedDigit())
                    }
                }
                .frame(width: cell, height: cell)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = date } else if hovered == date { hovered = nil }
        }
        .accessibilityLabel("\(HistoryDay.name(of: date, exact: true)), \(DurationText.string(spent: spent))")
    }

    private static func shade(_ spent: TimeInterval) -> Double {
        switch spent / 3600 {
        case ...0: 0.05
        case ..<1: 0.11
        case ..<3: 0.18
        case ..<5: 0.27
        default: 0.38
        }
    }
}
