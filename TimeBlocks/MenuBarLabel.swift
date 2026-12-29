import SwiftUI

struct MenuBarLabel: View {
    let store: TaskStore

    var body: some View {
        if let task = store.active {
            let progress = store.progress(of: task)
            let paused = !store.isRunning(task)
            Image(nsImage: Self.image(title: task.title, progress: progress, paused: paused))
                .accessibilityLabel(
                    "\(task.title), \(Int(progress * 100)) percent\(paused ? ", paused" : "")"
                )
        } else {
            Image(systemName: "square.stack")
                .accessibilityLabel("Time Blocks")
        }
    }

    /// Menu bar labels only draw plain images and text, so the name and the bar under it
    /// are drawn into a template image. macOS then tints it to suit the menu bar. The pause
    /// symbol is part of the line of text: as tall as its capitals, on the same baseline.
    static func image(title: String, progress: Double, paused: Bool) -> NSImage {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .font: font,
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
        ])
        let textSize = NSSize(width: min(ceil(text.size().width), 160), height: ceil(text.size().height))
        let pauseBar = NSSize(width: 2.5, height: font.capHeight)
        let pauseGap: CGFloat = 2
        let pauseWidth = paused ? pauseBar.width * 2 + pauseGap + 4 : 0
        let lineWidth = pauseWidth + textSize.width
        let barHeight: CGFloat = 3
        let gap: CGFloat = 2

        let image = NSImage(
            size: NSSize(width: max(lineWidth, 44), height: textSize.height + gap + barHeight),
            flipped: false
        ) { bounds in
            let start = (bounds.width - lineWidth) / 2
            let lineBottom = barHeight + gap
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
            text.draw(in: NSRect(origin: NSPoint(x: start + pauseWidth, y: lineBottom), size: textSize))

            let track = NSRect(x: 0, y: 0, width: bounds.width, height: barHeight)
            let capsule = NSBezierPath(roundedRect: track, xRadius: barHeight / 2, yRadius: barHeight / 2)
            NSColor.black.withAlphaComponent(0.25).setFill()
            capsule.fill()
            capsule.addClip()
            NSColor.black.setFill()
            NSRect(x: 0, y: 0, width: bounds.width * progress, height: barHeight).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
