// Uses Swift Testing (not XCTest) so the suite runs with just the
// Command Line Tools installed; XCTest ships only with full Xcode.
import Foundation
import Testing
@testable import EQCore

private func isClose<T: FloatingPoint>(_ a: T, _ b: T, accuracy: T) -> Bool {
    abs(a - b) <= accuracy
}

@Suite struct BiquadTests {
    @Test func flatBandIsIdentity() {
        let band = EQBand(type: .peak, frequency: 1000, gain: 0)
        #expect(BiquadCoefficients(band: band, sampleRate: 48_000) == .identity)
    }

    @Test func peakGainAtCentreFrequency() {
        let band = EQBand(type: .peak, frequency: 1000, gain: 6, q: 1.41)
        let c = BiquadCoefficients(band: band, sampleRate: 48_000)
        #expect(isClose(c.magnitudeDB(at: 1000, sampleRate: 48_000), 6, accuracy: 0.01))
        // Far away from the centre the band should be close to 0 dB.
        #expect(isClose(c.magnitudeDB(at: 20, sampleRate: 48_000), 0, accuracy: 0.2))
    }

    @Test func lowShelfBoostsLowsOnly() {
        let band = EQBand(type: .lowShelf, frequency: 100, gain: 6, q: 0.71)
        let c = BiquadCoefficients(band: band, sampleRate: 48_000)
        #expect(isClose(c.magnitudeDB(at: 20, sampleRate: 48_000), 6, accuracy: 0.3))
        #expect(isClose(c.magnitudeDB(at: 10_000, sampleRate: 48_000), 0, accuracy: 0.1))
    }

    @Test func frequencyAboveNyquistIsSafe() {
        let band = EQBand(type: .peak, frequency: 30_000, gain: 6)
        let c = BiquadCoefficients(band: band, sampleRate: 44_100)
        #expect([c.b0, c.b1, c.b2, c.a1, c.a2].allSatisfy { $0.isFinite })
    }
}

@Suite struct ProcessorTests {
    private func run(_ processor: EQProcessor, samples: [Float]) -> [Float] {
        var left = samples, right = samples
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                let channels = [l.baseAddress!, r.baseAddress!]
                channels.withUnsafeBufferPointer { ptr in
                    processor.process(channels: ptr.baseAddress!, channelCount: 2, frameCount: samples.count)
                }
            }
        }
        return left
    }

    @Test func flatPresetPassesAudioThrough() {
        let p = EQProcessor()
        p.update(preset: EQPreset.builtIns[0], sampleRate: 48_000, bypass: false)
        let input: [Float] = (0..<512).map { sin(Float($0) * 0.05) * 0.5 }
        let output = run(p, samples: input)
        for (a, b) in zip(input, output) { #expect(isClose(a, b, accuracy: 1e-6)) }
    }

    @Test func preampAttenuates() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        preset.preamp = -6.0206 // half amplitude
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let output = run(p, samples: [Float](repeating: 0.8, count: 16))
        #expect(isClose(output.last!, 0.4, accuracy: 1e-3))
    }

    @Test func bypassLeavesAudioUntouched() {
        let p = EQProcessor()
        p.update(preset: EQPreset.builtIns[1], sampleRate: 48_000, bypass: true)
        let input: [Float] = (0..<64).map { Float($0) / 100 }
        #expect(run(p, samples: input) == input)
    }

    @Test func outputIsLimitedToFullScale() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        preset.preamp = 6
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let output = run(p, samples: [Float](repeating: 0.9, count: 32))
        #expect(output.allSatisfy { abs($0) <= 1 })
    }
}

@Suite struct SettingsTests {
    @Test func deviceProfileSelection() {
        var settings = EQSettings()
        let bass = EQPreset.builtIns[1]
        settings.deviceProfiles["headphones"] = bass.id
        #expect(settings.presetForDevice(uid: "headphones").id == bass.id)
        #expect(settings.presetForDevice(uid: "speakers").id == EQPreset.flatID)
        settings.followDeviceProfiles = false
        #expect(settings.presetForDevice(uid: "headphones").id == EQPreset.flatID)
    }

    @Test func saveOverwritesPresetWithSameName() {
        var settings = EQSettings()
        let first = settings.saveUserPreset(EQPreset.builtIns[1], name: "Mine")
        let second = settings.saveUserPreset(EQPreset.builtIns[2], name: "Mine ")
        #expect(settings.userPresets.count == 1)
        #expect(first.id == second.id)
        #expect(!second.isBuiltIn)
    }

