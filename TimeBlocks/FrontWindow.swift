import AppKit
import ScreenCaptureKit

/// The window the person is using, with a picture that only exists in memory.
nonisolated struct FrontWindow {
    let app: String
    let bundle: String
    let title: String
    let picture: CGImage?

    /// Nil without one. Only call this with `ScreenAccess`, or macOS asks for it.
    static func current() async -> FrontWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current,
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = frontWindow(of: app.processIdentifier, in: content.windows) else { return nil }
        return FrontWindow(
            app: app.localizedName ?? "", bundle: app.bundleIdentifier ?? "",
            title: String((window.title ?? "").prefix(200)), picture: await picture(of: window)
        )
    }

    private static func frontWindow(of pid: pid_t, in windows: [SCWindow]) -> SCWindow? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        // From front to back. Small ones are tooltips, palettes and the like.
        let front = (list as? [[CFString: Any]] ?? []).compactMap { $0[kCGWindowNumber] as? CGWindowID }
        let own = windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0
                && $0.frame.width >= 300 && $0.frame.height >= 200
        }
        return front.lazy.compactMap { id in own.first { $0.windowID == id } }.first ?? own.first
    }

    private static func picture(of window: SCWindow) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = CGSize(
            width: filter.contentRect.width * Double(filter.pointPixelScale),
            height: filter.contentRect.height * Double(filter.pointPixelScale)
        )
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, 1536 / max(size.width, size.height))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width * scale)
        configuration.height = Int(size.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
