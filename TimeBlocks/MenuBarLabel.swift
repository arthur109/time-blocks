import SwiftUI

/// The active task with its progress, or the next one when there is none.
struct MenuBarLabel: View {
    let store: TaskStore
    let onboarding: Onboarding
    let sync: Sync

    var body: some View {
        let store = onboarding.trial ?? store
        if onboarding.trial == nil, sync.needsSignIn {
            name
        } else if let task = store.active {
            let progress = store.progress(of: task)
            let paused = !store.isRunning(task)
            let isOvertime = store.remaining(of: task) < 0
            Image(nsImage: MenuBarImage.active(
                title: task.title, paused: paused, progress: isOvertime ? nil : progress
            ))
            .accessibilityLabel(
                "\(task.title), \(isOvertime ? "overtime" : "\(Int(progress * 100)) percent")\(paused ? ", paused" : "")"
            )
        } else if let task = store.next {
            Image(nsImage: MenuBarImage.next(title: task.title))
                .accessibilityLabel("Next, \(task.title)")
        } else {
            name
        }
    }

    private var name: some View {
        Image(nsImage: MenuBarImage.name).accessibilityLabel("Time Blocks")
    }
}

/// Menu bar labels only draw plain images and text, so what goes there is drawn into a
/// template image. macOS then tints it to suit the menu bar.
enum MenuBarImage {
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let smallFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    private static let maxTitleWidth: CGFloat = 160
    private static let barHeight: CGFloat = 3

    /// The app's name as in its icon: one word over the other, in line at the left edge. Neither
    /// has letters that go below the line.
    static let name: NSImage = {
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        let (time, blocks) = (text("Time", font: font), text("Blocks", font: font))
        let drop: CGFloat = 10
        let size = NSSize(width: ceil(blocks.size().width), height: drop + ceil(font.capHeight) + 1)
        return image(size: size) { _ in
            // The T has less space before it than the B.
            time.draw(at: NSPoint(x: 0.1, y: font.descender + drop))
            blocks.draw(at: NSPoint(x: 0, y: font.descender))
        }
    }()

    /// The name under a small "next", which mirrors the "overtime" under the active one.
    static func next(title: String) -> NSImage {
        let title = text(title)
        let next = text("next", font: smallFont)
        let nextWidth = ceil(next.size().width)
        let titleWidth = min(ceil(title.size().width), maxTitleWidth)
        let size = NSSize(width: max(titleWidth, nextWidth), height: ceil(title.size().height) + 6)
        return image(size: size) { bounds in
            title.draw(in: NSRect(
                x: (bounds.width - titleWidth) / 2, y: 0, width: titleWidth, height: ceil(title.size().height)
            ))
            let baseline = font.capHeight - font.descender + 2.5
            next.draw(at: NSPoint(x: (bounds.width - nextWidth) / 2, y: baseline + smallFont.descender))
        }
    }

    /// The name over its progress, or over "overtime" when there is no more progress. The
    /// pause symbol is part of the line of text: as tall as its capitals, on the same baseline.
    static func active(title: String, paused: Bool, progress: Double?) -> NSImage {
        let title = text(title)
        let titleSize = NSSize(width: min(ceil(title.size().width), maxTitleWidth), height: ceil(title.size().height))
        let pauseBar = NSSize(width: 2.5, height: font.capHeight)
        let pauseGap: CGFloat = 2
        let pauseWidth = paused ? pauseBar.width * 2 + pauseGap + 4 : 0
        let lineWidth = pauseWidth + titleSize.width
        let overtime = text("overtime", font: smallFont)
        let overtimeWidth = ceil(overtime.size().width)
        let lineBottom: CGFloat = progress == nil ? 6 : barHeight + 2

        let size = NSSize(
            width: max(lineWidth, progress == nil ? overtimeWidth : 44), height: titleSize.height + lineBottom
        )
        return image(size: size) { bounds in
            let start = (bounds.width - lineWidth) / 2
            NSColor.black.setFill()
            if paused {
                let baseline = lineBottom - font.descender
                for x in [start, start + pauseBar.width + pauseGap] {
                    NSBezierPath(
                        roundedRect: NSRect(origin: NSPoint(x: x, y: baseline), size: pauseBar),
                        xRadius: 0.75, yRadius: 0.75
                    ).fill()
                }
            }
            title.draw(in: NSRect(origin: NSPoint(x: start + pauseWidth, y: lineBottom), size: titleSize))

            if let progress {
                // As wide as what is seen of the name, unless that is very short or cut off.
                let ink = title.size().width > maxTitleWidth || lineWidth < bounds.width
                    ? nil : CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(title), .useGlyphPathBounds)
                let left = paused ? 0 : max((ink?.minX ?? 0) - RowSize.roundEnd, 0)
                let right = ink.map { min(pauseWidth + $0.maxX + RowSize.roundEnd, bounds.width) } ?? bounds.width
                let track = NSRect(x: left, y: 0, width: right - left, height: barHeight)
                let capsule = NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2)
                NSColor.black.withAlphaComponent(0.25).setFill()
                capsule.fill()
                capsule.addClip()
                NSColor.black.setFill()
                let filled = ProgressBar.filled(progress, of: track.width, height: barHeight)
                NSRect(x: track.minX, y: 0, width: filled, height: barHeight).fill()
            } else {
                // Its baseline is at the bottom, because it has no letters that go below.
                overtime.draw(at: NSPoint(x: (bounds.width - overtimeWidth) / 2, y: smallFont.descender + 0.5))
            }
        }
    }

    private static func text(_ string: String, font: NSFont = font, alpha: CGFloat = 1) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: string, attributes: [
            .font: font,
            .foregroundColor: NSColor.black.withAlphaComponent(alpha),
            .paragraphStyle: paragraph,
        ])
    }

    private static func image(size: NSSize, draw: @escaping (NSRect) -> Void) -> NSImage {
        let image = NSImage(size: size, flipped: false) { bounds in
            draw(bounds)
            return true
        }
        image.isTemplate = true
        return image
    }
}
