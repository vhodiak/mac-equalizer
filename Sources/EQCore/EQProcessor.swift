import Foundation

/// Real-time safe multi-band equalizer.
///
/// The UI thread calls `update(preset:sampleRate:bypass:)`, which computes
/// target coefficients into a pending buffer. The audio thread calls
/// `process(...)`, which picks up pending targets with a non-blocking `try()`
/// lock, so it never waits and never allocates.
///
/// Changes are smoothed to avoid clicks and zipper noise:
/// - filter coefficients glide toward their targets once per 32-frame block
///   (time constant ≈ 10 ms),
/// - preamp and the bypass wet/dry mix ramp sample by sample.
/// The very first update is applied instantly so playback starts at the
/// requested settings.
public final class EQProcessor: @unchecked Sendable {
    public static let maxChannels = 8
    /// Frames between coefficient smoothing steps.
    static let blockSize = 32
    /// Time constant of the smoothing, in seconds.
    static let smoothingTime = 0.010

    private let maxBands = EQLimits.maxBands

    // Shared between threads, guarded by `lock`.
    private let lock = NSLock()
    private let pendingCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private var pendingBandCount = 0
    private var pendingPreampLinear: Double = 1
    private var pendingBypass = false
    private var pendingSampleRate: Double = 48_000
    private var hasPending = false

    // Owned by the audio thread.
    private let targetCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private let currentCoeffs: UnsafeMutablePointer<BiquadCoefficients>
    private var activeBandCount = 0
    private var targetPreamp: Double = 1
    private var currentPreamp: Double = 1
    private var targetMix: Double = 1      // 1 = fully equalized, 0 = bypassed
    private var currentMix: Double = 1
    private var blockAlpha: Double = 0     // per-block smoothing factor
    private var sampleAlpha: Double = 0    // per-sample smoothing factor
    private var coeffsSettled = true
    private var isFirstUpdate = true
    private let states: UnsafeMutablePointer<BiquadState>

    public private(set) var sampleRate: Double = 48_000

    public init() {
        pendingCoeffs = .allocate(capacity: EQLimits.maxBands)
        pendingCoeffs.initialize(repeating: .identity, count: EQLimits.maxBands)
        targetCoeffs = .allocate(capacity: EQLimits.maxBands)
        targetCoeffs.initialize(repeating: .identity, count: EQLimits.maxBands)
        currentCoeffs = .allocate(capacity: EQLimits.maxBands)
        currentCoeffs.initialize(repeating: .identity, count: EQLimits.maxBands)
        states = .allocate(capacity: EQLimits.maxBands * Self.maxChannels)
        states.initialize(repeating: BiquadState(), count: EQLimits.maxBands * Self.maxChannels)
        updateSmoothing(sampleRate: 48_000)
    }

    deinit {
        pendingCoeffs.deallocate()
        targetCoeffs.deallocate()
        currentCoeffs.deallocate()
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
        pendingPreampLinear = pow(10, preset.preamp / 20)
        pendingBypass = bypass
        pendingSampleRate = sampleRate
        hasPending = true
        lock.unlock()
    }

    /// Clears filter memory. Call when the stream restarts.
    public func reset() {
        resetStates()
    }

    /// Processes non-interleaved Float32 channel buffers in place. Real-time safe.
    public func process(channels: UnsafePointer<UnsafeMutablePointer<Float>>,
                        channelCount: Int, frameCount: Int) {
        pullPendingIfAvailable()

        // Fully bypassed and settled: leave the audio untouched.
        if targetMix == 0 && currentMix == 0 { return }

        let chCount = min(channelCount, Self.maxChannels)
        let bandCount = activeBandCount
        var start = 0

        while start < frameCount {
            let end = min(start + Self.blockSize, frameCount)
            if !coeffsSettled { stepCoefficients(bandCount: bandCount) }

            let preamp0 = currentPreamp, mix0 = currentMix
            for ch in 0..<chCount {
                let buf = channels[ch]
                let stateBase = states + ch * maxBands
                var preamp = preamp0, mix = mix0
                for n in start..<end {
                    preamp += (targetPreamp - preamp) * sampleAlpha
                    mix += (targetMix - mix) * sampleAlpha
                    let dry = Double(buf[n])
                    var x = dry * preamp
                    for b in 0..<bandCount {
                        x = stateBase[b].process(x, currentCoeffs[b])
                    }
                    // Safety limit at 0 dBFS so a boosted band can't blow speakers/ears.
                    let wet = min(max(x, -1), 1)
                    buf[n] = Float(dry + (wet - dry) * mix)
                }
                if ch == chCount - 1 { currentPreamp = preamp; currentMix = mix }
            }
            start = end
        }

        // Snap when close enough so the bypass fast path and exact values kick in.
        if abs(currentMix - targetMix) < 1e-4 { currentMix = targetMix }
        if abs(currentPreamp - targetPreamp) < 1e-6 { currentPreamp = targetPreamp }
        if currentMix == 0 && targetMix == 0 { resetStates() }
    }

    // MARK: - Private

    private func updateSmoothing(sampleRate: Double) {
        let samples = max(Self.smoothingTime * sampleRate, 1)
        sampleAlpha = 1 - exp(-1 / samples)
        blockAlpha = 1 - exp(-Double(Self.blockSize) / samples)
    }

    @inline(__always)
    private func stepCoefficients(bandCount: Int) {
        var settled = true
        let a = blockAlpha
        for b in 0..<bandCount {
            let t = targetCoeffs[b]
            var c = currentCoeffs[b]
            c.b0 += (t.b0 - c.b0) * a
            c.b1 += (t.b1 - c.b1) * a
            c.b2 += (t.b2 - c.b2) * a
            c.a1 += (t.a1 - c.a1) * a
            c.a2 += (t.a2 - c.a2) * a
            let diff = abs(t.b0 - c.b0) + abs(t.b1 - c.b1) + abs(t.b2 - c.b2) + abs(t.a1 - c.a1) + abs(t.a2 - c.a2)
            if diff < 1e-9 { c = t } else { settled = false }
            currentCoeffs[b] = c
        }
        coeffsSettled = settled
    }

    private func resetStates() {
        for i in 0..<(maxBands * Self.maxChannels) { states[i].reset() }
    }

    @inline(__always)
    private func pullPendingIfAvailable() {
        guard lock.try() else { return }
        defer { lock.unlock() }
        guard hasPending else { return }
        hasPending = false

        updateSmoothing(sampleRate: pendingSampleRate)
        for i in 0..<pendingBandCount { targetCoeffs[i] = pendingCoeffs[i] }
        targetPreamp = pendingPreampLinear
        targetMix = pendingBypass ? 0 : 1

        // A different band layout can't be interpolated: snap and clear memory.
        let snap = isFirstUpdate || pendingBandCount != activeBandCount
        activeBandCount = pendingBandCount
        if snap {
            for i in 0..<activeBandCount { currentCoeffs[i] = targetCoeffs[i] }
            coeffsSettled = true
            resetStates()
        } else {
            coeffsSettled = false
        }
        if isFirstUpdate {
            currentPreamp = targetPreamp
            currentMix = targetMix
            isFirstUpdate = false
        }
    }
}
