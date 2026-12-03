import XCTest
@testable import EQCore

final class BiquadTests: XCTestCase {
    func testFlatBandIsIdentity() {
        let band = EQBand(type: .peak, frequency: 1000, gain: 0)
        XCTAssertEqual(BiquadCoefficients(band: band, sampleRate: 48_000), .identity)
    }

    func testPeakGainAtCentreFrequency() {
        let band = EQBand(type: .peak, frequency: 1000, gain: 6, q: 1.41)
        let c = BiquadCoefficients(band: band, sampleRate: 48_000)
        XCTAssertEqual(c.magnitudeDB(at: 1000, sampleRate: 48_000), 6, accuracy: 0.01)
        // Far away from the centre the band should be close to 0 dB.
        XCTAssertEqual(c.magnitudeDB(at: 20, sampleRate: 48_000), 0, accuracy: 0.2)
    }

    func testLowShelfBoostsLowsOnly() {
        let band = EQBand(type: .lowShelf, frequency: 100, gain: 6, q: 0.71)
        let c = BiquadCoefficients(band: band, sampleRate: 48_000)
        XCTAssertEqual(c.magnitudeDB(at: 20, sampleRate: 48_000), 6, accuracy: 0.3)
        XCTAssertEqual(c.magnitudeDB(at: 10_000, sampleRate: 48_000), 0, accuracy: 0.1)
    }

    func testFrequencyAboveNyquistIsSafe() {
        let band = EQBand(type: .peak, frequency: 30_000, gain: 6)
        let c = BiquadCoefficients(band: band, sampleRate: 44_100)
        XCTAssertTrue([c.b0, c.b1, c.b2, c.a1, c.a2].allSatisfy { $0.isFinite })
    }
}

final class ProcessorTests: XCTestCase {
    private func run(_ processor: EQProcessor, samples: [Float]) -> [Float] {
        var left = samples, right = samples
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                var channels = [l.baseAddress!, r.baseAddress!]
                channels.withUnsafeBufferPointer { ptr in
                    processor.process(channels: ptr.baseAddress!, channelCount: 2, frameCount: samples.count)
                }
            }
        }
        return left
    }

    func testFlatPresetPassesAudioThrough() {
        let p = EQProcessor()
        p.update(preset: EQPreset.builtIns[0], sampleRate: 48_000, bypass: false)
        let input: [Float] = (0..<512).map { sin(Float($0) * 0.05) * 0.5 }
        let output = run(p, samples: input)
        for (a, b) in zip(input, output) { XCTAssertEqual(a, b, accuracy: 1e-6) }
    }

    func testPreampAttenuates() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        preset.preamp = -6.0206 // half amplitude
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let output = run(p, samples: [Float](repeating: 0.8, count: 16))
        XCTAssertEqual(output.last!, 0.4, accuracy: 1e-3)
    }

    func testBypassLeavesAudioUntouched() {
        let p = EQProcessor()
        p.update(preset: EQPreset.builtIns[1], sampleRate: 48_000, bypass: true)
        let input: [Float] = (0..<64).map { Float($0) / 100 }
        XCTAssertEqual(run(p, samples: input), input)
    }

    func testOutputIsLimitedToFullScale() {
        let p = EQProcessor()
        var preset = EQPreset.builtIns[0]
        preset.preamp = 6
        p.update(preset: preset, sampleRate: 48_000, bypass: false)
        let output = run(p, samples: [Float](repeating: 0.9, count: 32))
        XCTAssertTrue(output.allSatisfy { abs($0) <= 1 })
    }
}

final class SettingsTests: XCTestCase {
    func testDeviceProfileSelection() {
        var settings = EQSettings()
        let bass = EQPreset.builtIns[1]
        settings.deviceProfiles["headphones"] = bass.id
        XCTAssertEqual(settings.presetForDevice(uid: "headphones").id, bass.id)
        XCTAssertEqual(settings.presetForDevice(uid: "speakers").id, EQPreset.flatID)
        settings.followDeviceProfiles = false
        XCTAssertEqual(settings.presetForDevice(uid: "headphones").id, EQPreset.flatID)
    }

    func testSaveOverwritesPresetWithSameName() {
        var settings = EQSettings()
        let first = settings.saveUserPreset(EQPreset.builtIns[1], name: "Mine")
        let second = settings.saveUserPreset(EQPreset.builtIns[2], name: "Mine ")
        XCTAssertEqual(settings.userPresets.count, 1)
        XCTAssertEqual(first.id, second.id)
        XCTAssertFalse(second.isBuiltIn)
    }

    func testDeletingPresetClearsDeviceProfiles() {
        var settings = EQSettings()
        let mine = settings.saveUserPreset(EQPreset.builtIns[1], name: "Mine")
        settings.deviceProfiles["dac"] = mine.id
        settings.defaultPresetID = mine.id
        settings.deleteUserPreset(id: mine.id)
        XCTAssertTrue(settings.deviceProfiles.isEmpty)
        XCTAssertEqual(settings.defaultPresetID, EQPreset.flatID)
    }

    func testSettingsRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eq-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SettingsStore(fileURL: url)
        var settings = EQSettings()
        settings.saveUserPreset(EQPreset.builtIns[3], name: "Round trip")
        try store.save(settings)
        XCTAssertEqual(store.load(), settings)
    }
}
