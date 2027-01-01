import SwiftUI

/// How much of the task's time has passed.
struct ProgressBar: View {
    static let height: CGFloat = 2.5
    let value: Double
    /// How much of each end is cut off, which the progress then leaves out.
    var hiddenEnd: CGFloat = 0
    var height = Self.height

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .overlay {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(.secondary)
                        .frame(width: Self.filled(value, of: proxy.size.width, hiddenEnd: hiddenEnd, height: height))
                        .animation(.linear(duration: 1), value: value)
                }
            }
            .clipShape(.capsule)
            .frame(height: height)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue("\(Int(value * 100)) percent")
    }

    /// Starts as a dot, as less than that looks like a speck.
    static func filled(_ value: Double, of width: CGFloat, hiddenEnd: CGFloat = 0, height: CGFloat = height) -> CGFloat {
        value > 0 ? hiddenEnd + max((width - 2 * hiddenEnd) * value, min(height, width)) : 0
    }
}
