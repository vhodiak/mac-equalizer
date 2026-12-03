import Foundation

/// Sharable preset file (`.eqpreset`, JSON).
public enum PresetFile {
    public static let fileExtension = "eqpreset"
    static let formatID = "mac-equalizer-preset"

    struct Envelope: Codable {
        var format: String
        var version: Int
        var preset: EQPreset
    }

    public enum ImportError: LocalizedError {
        case unrecognized

        public var errorDescription: String? {
            "This file is neither an Equalizer preset (.eqpreset) nor an AutoEQ ParametricEQ.txt profile."
        }
    }

    public static func export(_ preset: EQPreset) throws -> Data {
        var copy = preset
        copy.isBuiltIn = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Envelope(format: formatID, version: 1, preset: copy))
    }

    /// Reads an `.eqpreset` file, or falls back to AutoEQ text.
    /// The result always gets a fresh ID and is marked as a user preset.
    public static func importPreset(from data: Data, suggestedName: String) throws -> EQPreset {
        var preset: EQPreset
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.format == formatID {
            preset = envelope.preset
        } else if let text = String(data: data, encoding: .utf8),
                  let parsed = try? AutoEQ.parsePreset(text, name: suggestedName) {
            preset = parsed
        } else {
            throw ImportError.unrecognized
        }
        preset.id = UUID()
        preset.isBuiltIn = false
        preset.bands = Array(preset.bands.prefix(EQLimits.maxBands))
        if preset.name.trimmingCharacters(in: .whitespaces).isEmpty { preset.name = suggestedName }
        return preset
    }
}
