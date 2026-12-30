import AVFoundation
import Accelerate
import os

/// Biquad IIR filter coefficients (Robert Bristow-Johnson Audio EQ Cookbook).
public struct BiquadCoefficients: Sendable {
    public var b0: Float = 1
    public var b1: Float = 0
    public var b2: Float = 0
    public var a1: Float = 0
    public var a2: Float = 0

    public init(b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
    }

    @inline(__always)
    public var isIdentity: Bool { b0 == 1 && b1 == 0 && b2 == 0 && a1 == 0 && a2 == 0 }

    public static func lowShelf(frequency: Float, sampleRate: Float, gainDB: Float, q: Float = 0.707) -> BiquadCoefficients {
        guard gainDB != 0, sampleRate > 0 else { return BiquadCoefficients() }
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)
        let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha

        let b0 = A * ((A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha)
        let b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * cosW0)
        let b2 = A * ((A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha)
        let a0 = (A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha
        let a1 = -2.0 * ((A - 1.0) + (A + 1.0) * cosW0)
        let a2 = (A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha

        guard a0 != 0 else { return BiquadCoefficients() }
        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func peaking(frequency: Float, sampleRate: Float, gainDB: Float, q: Float = 1.414) -> BiquadCoefficients {
        guard gainDB != 0, sampleRate > 0 else { return BiquadCoefficients() }
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)

        let b0 = 1.0 + alpha * A
        let b1 = -2.0 * cosW0
        let b2 = 1.0 - alpha * A
        let a0 = 1.0 + alpha / A
        let a1 = -2.0 * cosW0
        let a2 = 1.0 - alpha / A

        guard a0 != 0 else { return BiquadCoefficients() }
        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func highShelf(frequency: Float, sampleRate: Float, gainDB: Float, q: Float = 0.707) -> BiquadCoefficients {
        guard gainDB != 0, sampleRate > 0 else { return BiquadCoefficients() }
        let A = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)
        let twoSqrtAAlpha = 2.0 * sqrt(A) * alpha

        let b0 = A * ((A + 1.0) + (A - 1.0) * cosW0 + twoSqrtAAlpha)
        let b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * cosW0)
        let b2 = A * ((A + 1.0) + (A - 1.0) * cosW0 - twoSqrtAAlpha)
        let a0 = (A + 1.0) - (A - 1.0) * cosW0 + twoSqrtAAlpha
        let a1 = 2.0 * ((A - 1.0) - (A + 1.0) * cosW0)
        let a2 = (A + 1.0) - (A - 1.0) * cosW0 - twoSqrtAAlpha

        guard a0 != 0 else { return BiquadCoefficients() }
        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    public static func lowPass(frequency: Float, sampleRate: Float, q: Float = 0.707) -> BiquadCoefficients {
        guard sampleRate > 0, frequency < sampleRate * 0.45 else { return BiquadCoefficients() }
        let clamped = max(80.0, min(frequency, sampleRate * 0.44))
        let w0 = 2.0 * Float.pi * clamped / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)

        let b0 = (1.0 - cosW0) * 0.5
        let b1 = 1.0 - cosW0
        let b2 = (1.0 - cosW0) * 0.5
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cosW0
        let a2 = 1.0 - alpha

        guard a0 != 0 else { return BiquadCoefficients() }
        return BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
}

/// Filter delay state for a single biquad stage on a single channel.
public struct BiquadState: Sendable {
    public var d1: Float = 0
    public var d2: Float = 0

    public init(d1: Float = 0, d2: Float = 0) {
        self.d1 = d1
        self.d2 = d2
    }

    @inline(__always)
    public mutating func process(_ x: Float, coeffs: BiquadCoefficients) -> Float {
        let y = coeffs.b0 * x + d1
        d1 = coeffs.b1 * x - coeffs.a1 * y + d2
        d2 = coeffs.b2 * x - coeffs.a2 * y
        return y
    }

    public mutating func reset() {
        d1 = 0
        d2 = 0
    }
}

/// Realtime studio-grade audio DSP processor for AVPlayer:
/// - True 10-band octave biquad EQ with automatic headroom preamp (zero bass distortion)
/// - Continuous `tanhf` soft-knee mastering limiter (fixes previous hard step crackle!)
/// - Per-track Loudness Normalization ("Sound Check") gain
/// - Optional gentle Mid/Side Stereo Width enhancer
/// - Real-time Low-Pass Filter Sweep for Pioneer MIXTRAX DJ transitions
/// - Smoothed RMS loudness meter for live equalizer bars
final class AudioLevelTap: @unchecked Sendable {

    static let bandCount = 10
    private static let totalFilterSlots = bandCount + 1 // 10 EQ bands + 1 sweep low-pass filter
    private static let maxChannels = 8

    final class Box: @unchecked Sendable {

        // MARK: Control side — guarded by `lock`
        private let lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        private var pendingCoeffs = [BiquadCoefficients](repeating: .init(), count: totalFilterSlots)
        private var pendingEnabled = false
        private var gains = [Float](repeating: 0, count: bandCount)
        private var pendingPreampLinear: Float = 1.0
        private var pendingNormalizationDB: Float = 0.0
        private var pendingStereoWidth: Float = 1.0
        private var pendingFilterCutoffHz: Float = 20000.0
        private var pendingHiFiLimiter: Bool = true
        private var version: Int32 = 0
        private var level: Float = 0

        // MARK: Audio side — touched only by tapPrepare / tapProcess
        var isFloat = true
        var sampleRate: Float = 48000
        var dspActive = false
        var activePreampLinear: Float = 1.0
        var activeStereoWidth: Float = 1.0
        var activeHiFiLimiter: Bool = true
        var activeHasEQ = false
        var activeHasFilter = false
        private(set) var appliedVersion: Int32 = -1
        let activeCoeffs = UnsafeMutablePointer<BiquadCoefficients>.allocate(capacity: totalFilterSlots)
        private(set) var states = UnsafeMutablePointer<BiquadState>.allocate(capacity: maxChannels * totalFilterSlots)
        private(set) var stateChannels = maxChannels

        init() {
            lock.initialize(to: os_unfair_lock_s())
            activeCoeffs.initialize(repeating: .init(), count: Self.totalFilterSlots)
            states.initialize(repeating: .init(), count: Self.maxChannels * Self.totalFilterSlots)
        }

        deinit {
            activeCoeffs.deinitialize(count: Self.totalFilterSlots)
            activeCoeffs.deallocate()
            states.deinitialize(count: stateChannels * Self.totalFilterSlots)
            states.deallocate()
            lock.deallocate()
        }

        private static let bandCount = AudioLevelTap.bandCount
        private static let totalFilterSlots = AudioLevelTap.totalFilterSlots
        private static let maxChannels = AudioLevelTap.maxChannels
        private static let frequencies: [Float] = EqualizerPreset.defaultFrequencies

        // MARK: Control-thread API

        func setDSP(
            eqEnabled: Bool,
            gains newGains: [Float],
            normalizationDB: Float,
            stereoWidth: Float,
            filterCutoffHz: Float,
            hiFiLimiter: Bool
        ) {
            os_unfair_lock_lock(lock)
            pendingEnabled = eqEnabled
            for i in 0..<Self.bandCount {
                gains[i] = newGains.indices.contains(i) ? max(-12.0, min(12.0, newGains[i])) : 0
            }
            pendingNormalizationDB = max(-12.0, min(10.0, normalizationDB))
            pendingStereoWidth = max(0.8, min(1.4, stereoWidth))
            pendingFilterCutoffHz = max(80.0, min(20000.0, filterCutoffHz))
            pendingHiFiLimiter = hiFiLimiter
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func setEqualizer(enabled: Bool, gains newGains: [Float]) {
            os_unfair_lock_lock(lock)
            pendingEnabled = enabled
            for i in 0..<Self.bandCount {
                gains[i] = newGains.indices.contains(i) ? max(-12.0, min(12.0, newGains[i])) : 0
            }
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func setNormalizationDB(_ db: Float) {
            os_unfair_lock_lock(lock)
            pendingNormalizationDB = max(-12.0, min(10.0, db))
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func setStereoWidth(_ width: Float) {
            os_unfair_lock_lock(lock)
            pendingStereoWidth = max(0.8, min(1.4, width))
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func setFilterCutoff(_ hz: Float) {
            os_unfair_lock_lock(lock)
            pendingFilterCutoffHz = max(80.0, min(20000.0, hz))
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func setHiFiLimiter(_ enabled: Bool) {
            os_unfair_lock_lock(lock)
            pendingHiFiLimiter = enabled
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        func updateSampleRate(_ rate: Float) {
            sampleRate = rate
            os_unfair_lock_lock(lock)
            recomputeLocked()
            os_unfair_lock_unlock(lock)
        }

        var currentLevel: Float {
            os_unfair_lock_lock(lock)
            defer { os_unfair_lock_unlock(lock) }
            return level
        }

        private func recomputeLocked() {
            version &+= 1
            let sr = sampleRate > 0 ? sampleRate : 48000

            // Compute automatic EQ headroom preamp so boosted bass never distorts!
            var maxBoost: Float = 0
            if pendingEnabled {
                for i in 0..<Self.bandCount {
                    if gains[i] > maxBoost { maxBoost = gains[i] }
                    let freq = Self.frequencies[i]
                    if i == 0 {
                        pendingCoeffs[i] = .lowShelf(frequency: freq, sampleRate: sr, gainDB: gains[i], q: 0.707)
                    } else if i == Self.bandCount - 1 {
                        pendingCoeffs[i] = .highShelf(frequency: freq, sampleRate: sr, gainDB: gains[i], q: 0.707)
                    } else {
                        pendingCoeffs[i] = .peaking(frequency: freq, sampleRate: sr, gainDB: gains[i], q: 1.414)
                    }
                }
            } else {
                for i in 0..<Self.bandCount {
                    pendingCoeffs[i] = BiquadCoefficients()
                }
            }

            // Slot 10: real-time low-pass transition sweep (bypassed at >= 18.5 kHz)
            if pendingFilterCutoffHz < 18500.0 {
                pendingCoeffs[Self.bandCount] = .lowPass(frequency: pendingFilterCutoffHz, sampleRate: sr, q: 0.85)
            } else {
                pendingCoeffs[Self.bandCount] = BiquadCoefficients()
            }

            // Combine automatic EQ headroom + Sound Check loudness normalization
            let eqHeadroomDB = pendingEnabled ? -(maxBoost * 0.70) : 0.0
            let totalGainDB = eqHeadroomDB + pendingNormalizationDB
            pendingPreampLinear = powf(10.0, totalGainDB / 20.0)
        }

        // MARK: Audio-thread API (never blocks)

        func refreshIfNeeded() -> Bool {
            if os_unfair_lock_trylock(lock) {
                if version != appliedVersion {
                    for i in 0..<Self.totalFilterSlots { activeCoeffs[i] = pendingCoeffs[i] }
                    activePreampLinear = pendingPreampLinear
                    activeStereoWidth = pendingStereoWidth
                    activeHiFiLimiter = pendingHiFiLimiter
                    activeHasEQ = pendingEnabled
                    activeHasFilter = !activeCoeffs[Self.bandCount].isIdentity
                    appliedVersion = version
                    var anyEQ = false
                    if activeHasEQ {
                        for i in 0..<Self.bandCount where !activeCoeffs[i].isIdentity { anyEQ = true; break }
                    }
                    activeHasEQ = anyEQ
                    dspActive = anyEQ
                        || activeHasFilter
                        || abs(activePreampLinear - 1.0) > 0.002
                        || abs(activeStereoWidth - 1.0) > 0.002
                }
                os_unfair_lock_unlock(lock)
            }
            return dspActive
        }

        func publishLevel(_ boosted: Float) {
            guard os_unfair_lock_trylock(lock) else { return }
            level = boosted > level ? boosted : level * 0.82 + boosted * 0.18
            os_unfair_lock_unlock(lock)
        }

        func resetStates(channels: Int) {
            let wanted = max(1, min(channels, Self.maxChannels))
            if wanted != stateChannels {
                states.deinitialize(count: stateChannels * Self.totalFilterSlots)
                states.deallocate()
                states = .allocate(capacity: wanted * Self.totalFilterSlots)
                states.initialize(repeating: .init(), count: wanted * Self.totalFilterSlots)
                stateChannels = wanted
            } else {
                for i in 0..<(stateChannels * Self.totalFilterSlots) { states[i] = BiquadState() }
            }
        }
    }

    let box = Box()
    private var mix: AVAudioMix?

    var currentLevel: Float { box.currentLevel }

    func updateEqualizer(enabled: Bool, gains: [Float]) {
        box.setEqualizer(enabled: enabled, gains: gains)
    }

    func updateDSP(
        eqEnabled: Bool,
        gains: [Float],
        normalizationDB: Float,
        stereoWidth: Float,
        filterCutoffHz: Float = 20000,
        hiFiLimiter: Bool = true
    ) {
        box.setDSP(
            eqEnabled: eqEnabled,
            gains: gains,
            normalizationDB: normalizationDB,
            stereoWidth: stereoWidth,
            filterCutoffHz: filterCutoffHz,
            hiFiLimiter: hiFiLimiter
        )
    }

    func updateNormalizationDB(_ db: Float) { box.setNormalizationDB(db) }
    func updateStereoWidth(_ width: Float) { box.setStereoWidth(width) }
    func updateFilterCutoff(_ hz: Float) { box.setFilterCutoff(hz) }
    func updateHiFiLimiter(_ enabled: Bool) { box.setHiFiLimiter(enabled) }

    @MainActor
    func install(
        on item: AVPlayerItem,
        eqEnabled: Bool = false,
        gains: [Float] = EqualizerPreset.flat.gains,
        normalizationDB: Float = 0,
        stereoWidth: Float = 1.0,
        filterCutoffHz: Float = 20000,
        hiFiLimiter: Bool = true
    ) async {
        box.setDSP(
            eqEnabled: eqEnabled,
            gains: gains,
            normalizationDB: normalizationDB,
            stereoWidth: stereoWidth,
            filterCutoffHz: filterCutoffHz,
            hiFiLimiter: hiFiLimiter
        )

        guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }

        let boxPtr = Unmanaged.passRetained(box).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: boxPtr,
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: nil,
            process: tapProcess
        )

        var tapOut: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PostEffects,
            &tapOut
        )
        guard status == noErr, let tap = tapOut else {
            Unmanaged<Box>.fromOpaque(boxPtr).release()
            return
        }

        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [params]
        self.mix = mix
        item.audioMix = mix
    }
}

// MARK: - Studio Soft-Knee Limiter (continuous C1-smooth, zero digital crackle!)

@inline(__always)
private func softLimit(_ x: Float, hiFiEnabled: Bool) -> Float {
    guard hiFiEnabled else {
        return max(-1.0, min(1.0, x))
    }
    // Transparent linear pass below 0.85 (-1.4 dBFS), silky tanh knee above 0.85 to 0.99.
    let knee: Float = 0.85
    let ax = abs(x)
    if ax <= knee { return x }
    let sign: Float = x >= 0 ? 1.0 : -1.0
    let excess = (ax - knee) / (1.0 - knee)
    return sign * (knee + (1.0 - knee) * tanhf(excess))
}

// MARK: - Realtime callbacks (audio render thread)

private func tapInit(_ tap: MTAudioProcessingTap,
                     _ clientInfo: UnsafeMutableRawPointer?,
                     _ tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    tapStorageOut.pointee = clientInfo
}

private func tapFinalize(_ tap: MTAudioProcessingTap) {
    Unmanaged<AudioLevelTap.Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private func tapPrepare(_ tap: MTAudioProcessingTap,
                        _ maxFrames: CMItemCount,
                        _ format: UnsafePointer<AudioStreamBasicDescription>) {
    let box = Unmanaged<AudioLevelTap.Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    box.isFloat = (format.pointee.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    let sr = Float(format.pointee.mSampleRate)
    box.updateSampleRate(sr > 0 ? sr : 48000)
    box.resetStates(channels: Int(format.pointee.mChannelsPerFrame))
}

private func tapProcess(_ tap: MTAudioProcessingTap,
                        _ numberFrames: CMItemCount,
                        _ flags: MTAudioProcessingTapFlags,
                        _ bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
                        _ numberFramesOut: UnsafeMutablePointer<CMItemCount>,
                        _ flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }

    let box = Unmanaged<AudioLevelTap.Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()

    let hasDSP = box.refreshIfNeeded()
    let hasEQ = box.activeHasEQ
    let hasFilter = box.activeHasFilter
    let preamp = box.activePreampLinear
    let width = box.activeStereoWidth
    let hiFi = box.activeHiFiLimiter
    let coeffs = box.activeCoeffs
    let states = box.states
    let eqBands = AudioLevelTap.bandCount
    let totalSlots = eqBands + 1
    let isFloat = box.isFloat
    let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)

    // Gentle Mid/Side Stereo Width enhancer on non-interleaved stereo float buffers
    if hasDSP && isFloat && buffers.count == 2 && abs(width - 1.0) > 0.002,
       let dL = buffers[0].mData, let dR = buffers[1].mData {
        let nL = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
        let nR = Int(buffers[1].mDataByteSize) / MemoryLayout<Float>.size
        let n = min(nL, nR)
        let pL = dL.assumingMemoryBound(to: Float.self)
        let pR = dR.assumingMemoryBound(to: Float.self)
        for i in 0..<n {
            let mid = (pL[i] + pR[i]) * 0.5
            let side = (pL[i] - pR[i]) * 0.5 * width
            pL[i] = mid + side
            pR[i] = mid - side
        }
    }

    var sumRMS: Float = 0
    var counted = 0

    for ch in 0..<min(buffers.count, box.stateChannels) {
        let buffer = buffers[ch]
        guard let data = buffer.mData else { continue }
        let channelStates = states + (ch * totalSlots)
        var rms: Float = 0

        if isFloat {
            let n = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            guard n > 0 else { continue }
            let ptr = data.assumingMemoryBound(to: Float.self)

            if hasDSP {
                for i in 0..<n {
                    var s = ptr[i] * preamp
                    if hasEQ {
                        for band in 0..<eqBands {
                            s = channelStates[band].process(s, coeffs: coeffs[band])
                        }
                    }
                    if hasFilter {
                        s = channelStates[eqBands].process(s, coeffs: coeffs[eqBands])
                    }
                    ptr[i] = softLimit(s, hiFiEnabled: hiFi)
                }
            }

            vDSP_rmsqv(ptr, 1, &rms, vDSP_Length(n))
        } else {
            let n = Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size
            guard n > 0 else { continue }
            let p = data.assumingMemoryBound(to: Int16.self)

            if hasDSP {
                for i in 0..<n {
                    var s = (Float(p[i]) / 32768.0) * preamp
                    if hasEQ {
                        for band in 0..<eqBands {
                            s = channelStates[band].process(s, coeffs: coeffs[band])
                        }
                    }
                    if hasFilter {
                        s = channelStates[eqBands].process(s, coeffs: coeffs[eqBands])
                    }
                    p[i] = Int16(softLimit(s, hiFiEnabled: hiFi) * 32767.0)
                }
            }

            var acc: Float = 0
            for i in 0..<n {
                let s = Float(p[i]) / 32768.0
                acc += s * s
            }
            rms = (acc / Float(n)).squareRoot()
        }

        sumRMS += rms
        counted += 1
    }

    guard counted > 0 else { return }
    box.publishLevel(min(1, (sumRMS / Float(counted)) * 3.2))
}
