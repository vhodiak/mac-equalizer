// Renders the app icon into an .iconset folder (then `iconutil -c icns`).
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS icon grid: ~10% margin, continuous-corner rounded square.
    let inset = s * 0.1
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)

    NSGraphicsContext.current?.cgContext.setShadow(offset: CGSize(width: 0, height: -s * 0.01),
                                                   blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    NSGradient(colors: [NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.24, alpha: 1),
                        NSColor(calibratedRed: 0.22, green: 0.13, blue: 0.42, alpha: 1)])!
        .draw(in: shape, angle: 90)
    NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: 0, color: nil)

    // Ten EQ bars with a smile curve, cyan-to-magenta gradient.
    let gains: [CGFloat] = [0.70, 0.62, 0.48, 0.36, 0.30, 0.32, 0.40, 0.52, 0.64, 0.74]
    let area = tile.insetBy(dx: tile.width * 0.14, dy: tile.height * 0.17)
    let slot = area.width / CGFloat(gains.count)
    let barWidth = slot * 0.52
    let barGradient = NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.95, alpha: 1),
                                          NSColor(calibratedRed: 0.95, green: 0.35, blue: 0.85, alpha: 1)])!
    for (i, g) in gains.enumerated() {
        let x = area.minX + CGFloat(i) * slot + (slot - barWidth) / 2
        let bar = NSRect(x: x, y: area.minY, width: barWidth, height: area.height * g)
        barGradient.draw(in: NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2), angle: 90)
    }

    // Response curve over the bars.
    let curve = NSBezierPath()
    for (i, g) in gains.enumerated() {
        let p = NSPoint(x: area.minX + (CGFloat(i) + 0.5) * slot, y: area.minY + area.height * g + s * 0.035)
        if i == 0 { curve.move(to: p) } else {
            let prev = curve.currentPoint
            let mid = NSPoint(x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2)
            curve.curve(to: mid, controlPoint1: NSPoint(x: (prev.x + mid.x) / 2, y: prev.y),
                        controlPoint2: NSPoint(x: (prev.x + mid.x) / 2, y: mid.y))
            curve.line(to: p)
        }
    }
    curve.lineWidth = max(1, s * 0.018)
    curve.lineCapStyle = .round
    NSColor.white.withAlphaComponent(0.9).setStroke()
    curve.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(size: base * scale).write(to: output.appendingPathComponent(name))
    }
}
print("Wrote \(output.path)")
