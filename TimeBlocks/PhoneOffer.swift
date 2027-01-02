import CoreImage.CIFilterBuiltins
import SwiftUI

/// Now and then tells people on the Mac that there is an iPhone app, between the two buttons
/// under the list. Not anymore once they have it.
@Observable
final class PhoneOffer {
    /// Where to get the iPhone app. Nothing shows until there is such a place.
    static let link: URL? = nil
    /// For dev mode, until then.
    private static let placeholder = URL(string: "https://testflight.apple.com")!

    /// On about one in this many openings of the panel.
    private static let rarity = 3

    private let hasPhone: () -> Bool
    private var isDue = PhoneOffer.isDueNext
    /// Dev mode shows it to whoever has an iPhone, too.
    private var isForced = false
    private(set) var isPanelOpen = false

    var isShown: Bool { isForced || (isDue && !hasPhone()) }
    var link: URL { Self.link ?? Self.placeholder }

    private static var isDueNext: Bool { link != nil && Int.random(in: 0..<rarity) == 0 }

    init(hasPhone: @escaping () -> Bool) {
        self.hasPhone = hasPhone
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard window?.level == .popUpMenu else { return }
                    self?.panelChanged(isOpen: name == NSWindow.didBecomeKeyNotification)
                }
            }
        }
    }

    /// Decided once the panel is gone, so it is right from the first moment it opens.
    private func panelChanged(isOpen: Bool) {
        isPanelOpen = isOpen
        guard !isOpen else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !isPanelOpen else { return }
            isDue = Self.isDueNext
            isForced = false
        }
    }

    /// For dev mode, the next time the panel opens.
    func showNext() { isForced = true }
}

/// A light passes over the words every few seconds while the panel is open.
struct PhoneOfferButton: View {
    let isPanelOpen: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPast = false

    private static let light: CGFloat = 50

    var body: some View {
        Button(action: action) {
            text
                .foregroundStyle(.secondary)
                .overlay {
                    text.foregroundStyle(.primary).mask(alignment: .leading) {
                        GeometryReader { proxy in
                            LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.light)
                                .offset(x: isPast ? proxy.size.width : -Self.light)
                        }
                    }
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .task(id: isPanelOpen && !reduceMotion) {
            guard isPanelOpen, !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                isPast = false
                // Back at the start before it sets off again.
                try? await Task.sleep(for: .milliseconds(50))
                withAnimation(.easeInOut(duration: 1.3)) { isPast = true }
                try? await Task.sleep(for: .seconds(3.2))
            }
        }
    }

    private var text: some View {
        Text("Get on iPhone!").font(.system(size: 13)).fixedSize()
    }
}

/// The code to scan with the iPhone. Clicking it opens the same page here.
struct PhoneView: View {
    let link: URL
    let back: () -> Void
    @Environment(\.openURL) private var openURL

    /// The links are short enough for 29 modules, so each is 5 whole points and stays crisp.
    private static let code: CGFloat = 145
    /// Four modules. Cameras find the code less easily with less empty space around it.
    private static let margin: CGFloat = 20
    /// Makes the code as far from the back button as from the sides.
    private static let gap: CGFloat = 8

    static let size = CGSize(width: code + 2 * margin, height: IconButton.barHeight + gap + code + margin)

    var body: some View {
        VStack(spacing: Self.gap) {
            IconButton(title: "Back", symbol: "chevron.left", size: 13, edge: .leading, action: back)
                .keyboardShortcut(.cancelAction)
                // In line with the code.
                .padding(.horizontal, Self.margin - PanelView.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: IconButton.barHeight)
            Button { openURL(link) } label: {
                QRCode(text: link.absoluteString)
                    .frame(width: Self.code, height: Self.code)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Get on iPhone")
        }
    }
}

/// Only the modules, in the color of text, so it is light on dark in dark mode.
private struct QRCode: View {
    private let image: CGImage?

    init(text: String) {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        let modules = CIFilter.falseColor()
        modules.inputImage = filter.outputImage
        modules.color0 = .black
        modules.color1 = .clear
        // Without the empty module the generator leaves on every side.
        image = modules.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent.insetBy(dx: 1, dy: 1)) }
    }

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .renderingMode(.template)
                .interpolation(.none)
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }
}