    @Test func deletingPresetClearsDeviceProfiles() {
        var settings = EQSettings()
        let mine = settings.saveUserPreset(EQPreset.builtIns[1], name: "Mine")
        settings.deviceProfiles["dac"] = mine.id
        settings.defaultPresetID = mine.id
        settings.deleteUserPreset(id: mine.id)
        #expect(settings.deviceProfiles.isEmpty)
        #expect(settings.defaultPresetID == EQPreset.flatID)
    }

    @Test func settingsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eq-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SettingsStore(fileURL: url)
        var settings = EQSettings()
        settings.saveUserPreset(EQPreset.builtIns[3], name: "Round trip")
        try store.save(settings)
        #expect(store.load() == settings)
    }
}

@Suite struct SmoothingTests {
    private func run(_ p: EQProcessor, _ samples: [Float]) -> [Float] {
        var left = samples, right = samples
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                let channels = [l.baseAddress!, r.baseAddress!]
                channels.withUnsafeBufferPointer { ptr in
                    p.process(channels: ptr.baseAddress!, channelCount: 2, frameCount: samples.count)
                }
            }
        }
        return left
    }

    @Test func preampChangeRampsInsteadOfJumping() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        _ = run(p, [Float](repeating: 0.5, count: 64))
        preset.preamp = -6.0206
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let out = run(p, [Float](repeating: 0.5, count: 4800)) // 100 ms
        // No sudden jump on the first sample, but settled by the end.
        #expect(out[0] > 0.49)
        #expect(isClose(out.last!, 0.25, accuracy: 1e-3))
        // Monotonic glide, no overshoot.
        #expect(zip(out, out.dropFirst()).allSatisfy { $1 <= $0 + 1e-7 })
    }

    @Test func bypassFadesOutThenLeavesAudioUntouched() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        preset.preamp = -6.0206
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        _ = run(p, [Float](repeating: 0.5, count: 64))
        p.update(preset: preset, sampleRate: 48_000, bypass: true)
        let fade = run(p, [Float](repeating: 0.5, count: 4800))
        #expect(fade[0] < 0.26)                         // starts from the equalized level
        #expect(isClose(fade.last!, 0.5, accuracy: 1e-3)) // ends at the dry level
        let input: [Float] = (0..<64).map { Float($0) / 100 }
        #expect(run(p, input) == input)                 // then exact passthrough
    }

    @Test func gainChangeConvergesToNewResponse() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        _ = run(p, [Float](repeating: 0, count: 64))
        // +6 dB low shelf: DC gain should approach 2x.
        preset.bands[0].gain = 6.0206
        preset.preamp = -6.0206
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let out = run(p, [Float](repeating: 0.25, count: 48_000))
        #expect(isClose(out.last!, 0.25, accuracy: 0.01))
        #expect(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }
}

@Suite struct HistoryTests {
    @Test func undoRedoRoundTrip() {
        var h = EditHistory<Int>(coalesceInterval: 0)
        var value = 0
        let t = Date()
        h.willChange(from: value, at: t); value = 1
        h.willChange(from: value, at: t.addingTimeInterval(1)); value = 2
        value = h.undo(current: value)!
        #expect(value == 1)
        value = h.undo(current: value)!
        #expect(value == 0)
        #expect(!h.canUndo)
        value = h.redo(current: value)!
        #expect(value == 1)
        // A new edit clears redo.
        h.willChange(from: value, at: t.addingTimeInterval(5)); value = 7
        #expect(!h.canRedo)
    }

    @Test func rapidEditsCoalesceIntoOneStep() {
        var h = EditHistory<Int>(coalesceInterval: 0.6)
        var value = 0
        let t = Date()
        for i in 1...20 {
            h.willChange(from: value, at: t.addingTimeInterval(Double(i) * 0.05))
            value = i
        }
        #expect(h.undoStack == [0])
        #expect(h.undo(current: value) == 0)
    }

    @Test func abToggleSwapsSettings() {
        var ab = ABComparison<String>()
        var playing = "flat"
        playing = ab.toggle(current: playing)   // B starts as a copy
        #expect(playing == "flat")
        #expect(ab.active == .b)
        playing = "bass"                         // tweak B
        playing = ab.toggle(current: playing)
        #expect(playing == "flat")
        #expect(ab.active == .a)
        playing = ab.toggle(current: playing)
        #expect(playing == "bass")
        ab.end()
        #expect(!ab.isActive)
    }
}

