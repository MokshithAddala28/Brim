// Renders Brim's app icon: `swift Tools/make-icon.swift <out.iconset>`
// A deep-blue squircle with the notch island at the top, opened into a pill
// with small live-activity lights, and a soft glow beneath it.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824pt body centred in 1024, continuous corners.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSColor.black.setFill()
    squircle.fill()
    ctx.restoreGState()

    // Background gradient
    ctx.saveGState()
    squircle.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.18, green: 0.20, blue: 0.52, alpha: 1),
                        NSColor(srgbRed: 0.05, green: 0.06, blue: 0.16, alpha: 1)])!
        .draw(in: body, angle: -90)
    // Glow under the island
    let glow = NSGradient(colors: [NSColor(srgbRed: 0.45, green: 0.55, blue: 1, alpha: 0.55),
                                   NSColor(srgbRed: 0.45, green: 0.55, blue: 1, alpha: 0)])!
    glow.draw(fromCenter: CGPoint(x: 512, y: 640), radius: 0, toCenter: CGPoint(x: 512, y: 640), radius: 360, options: [])

    // The island: notch-shaped top that opens into a wide pill.
    let island = CGRect(x: 232, y: 560, width: 560, height: 210)
    let shape = NSBezierPath()
    let top = body.maxY, r: CGFloat = 40, br: CGFloat = 105
    shape.move(to: CGPoint(x: island.minX - r, y: top))
    shape.curve(to: CGPoint(x: island.minX, y: top - r), controlPoint1: CGPoint(x: island.minX, y: top), controlPoint2: CGPoint(x: island.minX, y: top))
    shape.line(to: CGPoint(x: island.minX, y: island.minY + br))
    shape.appendArc(withCenter: CGPoint(x: island.minX + br, y: island.minY + br), radius: br, startAngle: 180, endAngle: 270)
    shape.line(to: CGPoint(x: island.maxX - br, y: island.minY))
    shape.appendArc(withCenter: CGPoint(x: island.maxX - br, y: island.minY + br), radius: br, startAngle: 270, endAngle: 360)
    shape.line(to: CGPoint(x: island.maxX, y: top - r))
    shape.curve(to: CGPoint(x: island.maxX + r, y: top), controlPoint1: CGPoint(x: island.maxX, y: top), controlPoint2: CGPoint(x: island.maxX, y: top))
    shape.close()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 40, color: NSColor.black.withAlphaComponent(0.6).cgColor)
    NSColor.black.setFill()
    shape.fill()
    ctx.restoreGState()

    // Live-activity lights inside the island: album tile, equaliser, timer dot.
    let tile = NSBezierPath(roundedRect: CGRect(x: 296, y: 610, width: 104, height: 104), xRadius: 26, yRadius: 26)
    NSGradient(colors: [NSColor.systemPink, NSColor.systemOrange])!.draw(in: tile, angle: -45)
    let bars: [CGFloat] = [46, 86, 62, 100, 54]
    for (i, h) in bars.enumerated() {
        let x = 448 + CGFloat(i) * 30
        NSColor.white.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: CGRect(x: x, y: 662 - h / 2, width: 16, height: h), xRadius: 8, yRadius: 8).fill()
    }
    NSColor.systemGreen.setFill()
    NSBezierPath(ovalIn: CGRect(x: 650, y: 630, width: 64, height: 64)).fill()

    // Three content cards below, suggesting the opened panel.
    let cards: [(CGFloat, NSColor)] = [(232, .systemBlue), (432, .systemGreen), (632, .systemOrange)]
    for (x, c) in cards {
        let card = NSBezierPath(roundedRect: CGRect(x: x, y: 250, width: 160, height: 220), xRadius: 36, yRadius: 36)
        c.withAlphaComponent(0.22).setFill(); card.fill()
        c.withAlphaComponent(0.85).setStroke(); card.lineWidth = 6; card.stroke()
        c.setFill()
        NSBezierPath(ovalIn: CGRect(x: x + 50, y: 330, width: 60, height: 60)).fill()
    }
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let data = render(px).representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
print("wrote \(out)")
