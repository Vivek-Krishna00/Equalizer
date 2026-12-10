// Draws the app icon: `swift tools/make-icon.swift Resources/AppIcon.icns`
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let k = CGFloat(px) / 1024
    ctx.scaleBy(x: k, y: k)

    // Body on Apple's macOS icon grid: 824 pt square, 100 pt margin, continuous corners.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.35); shadow.shadowBlurRadius = 28; shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1).setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor(calibratedRed: 0.17, green: 0.19, blue: 0.25, alpha: 1),
                        NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1)])!.draw(in: body, angle: -90)

    // Seven faders; knob heights trace a gentle "smile" EQ.
    let gains: [CGFloat] = [0.62, 0.48, 0.30, 0.22, 0.34, 0.55, 0.70]
    let left: CGFloat = 230, step: CGFloat = 94, bottom: CGFloat = 250, top: CGFloat = 774
    var knobs: [CGPoint] = []
    for (i, g) in gains.enumerated() {
        let x = left + CGFloat(i) * step
        let track = NSBezierPath(roundedRect: CGRect(x: x - 7, y: bottom, width: 14, height: top - bottom), xRadius: 7, yRadius: 7)
        NSColor.white.withAlphaComponent(0.10).setFill(); track.fill()
        let y = bottom + g * (top - bottom)
        let lit = NSBezierPath(roundedRect: CGRect(x: x - 7, y: bottom, width: 14, height: y - bottom), xRadius: 7, yRadius: 7)
        NSColor(calibratedRed: 0.30, green: 0.85, blue: 0.72, alpha: 0.45).setFill(); lit.fill()
        knobs.append(CGPoint(x: x, y: y))
    }

    // Response curve through the knobs, glowing teal to blue.
    let curve = CGMutablePath()
    curve.move(to: knobs[0])
    for i in 1..<knobs.count {
        let a = knobs[i - 1], b = knobs[i], mid = (a.x + b.x) / 2
        curve.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
    }
    let stroked = curve.copy(strokingWithWidth: 26, lineCap: .round, lineJoin: .round, miterLimit: 10)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40, color: NSColor(calibratedRed: 0.25, green: 0.85, blue: 0.75, alpha: 0.9).cgColor)
    ctx.addPath(stroked); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [NSColor(calibratedRed: 0.30, green: 0.90, blue: 0.70, alpha: 1).cgColor,
                                   NSColor(calibratedRed: 0.30, green: 0.60, blue: 1.00, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 150, y: 0), end: CGPoint(x: 874, y: 0), options: [])
    ctx.restoreGState()

    // Knobs on top.
    for p in knobs {
        let r: CGFloat = 30
        let knob = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow(); s.shadowColor = .black.withAlphaComponent(0.5); s.shadowBlurRadius = 10; s.shadowOffset = NSSize(width: 0, height: -4); s.set()
        NSColor.white.setFill(); knob.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // Subtle top highlight.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: 100, y: 600, width: 824, height: 324), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! draw(size * scale).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
try! draw(1024).representation(using: .png, properties: [:])!.write(to: out.deletingPathExtension().appendingPathExtension("png"))
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote \(out.path)" : "iconutil failed")
