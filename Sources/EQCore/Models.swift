import Foundation

public enum FilterType: String, Codable, CaseIterable, Sendable, Identifiable {
    case peak
    case lowShelf
    case highShelf
    case lowPass
    case highPass

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .peak: return "Peak"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .lowPass: return "Low Pass"
        case .highPass: return "High Pass"
        }
    }

    /// Whether the gain parameter has any effect for this filter type.
    public var usesGain: Bool {
        switch self {
        case .peak, .lowShelf, .highShelf: return true
        case .lowPass, .highPass: return false
        }
    }
}

public struct EQBand: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var type: FilterType
    /// Centre / corner frequency in Hz.
    public var frequency: Double
    /// Gain in dB (ignored by pass filters).
    public var gain: Double
    /// Quality factor (bandwidth).
    public var q: Double
    public var isEnabled: Bool

    public init(id: UUID = UUID(), type: FilterType = .peak, frequency: Double,
                gain: Double = 0, q: Double = 1.41, isEnabled: Bool = true) {
        self.id = id
        self.type = type
        self.frequency = frequency
        self.gain = gain
        self.q = q
        self.isEnabled = isEnabled
    }
}

public struct EQPreset: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var preamp: Double
    public var bands: [EQBand]
    public var isBuiltIn: Bool

    public init(id: UUID = UUID(), name: String, preamp: Double = 0,
                bands: [EQBand], isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.preamp = preamp
        self.bands = bands
        self.isBuiltIn = isBuiltIn
    }
}

public enum EQLimits {
    public static let maxBands = 16
    public static let gainRange: ClosedRange<Double> = -12...12
    public static let preampRange: ClosedRange<Double> = -24...6
    public static let frequencyRange: ClosedRange<Double> = 20...20_000
    public static let qRange: ClosedRange<Double> = 0.1...10
}

public extension EQPreset {
    /// Standard ISO octave centres for a 10-band graphic EQ.
    static let tenBandFrequencies: [Double] = [31, 62, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    /// Builds a 10-band preset from 10 gain values (dB).
    /// The outer bands are shelves, the inner ones are peaks.
    static func tenBand(name: String, gains: [Double], preamp: Double = 0,
                        builtIn: Bool = true, id: UUID = UUID()) -> EQPreset {
        precondition(gains.count == tenBandFrequencies.count)
        let bands = zip(tenBandFrequencies, gains).enumerated().map { index, pair -> EQBand in
            let type: FilterType
            switch index {
            case 0: type = .lowShelf
            case tenBandFrequencies.count - 1: type = .highShelf
            default: type = .peak
            }
            return EQBand(type: type, frequency: pair.0, gain: pair.1, q: type == .peak ? 1.41 : 0.71)
        }
        return EQPreset(id: id, name: name, preamp: preamp, bands: bands, isBuiltIn: builtIn)
    }

    // Stable IDs so device profiles keep pointing at the same built-ins across launches.
    static let flatID = UUID(uuidString: "00000000-0000-0000-0000-00000000F1A7")!

    static let builtIns: [EQPreset] = [
        .tenBand(name: "Flat", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0], id: flatID),
        .tenBand(name: "Bass Boost", gains: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0], preamp: -6,
                 id: UUID(uuidString: "00000000-0000-0000-0000-000000000B05")!),
        .tenBand(name: "Treble Boost", gains: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6], preamp: -6,
                 id: UUID(uuidString: "00000000-0000-0000-0000-000000007EB1")!),
        .tenBand(name: "Vocal", gains: [-2, -2, -1, 1, 3, 4, 3, 1, 0, -1], preamp: -4,
                 id: UUID(uuidString: "00000000-0000-0000-0000-0000000000CA")!),
        .tenBand(name: "Loudness", gains: [5, 4, 2, 0, -1, -1, 0, 2, 4, 5], preamp: -5,
                 id: UUID(uuidString: "00000000-0000-0000-0000-00000000100D")!),
        .tenBand(name: "Rock", gains: [4, 3, 2, 0, -1, -1, 1, 3, 4, 4], preamp: -4,
                 id: UUID(uuidString: "00000000-0000-0000-0000-00000000B0CC")!),
        .tenBand(name: "Electronic", gains: [5, 4, 1, 0, -2, 1, 0, 1, 4, 5], preamp: -5,
                 id: UUID(uuidString: "00000000-0000-0000-0000-00000000E1EC")!),
        .tenBand(name: "Podcast / Speech", gains: [-6, -4, -1, 0, 2, 3, 3, 2, 0, -2], preamp: -3,
                 id: UUID(uuidString: "00000000-0000-0000-0000-000000005BEE")!),
    ]

    /// Combined magnitude response in dB (including preamp) at `frequency`.
    func responseDB(at frequency: Double, sampleRate: Double = 48_000) -> Double {
        bands.reduce(preamp) { acc, band in
            acc + BiquadCoefficients(band: band, sampleRate: sampleRate)
                .magnitudeDB(at: frequency, sampleRate: sampleRate)
        }
    }

    /// Highest point of the response curve, useful for suggesting a preamp that avoids clipping.
    func peakGainDB(sampleRate: Double = 48_000) -> Double {
        var peak = -Double.infinity
        var f = 20.0
        while f <= 20_000 {
            peak = max(peak, responseDB(at: f, sampleRate: sampleRate) - preamp)
            f *= 1.03
        }
        return peak
    }
}
