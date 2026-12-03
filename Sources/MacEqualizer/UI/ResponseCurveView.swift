import EQCore
import SwiftUI

/// Draws the combined response of the bands (20 Hz–20 kHz, log scale), excluding preamp.
struct ResponseCurveView: View {
    let preset: EQPreset
    private let dbRange = 15.0

    var body: some View {
        Canvas { context, size in
            // 0 dB line
            var zero = Path()
            zero.move(to: CGPoint(x: 0, y: size.height / 2))
            zero.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(zero, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            let points = 160
            let logMin = log10(20.0), logMax = log10(20_000.0)
            var curve = Path()
            for i in 0...points {
                let t = Double(i) / Double(points)
                let f = pow(10, logMin + t * (logMax - logMin))
                // Bands only: the curve lines up with the sliders; preamp is shown separately.
                let db = max(min(preset.responseDB(at: f) - preset.preamp, dbRange), -dbRange)
                let p = CGPoint(x: t * size.width, y: size.height / 2 * (1 - db / dbRange))
                if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            fill.addLine(to: CGPoint(x: 0, y: size.height / 2))
            fill.closeSubpath()
            context.fill(fill, with: .color(.accentColor.opacity(0.12)))
            context.stroke(curve, with: .color(.accentColor.opacity(0.8)), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}
