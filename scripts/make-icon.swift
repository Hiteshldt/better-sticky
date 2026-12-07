// Draws the app icon into an .iconset folder: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    // Background tile
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let tileShadow = NSShadow()
    tileShadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    tileShadow.shadowOffset = NSSize(width: 0, height: -12)
    tileShadow.shadowBlurRadius = 28
    tileShadow.set()
    color(0x2A2F3B).setFill()
    tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x3A4152), ending: color(0x1D2129))!.draw(in: tile, angle: -90)

    // The sticky note, slightly tilted, with a folded corner
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 500)
    ctx.rotate(by: -6 * .pi / 180)
    let s: CGFloat = 250, fold: CGFloat = 92
    let note = NSBezierPath()
    note.move(to: NSPoint(x: -s, y: s))
    note.line(to: NSPoint(x: s, y: s))
    note.line(to: NSPoint(x: s, y: -s + fold))
    note.line(to: NSPoint(x: s - fold, y: -s))
    note.line(to: NSPoint(x: -s, y: -s))
    note.close()

    NSGraphicsContext.saveGraphicsState()
    let noteShadow = NSShadow()
    noteShadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
    noteShadow.shadowOffset = NSSize(width: 0, height: -14)
    noteShadow.shadowBlurRadius = 30
    noteShadow.set()
    color(0xFFD94A).setFill()
    note.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xFFEA8A), ending: color(0xFFD23F))!.draw(in: note, angle: -90)

    // Top bar
    NSGraphicsContext.saveGraphicsState()
    note.addClip()
    color(0xE8B400, 0.28).setFill()
    NSRect(x: -s, y: s - 78, width: 2 * s, height: 78).fill()
    NSGraphicsContext.restoreGraphicsState()

    // Folded corner
    let corner = NSBezierPath()
    corner.move(to: NSPoint(x: s, y: -s + fold))
    corner.line(to: NSPoint(x: s - fold, y: -s))
    corner.line(to: NSPoint(x: s - fold, y: -s + fold))
    corner.close()
    color(0xD9A400).setFill()
    corner.fill()

    // Checklist: one ticked, two open
    let ink = color(0x6B5200, 0.75)
    for (i, y) in [CGFloat(95), 5, -85].enumerated() {
        let box = NSBezierPath(roundedRect: NSRect(x: -190, y: y - 26, width: 52, height: 52), xRadius: 12, yRadius: 12)
        box.lineWidth = 11
        ink.setStroke()
        box.stroke()
        if i == 0 {
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: -178, y: y + 2))
            tick.line(to: NSPoint(x: -162, y: y - 14))
            tick.line(to: NSPoint(x: -132, y: y + 24))
            tick.lineWidth = 13
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            color(0xE2574C).setStroke()
            tick.stroke()
        }
        let width: CGFloat = i == 2 ? 170 : 250
        let bar = NSBezierPath(roundedRect: NSRect(x: -110, y: y - 13, width: width, height: 26), xRadius: 13, yRadius: 13)
        (i == 0 ? color(0x6B5200, 0.35) : ink).setFill()
        bar.fill()
    }
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]
for (name, px) in sizes {
    try! render(px).write(to: out.appendingPathComponent("\(name).png"))
}
