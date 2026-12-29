import SwiftUI

/// How much of the task's time has passed.
struct ProgressBar: View {
    static let height: CGFloat = 2.5
    let value: Double

    var body: some View {
        Capsule()
            .fill(.quaternary)
            .overlay {
                GeometryReader { proxy in
                    Rectangle()
                        .fill(.secondary)
                        .frame(width: proxy.size.width * value)
                        .animation(.linear(duration: 1), value: value)
                }
            }
            .clipShape(.capsule)
            .frame(height: Self.height)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue("\(Int(value * 100)) percent")
    }
}