@Suite struct AutoEQTests {
    static let sony = """
    Preamp: -6.1 dB
    Filter 1: ON LSC Fc 105 Hz Gain -4.2 dB Q 0.70
    Filter 2: ON PK Fc 143 Hz Gain -5.2 dB Q 1.10
    Filter 3: ON PK Fc 2289 Hz Gain 6.1 dB Q 1.57
    Filter 4: ON PK Fc 56 Hz Gain 1.2 dB Q 1.19
    Filter 5: ON PK Fc 5144 Hz Gain -3.2 dB Q 6.00
    Filter 6: ON HSC Fc 10000 Hz Gain -1.0 dB Q 0.70
    Filter 7: OFF PK Fc 407 Hz Gain 1.7 dB Q 3.14
    """

    @Test func parsesParametricEQ() throws {
        let preset = try AutoEQ.parsePreset(Self.sony, name: "Sony WH-1000XM4")
        #expect(preset.name == "Sony WH-1000XM4")
        #expect(preset.preamp == -6.1)
        #expect(preset.bands.count == 6)  // OFF filter skipped
        #expect(preset.bands.map(\.frequency) == [56, 105, 143, 2289, 5144, 10000])  // sorted
        #expect(preset.bands[1].type == .lowShelf)
        #expect(preset.bands[1].gain == -4.2)
        #expect(preset.bands[1].q == 0.70)
        #expect(preset.bands.last?.type == .highShelf)
        #expect(!preset.isBuiltIn)
    }

    @Test func handlesWindowsLineEndingsAndClampsValues() throws {
        let text = "Preamp: -30 dB\r\nFilter 1: ON PK Fc 30000 Hz Gain 20 dB Q 50\r\n"
        let preset = try AutoEQ.parsePreset(text, name: "x")
        #expect(preset.preamp == EQLimits.preampRange.lowerBound)
        #expect(preset.bands[0].frequency == EQLimits.frequencyRange.upperBound)
        #expect(preset.bands[0].gain == EQLimits.gainRange.upperBound)
        #expect(preset.bands[0].q == EQLimits.qRange.upperBound)
    }

    @Test func rejectsTextWithoutFilters() {
        #expect(throws: AutoEQ.ParseError.noFilters) { try AutoEQ.parsePreset("hello", name: "x") }
    }

    @Test func parsesIndexAndBuildsURL() throws {
        let md = """
        # Index
        - [Sony WH-1000XM4](./oratory1990/over-ear/Sony%20WH-1000XM4) by oratory1990
        - [Sony WH-1000XM4 (ANC Off)](./HypetheSonics/over-ear/Sony%20WH-1000XM4%20(ANC%20Off)) by HypetheSonics
        - [Apple AirPods Pro](./crinacle/GRAS%2043AG-7%20in-ear/Apple%20AirPods%20Pro) by crinacle on GRAS 43AG-7
        """
        let entries = AutoEQ.parseIndex(md)
        #expect(entries.count == 3)
        #expect(entries[1].name == "Sony WH-1000XM4 (ANC Off)")
        #expect(entries[2].source == "crinacle on GRAS 43AG-7")
        #expect(entries[0].parametricEQURL?.absoluteString ==
                "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results/oratory1990/over-ear/Sony%20WH-1000XM4/Sony%20WH-1000XM4%20ParametricEQ.txt")
        #expect(AutoEQ.search(entries, query: "sony anc").map(\.name) == ["Sony WH-1000XM4 (ANC Off)"])
        #expect(AutoEQ.search(entries, query: "airpods crinacle").count == 1)
    }

    @Test func presetFileRoundTripAndAutoEQFallback() throws {
        let original = EQPreset.builtIns[1]
        let imported = try PresetFile.importPreset(from: PresetFile.export(original), suggestedName: "ignored")
        #expect(imported.name == original.name)
        #expect(imported.bands.map(\.gain) == original.bands.map(\.gain))
        #expect(imported.id != original.id)
        #expect(!imported.isBuiltIn)

        let fromText = try PresetFile.importPreset(from: Data(Self.sony.utf8), suggestedName: "Sony")
        #expect(fromText.name == "Sony")
        #expect(fromText.bands.count == 6)

        #expect(throws: PresetFile.ImportError.self) {
            try PresetFile.importPreset(from: Data("{}".utf8), suggestedName: "x")
        }
    }

    @Test func importedNamesStayUnique() {
        var settings = EQSettings()
        let a = settings.addUserPreset(EQPreset.builtIns[1])   // "Bass Boost" is a built-in name
        let b = settings.addUserPreset(EQPreset.builtIns[1])
        #expect(a.name == "Bass Boost 2")
        #expect(b.name == "Bass Boost 3")
        #expect(a.id != EQPreset.builtIns[1].id && a.id != b.id)
        #expect(settings.userPresets.count == 2)
    }
}
