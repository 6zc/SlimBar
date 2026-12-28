// Build-time artwork. The installed application only contains the resulting .icns.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let width = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let unit = CGFloat(width) / 1024
        context.cgContext.scaleBy(x: unit, y: unit)

        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 188, yRadius: 188)
        let top = NSColor(srgbRed: 0.24, green: 0.36, blue: 0.96, alpha: 1)
        let bottom = NSColor(srgbRed: 0.20, green: 0.12, blue: 0.66, alpha: 1)
        NSGradient(starting: bottom, ending: top)!.draw(in: tile, angle: 70)
        NSColor.white.withAlphaComponent(0.26).setStroke()
        tile.lineWidth = 8
        tile.stroke()

        // A chevron and a pair of status dots.
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: 434, y: 668))
        chevron.line(to: NSPoint(x: 278, y: 512))
        chevron.line(to: NSPoint(x: 434, y: 356))
        chevron.lineWidth = 88
        chevron.lineJoinStyle = .round
        chevron.lineCapStyle = .round
        NSColor.white.setStroke()
        chevron.stroke()
        for (x, alpha) in [(568.0, 1.0), (734.0, 0.52)] {
            NSColor.white.withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 58, y: 454, width: 116, height: 116)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
