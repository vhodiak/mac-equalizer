import Foundation

/// Real-time safe multi-band equalizer.
///
/// The UI thread calls `update(preset:sampleRate:)`, which computes coefficients
/// into a pending buffer. The audio thread calls `process(...)`, which picks up
/// pending coefficients with a non-blocking `try()` lock, so it never waits and
/// never allocates.
public final class EQProcessor: @unchecked Sendable {
    public static let maxChannels = 8

    private let maxBands = EQLimits.maxBands

    // Shared between threads, guarded by `lock`.
    private let lock = NSLock()
    private let pendingCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private var pendingBandCount = 0
    private var pendingPreampLinear: Float = 1
    private var pendingBypass = false
    private var hasPending = false

    // Owned by the audio thread.
    private let activeCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private var activeBandCount = 0
    private var activePreampLinear: Float = 1
    private var activeBypass = false
    private let states: UnsafeMutablePointer<BiquadState>

    public private(set) var sampleRate: Double = 48_000

    public init() {
        pendingCoeffs = .allocate(capacity: EQLimits.maxBands)
        pendingCoeffs.initialize(repeating: .identity, count: EQLimits.maxBands)
        activeCoeffs = .allocate(capacity: EQLimits.maxBands)
        activeCoeffs.initialize(repeating: .identity, count: EQLimits.maxBands)
        states = .allocate(capacity: EQLimits.maxBands * Self.maxChannels)
        states.initialize(repeating: BiquadState(), count: EQLimits.maxBands * Self.maxChannels)
    }

    deinit {
        pendingCoeffs.deallocate()
        activeCoeffs.deallocate()
        states.deallocate()
    }

    /// Call from any non-real-time thread.
    public func update(preset: EQPreset, sampleRate: Double, bypass: Bool) {
        self.sampleRate = sampleRate
        let bands = preset.bands.prefix(maxBands)
        lock.lock()
        for (i, band) in bands.enumerated() {
            pendingCoeffs[i] = BiquadCoefficients(band: band, sampleRate: sampleRate)
        }
        pendingBandCount = bands.count
        pendingPreampLinear = Float(pow(10, preset.preamp / 20))
        pendingBypass = bypass
        hasPending = true
        lock.unlock()
    }

    /// Clears filter memory. Call when the stream restarts.
    public func reset() {
        for i in 0..<(maxBands * Self.maxChannels) { states[i].reset() }
    }

    /// Processes non-interleaved Float32 channel buffers in place. Real-time safe.
    public func process(channels: UnsafePointer<UnsafeMutablePointer<Float>>,
                        channelCount: Int, frameCount: Int) {
        pullPendingIfAvailable()
        if activeBypass { return }

        let chCount = min(channelCount, Self.maxChannels)
        let bandCount = activeBandCount
        let preamp = activePreampLinear

        for ch in 0..<chCount {
            let buf = channels[ch]
            let stateBase = states + ch * maxBands
            for n in 0..<frameCount {
                var x = Double(buf[n] * preamp)
                for b in 0..<bandCount {
                    x = stateBase[b].process(x, activeCoeffs[b])
                }
                // Safety limit at 0 dBFS so a boosted band can't blow speakers/ears.
                buf[n] = Float(min(max(x, -1), 1))
            }
        }
    }

    @inline(__always)
    private func pullPendingIfAvailable() {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard hasPending else { return }
        let wasBypassed = activeBypass
        for i in 0..<pendingBandCount { activeCoeffs[i] = pendingCoeffs[i] }
        if pendingBandCount != activeBandCount {
            for i in 0..<(maxBands * Self.maxChannels) { states[i].reset() }
        }
        activeBandCount = pendingBandCount
        activePreampLinear = pendingPreampLinear
        activeBypass = pendingBypass
        if wasBypassed && !activeBypass {
            for i in 0..<(maxBands * Self.maxChannels) { states[i].reset() }
        }
        hasPending = false
    }
}
