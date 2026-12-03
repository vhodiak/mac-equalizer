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
