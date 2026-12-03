import Foundation

/// Normalized biquad coefficients (a0 == 1).
/// Formulas from Robert Bristow-Johnson's "Audio EQ Cookbook".
public struct BiquadCoefficients: Equatable, Sendable {
    public var b0: Double
    public var b1: Double
    public var b2: Double
    public var a1: Double
    public var a2: Double

    public static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    public init(band: EQBand, sampleRate: Double) {
        guard band.isEnabled, sampleRate > 0 else {
            self = .identity
            return
        }
        // Keep the centre frequency safely below Nyquist.
        let f0 = min(max(band.frequency, 10), sampleRate * 0.49)
        let q = max(band.q, 0.05)
        let A = pow(10, band.gain / 40)
        let w0 = 2 * Double.pi * f0 / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let alpha = sinw / (2 * q)

        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0

        switch band.type {
        case .peak:
            if abs(band.gain) < 0.001 { self = .identity; return }
            b0 = 1 + alpha * A
            b1 = -2 * cosw
            b2 = 1 - alpha * A
            a0 = 1 + alpha / A
            a1 = -2 * cosw
            a2 = 1 - alpha / A
        case .lowShelf:
            if abs(band.gain) < 0.001 { self = .identity; return }
            let sqA = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cosw + sqA)
            b1 = 2 * A * ((A - 1) - (A + 1) * cosw)
            b2 = A * ((A + 1) - (A - 1) * cosw - sqA)
            a0 = (A + 1) + (A - 1) * cosw + sqA
            a1 = -2 * ((A - 1) + (A + 1) * cosw)
            a2 = (A + 1) + (A - 1) * cosw - sqA
        case .highShelf:
            if abs(band.gain) < 0.001 { self = .identity; return }
            let sqA = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cosw + sqA)
            b1 = -2 * A * ((A - 1) + (A + 1) * cosw)
            b2 = A * ((A + 1) + (A - 1) * cosw - sqA)
            a0 = (A + 1) - (A - 1) * cosw + sqA
            a1 = 2 * ((A - 1) - (A + 1) * cosw)
            a2 = (A + 1) - (A - 1) * cosw - sqA
        case .lowPass:
            b0 = (1 - cosw) / 2
            b1 = 1 - cosw
            b2 = (1 - cosw) / 2
            a0 = 1 + alpha
            a1 = -2 * cosw
            a2 = 1 - alpha
        case .highPass:
            b0 = (1 + cosw) / 2
            b1 = -(1 + cosw)
            b2 = (1 + cosw) / 2
            a0 = 1 + alpha
            a1 = -2 * cosw
            a2 = 1 - alpha
        }

        self.init(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    /// Magnitude response in dB at `frequency`.
    public func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let cos1 = cos(w), sin1 = sin(w)
        let cos2 = cos(2 * w), sin2 = sin(2 * w)
        let numRe = b0 + b1 * cos1 + b2 * cos2
        let numIm = -(b1 * sin1 + b2 * sin2)
        let denRe = 1 + a1 * cos1 + a2 * cos2
        let denIm = -(a1 * sin1 + a2 * sin2)
        let num = numRe * numRe + numIm * numIm
        let den = denRe * denRe + denIm * denIm
        guard den > 0, num > 0 else { return -120 }
        return 10 * log10(num / den)
    }
}

/// Per-channel filter memory (Transposed Direct Form II).
public struct BiquadState: Sendable {
    public var z1: Double = 0
    public var z2: Double = 0

    public init() {}

    @inline(__always)
    public mutating func process(_ x: Double, _ c: BiquadCoefficients) -> Double {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }

    public mutating func reset() { z1 = 0; z2 = 0 }
}
