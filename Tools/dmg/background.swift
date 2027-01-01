// Draws what is behind the icons in the disk image's window: an arrow from the app to the
// Applications folder. With a picture there, Finder always writes the names in black, also in
// dark mode, so this is light in both.
//   swift background.swift <out.tiff>
import AppKit

// In points from the top left, the same as in layout.py.
let middle = CGPoint(x: 280, y: 140)
// Much larger than the window, so nothing ends when someone makes that larger.
let size = CGSize(width: 1600, height: 1000)

let pictures = [1, 2].map { scale in
    let picture = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    // Points, so that Finder takes the larger one as the same picture for Retina screens.
    picture.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
    // Dark enough for the white icon to stand out.
    NSColor(white: 0.91, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()

    let style = NSImage.SymbolConfiguration(pointSize: 40, weight: .medium)
        .applying(.init(paletteColors: [NSColor(white: 0.62, alpha: 1)]))
    let arrow = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: nil)!.withSymbolConfiguration(style)!
    arrow.draw(in: CGRect(
        x: middle.x - arrow.size.width / 2, y: size.height - middle.y - arrow.size.height / 2,
        width: arrow.size.width, height: arrow.size.height
    ))
    return picture
}
try NSBitmapImageRep.tiffRepresentationOfImageReps(in: pictures, using: .lzw, factor: 0)!
    .write(to: URL(filePath: CommandLine.arguments[1]))
