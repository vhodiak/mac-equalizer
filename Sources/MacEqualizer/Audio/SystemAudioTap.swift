import AudioToolbox
import CoreAudio
import EQCore
import Foundation
import os

/// Captures all system audio with a Core Audio process tap, runs it through the
/// equalizer and plays it on the real output device.
///
/// How it works:
/// 1. A global stereo tap is created for every process except ours, with
///    `mutedWhenTapped`, so the original (un-equalized) audio is silenced.
/// 2. A private aggregate device is built from the current output device plus
///    that tap. Its input side delivers the tapped audio, its output side is the
///    real speakers/headphones.
/// 3. An IOProc on the aggregate device copies input -> EQ -> output.
final class SystemAudioTap {
    private let logger = Logger(subsystem: "com.macequalizer.app", category: "SystemAudioTap")
    private let processor: EQProcessor

    private var tapID = AudioObjectID.unknownObject
    private var aggregateID = AudioObjectID.unknownObject
    private var ioProcID: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "com.macequalizer.io", qos: .userInteractive)

    // Scratch buffers for deinterleaving; allocated once, used on the IO thread.
    private static let maxFrames = 8192
    private let scratch: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    private let scratchChannels = 2

    private(set) var isRunning = false
    private(set) var sampleRate: Double = 48_000

    init(processor: EQProcessor) {
        self.processor = processor
        scratch = .allocate(capacity: 2)
        for ch in 0..<2 {
            scratch[ch] = .allocate(capacity: Self.maxFrames)
            scratch[ch].initialize(repeating: 0, count: Self.maxFrames)
        }
    }

    deinit {
        stop()
        for ch in 0..<scratchChannels { scratch[ch].deallocate() }
        scratch.deallocate()
    }

    func start(on output: OutputDevice) throws {
        stop()

        // 1. Tap everything except our own process (avoids feedback).
        let ownProcess = try AudioObjectID.processObject(for: ProcessInfo.processInfo.processIdentifier)
        let excluded: [AudioObjectID] = ownProcess.isValid ? [ownProcess] : []
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        tapDescription.uuid = UUID()
        tapDescription.name = "MacEqualizer System Tap"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .mutedWhenTapped

        var newTap = AudioObjectID.unknownObject
        try check(AudioHardwareCreateProcessTap(tapDescription, &newTap),
                  "Could not create the system audio tap. Check System Settings › Privacy & Security › Screen & System Audio Recording")
        tapID = newTap

        // 2. Private aggregate device: real output + the tap as input.
        let aggregateUID = "com.macequalizer.aggregate.\(UUID().uuidString)"
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MacEqualizer",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: output.uid]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapDescription.uuid.uuidString
                ]
            ]
        ]

        var newAggregate = AudioObjectID.unknownObject
        do {
            try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &newAggregate),
                      "Could not create the aggregate device")
        } catch {
            stop()
            throw error
        }
        aggregateID = newAggregate

        sampleRate = (try? newAggregate.nominalSampleRate()) ?? (try? output.id.nominalSampleRate()) ?? 48_000
        processor.reset()

        // 3. IOProc: tapped input -> EQ -> device output.
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, newAggregate, ioQueue) {
            [weak self] _, inInput, _, outOutput, _ in
            self?.render(input: inInput, output: outOutput)
        }
        do {
            try check(status, "Could not create the audio IO callback")
            ioProcID = procID
            try check(AudioDeviceStart(newAggregate, procID), "Could not start audio")
        } catch {
            stop()
            throw error
        }

        isRunning = true
        logger.info("Equalizer running on \(output.name, privacy: .public) at \(self.sampleRate) Hz")
    }

    func stop() {
        if aggregateID.isValid, let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
        }
        ioProcID = nil
        if aggregateID.isValid {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = .unknownObject
        }
        if tapID.isValid {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = .unknownObject
        }
        isRunning = false
    }

    // MARK: - Real-time render

    /// Runs on the Core Audio IO thread: no locks, no allocation, no Swift arrays.
    private func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outList = UnsafeMutableAudioBufferListPointer(output)

        // Frame count from the first output buffer.
        guard let firstOut = outList.first, firstOut.mNumberChannels > 0 else { return }
        let frames = min(Int(firstOut.mDataByteSize) / (MemoryLayout<Float>.size * Int(firstOut.mNumberChannels)),
                         Self.maxFrames)
        guard frames > 0 else { return }

        // Deinterleave tap input (stereo mixdown) into scratch[0], scratch[1].
        readChannels(from: inList, frames: frames)

        processor.process(channels: UnsafePointer(scratch), channelCount: scratchChannels, frameCount: frames)

        // Write to every output buffer; stereo source is mapped L/R, extra channels get L/R alternately.
        var outChannel = 0
        for buffer in outList {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = Int(buffer.mNumberChannels)
            let bufferFrames = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * max(channels, 1)))
            for c in 0..<channels {
                let src = scratch[(outChannel + c) % scratchChannels]
                var i = c
                for n in 0..<bufferFrames {
                    data[i] = src[n]
                    i += channels
                }
            }
            outChannel += channels
        }
    }

    private func readChannels(from list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        var filled = 0
        for buffer in list where filled < scratchChannels {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = Int(buffer.mNumberChannels)
            guard channels > 0 else { continue }
            let available = min(frames, Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels))
            for c in 0..<channels where filled < scratchChannels {
                let dst = scratch[filled]
                var i = c
                for n in 0..<available {
                    dst[n] = data[i]
                    i += channels
                }
                if available < frames {
                    (dst + available).update(repeating: 0, count: frames - available)
                }
                filled += 1
            }
        }
        // Mono source (or no input yet): duplicate / silence the rest.
        if filled == 0 {
            for ch in 0..<scratchChannels { scratch[ch].update(repeating: 0, count: frames) }
        } else if filled == 1 {
            scratch[1].update(from: scratch[0], count: frames)
        }
    }
}
