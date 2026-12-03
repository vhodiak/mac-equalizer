import Foundation

/// Support for AutoEQ (github.com/jaakkopasanen/AutoEq) headphone correction profiles.
public enum AutoEQ {
    public enum ParseError: LocalizedError, Equatable {
        case noFilters
        case tooManyFilters(Int)

        public var errorDescription: String? {
            switch self {
            case .noFilters: return "No filters found. Expected AutoEQ “ParametricEQ.txt” format."
            case .tooManyFilters(let n): return "Profile has \(n) filters, the equalizer supports up to \(EQLimits.maxBands)."
            }
        }
    }

    /// Parses the "ParametricEQ.txt" format (also used by Equalizer APO):
    ///
    ///     Preamp: -6.1 dB
    ///     Filter 1: ON LSC Fc 105 Hz Gain -4.2 dB Q 0.70
    ///     Filter 2: ON PK Fc 143 Hz Gain -5.2 dB Q 1.10
    ///
    /// Disabled filters (OFF) are skipped. Bands are sorted by frequency so the
    /// sliders read left to right. Values are clamped to the equalizer's limits.
    public static func parsePreset(_ text: String, name: String) throws -> EQPreset {
        var preamp = 0.0
        var bands: [EQBand] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first?.lowercased() else { continue }

            if first == "preamp:" {
                if tokens.count > 1, let value = Double(tokens[1]) { preamp = value }
                continue
            }
            guard first == "filter" || first.hasPrefix("filter") else { continue }
            // Find "ON"/"OFF" and the type right after the "Filter N:" prefix.
            guard let onIndex = tokens.firstIndex(where: { $0 == "ON" || $0 == "OFF" }),
                  tokens[onIndex] == "ON", onIndex + 1 < tokens.count,
                  let type = filterType(tokens[onIndex + 1]) else { continue }

            func value(after key: String) -> Double? {
                guard let i = tokens.firstIndex(where: { $0.caseInsensitiveCompare(key) == .orderedSame }),
                      i + 1 < tokens.count else { return nil }
                return Double(tokens[i + 1])
            }
            guard let fc = value(after: "Fc") else { continue }
            let gain = value(after: "Gain") ?? 0
            let defaultQ = (type == .peak) ? 1.41 : 0.71
            let q = value(after: "Q") ?? defaultQ

            bands.append(EQBand(type: type,
                                frequency: fc.clamped(to: EQLimits.frequencyRange),
                                gain: gain.clamped(to: EQLimits.gainRange),
                                q: q.clamped(to: EQLimits.qRange)))
        }

        guard !bands.isEmpty else { throw ParseError.noFilters }
        guard bands.count <= EQLimits.maxBands else { throw ParseError.tooManyFilters(bands.count) }
        bands.sort { $0.frequency < $1.frequency }
        return EQPreset(name: name, preamp: preamp.clamped(to: EQLimits.preampRange), bands: bands)
    }

    static func filterType(_ token: String) -> FilterType? {
        switch token.uppercased() {
        case "PK", "PEQ": return .peak
        case "LSC", "LS", "LSQ": return .lowShelf
        case "HSC", "HS", "HSQ": return .highShelf
        case "LP", "LPQ": return .lowPass
        case "HP", "HPQ": return .highPass
        default: return nil
        }
    }

    // MARK: - Online database

    public static let resultsBaseURL = URL(string: "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/")!
    public static let indexURL = resultsBaseURL.appendingPathComponent("INDEX.md")

    /// One headphone measurement in the AutoEQ index.
    public struct Entry: Hashable, Identifiable, Sendable {
        public let name: String
        /// Percent-encoded path relative to `results/`, e.g. "oratory1990/over-ear/Sony%20WH-1000XM4".
        public let path: String
        /// Who measured it, e.g. "oratory1990" or "crinacle on GRAS 43AG-7".
        public let source: String

        public var id: String { path }

        /// URL of the profile's "<name> ParametricEQ.txt".
        public var parametricEQURL: URL? {
            guard let folder = path.split(separator: "/").last else { return nil }
            return URL(string: "\(path)/\(folder)%20ParametricEQ.txt", relativeTo: AutoEQ.resultsBaseURL)?.absoluteURL
        }
    }

    /// Parses results/INDEX.md lines like
    /// `- [Sony WH-1000XM4](./oratory1990/over-ear/Sony%20WH-1000XM4) by oratory1990`.
    public static func parseIndex(_ markdown: String) -> [Entry] {
        var entries: [Entry] = []
        for line in markdown.split(whereSeparator: \.isNewline) where line.hasPrefix("- [") {
            guard let nameEnd = line.range(of: "](./"),
                  let pathEnd = line.range(of: ") by ", range: nameEnd.upperBound..<line.endIndex) else { continue }
            let name = String(line[line.index(line.startIndex, offsetBy: 3)..<nameEnd.lowerBound])
            let path = String(line[nameEnd.upperBound..<pathEnd.lowerBound])
            let source = String(line[pathEnd.upperBound...]).trimmingCharacters(in: .whitespaces)
            entries.append(Entry(name: name, path: path, source: source))
        }
        return entries
    }

    /// Case-insensitive search where every word must match the name or source.
    public static func search(_ entries: [Entry], query: String, limit: Int = 200) -> [Entry] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Array(entries.prefix(limit)) }
        var result: [Entry] = []
        for entry in entries {
            let haystack = (entry.name + " " + entry.source).lowercased()
            if words.allSatisfy({ haystack.contains($0) }) {
                result.append(entry)
                if result.count == limit { break }
            }
        }
        return result
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
