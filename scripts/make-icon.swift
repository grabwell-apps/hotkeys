// Draws the app icon (our own design: a raised keycap carrying a four-pointed star, the Hyper key) into an .iconset.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let tile = NSBezierPath(roundedRect: NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8), xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(red: 0.98, green: 0.55, blue: 0.20, alpha: 1), NSColor(red: 0.85, green: 0.20, blue: 0.45, alpha: 1)])!
        .draw(in: tile, angle: -60)
    // Keycap: a darker base and a lighter, slightly smaller top.
    let base = NSRect(x: s * 0.22, y: s * 0.2, width: s * 0.56, height: s * 0.56)
    NSColor(white: 0, alpha: 0.18).setFill()
    NSBezierPath(roundedRect: base.offsetBy(dx: 0, dy: -s * 0.025), xRadius: s * 0.09, yRadius: s * 0.09).fill()
    NSColor(white: 0.96, alpha: 1).setFill()
    NSBezierPath(roundedRect: base, xRadius: s * 0.09, yRadius: s * 0.09).fill()
    let top = base.insetBy(dx: s * 0.05, dy: s * 0.05).offsetBy(dx: 0, dy: s * 0.02)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: top, xRadius: s * 0.06, yRadius: s * 0.06).fill()
    // Four-pointed star in the middle of the cap.
    let c = NSPoint(x: top.midX, y: top.midY), r = top.width * 0.34, w = r * 0.28
    let star = NSBezierPath()
    for i in 0..<8 {
        let a = CGFloat(i) * .pi / 4 + .pi / 2
        let len = i % 2 == 0 ? r : w
        let p = NSPoint(x: c.x + cos(a) * len, y: c.y + sin(a) * len)
        i == 0 ? star.move(to: p) : star.line(to: p)
    }
    star.close()
    NSGradient(colors: [NSColor(red: 0.98, green: 0.50, blue: 0.18, alpha: 1), NSColor(red: 0.85, green: 0.20, blue: 0.45, alpha: 1)])!
        .draw(in: star, angle: -60)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
