import Foundation
import AVFoundation
import Accelerate
import Observation

/// DJ transition modes for Pioneer MIXTRAX-style non-stop playback.
enum MixtraxTransitionStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case crossfade = "crossfade"
    case echoOut = "echoOut"
    case filterSweep = "filterSweep"
    case vinylBrake = "vinylBrake"
    case cut = "cut"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .crossfade: return "Crossfade"
        case .echoOut: return "Echo Out"
        case .filterSweep: return "Filter"
        case .vinylBrake: return "Vinyl"
        case .cut: return "Cut"
        }
    }

    var icon: String {
        switch self {
        case .crossfade: return "waveform.path.ecg"
        case .echoOut: return "dot.radiowaves.left.and.right"
        case .filterSweep: return "dial.medium"
        case .vinylBrake: return "record.circle"
        case .cut: return "scissors"
        }
    }
}

/// Cached real audio DSP measurements for an offline track.
struct MixtraxTrackAnalysis: Codable, Sendable {
    var bpm: Double?
    var loudnessDBFS: Double?
    /// Recommended gain adjustment (in dB) to level track toward -14 dBFS ("Sound Check").
    var normalizationGainDB: Float
    var analyzedAt: TimeInterval
}

/// Real on-device audio analyzer using AVAudioFile + Accelerate (vDSP).
/// Estimates BPM (60–180) and RMS loudness for Apple-Music-style Sound Check normalization.
@MainActor
@Observable
final class MixtraxAudioAnalyzer {
    private(set) var cache: [String: MixtraxTrackAnalysis] = [:]
    private(set) var isAnalyzing = false
    private(set) var progressText: String?

    private static let targetLoudnessDBFS: Double = -14.0
    private static let minGainDB: Float = -10.0
    private static let maxGainDB: Float = 8.0

    private let cacheURL: URL
    @ObservationIgnored nonisolated(unsafe) private var batchTask: Task<Void, Never>?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("BotSync", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheURL = dir.appendingPathComponent("audio_analysis.json")
        if let data = try? Data(contentsOf: cacheURL),
           let decoded = try? JSONDecoder().decode([String: MixtraxTrackAnalysis].self, from: data) {
            self.cache = decoded
        }
    }

    func analysis(for track: AudioTrack) -> MixtraxTrackAnalysis? {
        cache[track.remoteUniqueId]
    }

    func bpm(for track: AudioTrack) -> Int? {
        guard let raw = cache[track.remoteUniqueId]?.bpm, raw.isFinite, raw >= 55, raw <= 200 else { return nil }
        return Int(raw.rounded())
    }

    func normalizationGainDB(for track: AudioTrack) -> Float {
        cache[track.remoteUniqueId]?.normalizationGainDB ?? 0
    }

    /// Analyze a single local audio file on a detached background task and cache the result.
    func analyzeIfNeeded(track: AudioTrack, fileURL: URL) async -> MixtraxTrackAnalysis? {
        if let existing = cache[track.remoteUniqueId] { return existing }
        let uid = track.remoteUniqueId
        let result = await Task.detached(priority: .utility) {
            Self.performAnalysis(url: fileURL)
        }.value
        guard let result else { return nil }
        cache[uid] = result
        persist()
        return result
    }

    /// Batch-analyze offline tracks that don't have cached BPM / loudness yet.
    func analyzeMissing(tracks: [AudioTrack], urlProvider: @escaping (AudioTrack) -> URL?) {
        guard !isAnalyzing else { return }
        let pending = tracks.compactMap { track -> (AudioTrack, URL)? in
            guard cache[track.remoteUniqueId] == nil, let url = urlProvider(track) else { return nil }
            return (track, url)
        }
        guard !pending.isEmpty else { return }

        isAnalyzing = true
        progressText = "0/\(pending.count)"

        batchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isAnalyzing = false
                self.progressText = nil
                self.persist()
            }
            var done = 0
            for (track, url) in pending {
                guard !Task.isCancelled else { return }
                let uid = track.remoteUniqueId
                let res = await Task.detached(priority: .utility) {
                    Self.performAnalysis(url: url)
                }.value
                if let res {
                    self.cache[uid] = res
                }
                done += 1
                self.progressText = "\(done)/\(pending.count)"
                if done % 5 == 0 { self.persist() }
            }
        }
    }

    func cancelAnalysis() {
        batchTask?.cancel()
        batchTask = nil
        isAnalyzing = false
        progressText = nil
    }

    /// Sort tracks into a smooth DJ progression using nearest-neighbor BPM matching
    /// (with half/double-time harmonic equivalence). Tracks without BPM follow cleanly at the end.
    func smartBPMOrder(_ tracks: [AudioTrack]) -> [AudioTrack] {
        var withBPM: [(AudioTrack, Double)] = []
        var withoutBPM: [AudioTrack] = []
        for t in tracks {
            if let b = cache[t.remoteUniqueId]?.bpm, b >= 55, b <= 200 {
                withBPM.append((t, b))
            } else {
                withoutBPM.append(t)
            }
        }
        guard withBPM.count > 1 else { return tracks }

        withBPM.sort { $0.1 < $1.1 }
        var remaining = withBPM
        var ordered: [AudioTrack] = []
        // Start near the middle energy so the mix builds naturally.
        let startIdx = remaining.count / 2
        var current = remaining.remove(at: startIdx)
        ordered.append(current.0)

        while !remaining.isEmpty {
            var bestIdx = 0
            var bestDist = Double.greatestFiniteMagnitude
            for (i, candidate) in remaining.enumerated() {
                let d1 = abs(candidate.1 - current.1)
                let d2 = abs(candidate.1 * 2.0 - current.1)
                let d3 = abs(candidate.1 * 0.5 - current.1)
                let dist = min(d1, min(d2, d3))
                if dist < bestDist {
                    bestDist = dist
                    bestIdx = i
                }
            }
            current = remaining.remove(at: bestIdx)
            ordered.append(current.0)
        }
        ordered.append(contentsOf: withoutBPM)
        return ordered
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    // MARK: - Pure DSP (Runs off MainActor)

    nonisolated private static func performAnalysis(url: URL) -> MixtraxTrackAnalysis? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let totalFrames = file.length
        guard sampleRate > 8000, totalFrames > Int64(sampleRate * 4) else { return nil }

        // Analyze up to 35 seconds from the body of the track (skipping intro/outro silence).
        let windowSeconds = min(35.0, Double(totalFrames) / sampleRate * 0.7)
        let framesToRead = AVAudioFrameCount(max(sampleRate * 4, sampleRate * windowSeconds))
        let startFrame = max(0, (totalFrames - Int64(framesToRead)) / 2)
        file.framePosition = startFrame

        let chunkFrames: AVAudioFrameCount = 4096
        let channels = Int(format.channelCount)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkFrames) else { return nil }

        let targetEnvelopeRate = 100.0 // 100 Hz onset envelope (10ms hops)
        let hopSamples = max(1, Int(sampleRate / targetEnvelopeRate))

        var energyEnvelope: [Float] = []
        energyEnvelope.reserveCapacity(Int(windowSeconds * targetEnvelopeRate) + 16)

        var sumSquares: Double = 0
        var totalSamples: Int64 = 0
        var hopAcc: Double = 0
        var hopCount = 0
        var framesReadTotal: AVAudioFrameCount = 0

        while framesReadTotal < framesToRead {
            let remaining = framesToRead - framesReadTotal
            let request = min(chunkFrames, remaining)
            do {
                try file.read(into: buffer, frameCount: request)
            } catch {
                break
            }
            let got = Int(buffer.frameLength)
            if got == 0 { break }
            guard let floatData = buffer.floatChannelData else { break }

            if channels == 1 {
                let p0 = floatData[0]
                for i in 0..<got {
                    let s = Double(p0[i])
                    let sq = s * s
                    sumSquares += sq
                    hopAcc += sq
                    hopCount += 1
                    totalSamples += 1
                    if hopCount >= hopSamples {
                        energyEnvelope.append(Float((hopAcc / Double(hopCount)).squareRoot()))
                        hopAcc = 0
                        hopCount = 0
                    }
                }
            } else {
                let p0 = floatData[0]
                let p1 = floatData[1]
                for i in 0..<got {
                    let s = (Double(p0[i]) + Double(p1[i])) * 0.5
                    let sq = s * s
                    sumSquares += sq
                    hopAcc += sq
                    hopCount += 1
                    totalSamples += 1
                    if hopCount >= hopSamples {
                        energyEnvelope.append(Float((hopAcc / Double(hopCount)).squareRoot()))
                        hopAcc = 0
                        hopCount = 0
                    }
                }
            }
            framesReadTotal += buffer.frameLength
        }

        guard totalSamples > 0 else { return nil }
        let rms = max(1e-7, (sumSquares / Double(totalSamples)).squareRoot())
        let dbfs = 20.0 * log10(rms)
        let rawGain = Float(targetLoudnessDBFS - dbfs)
        let clampedGain = max(minGainDB, min(maxGainDB, rawGain))

        // Onset strength envelope (positive half-wave rectified first derivative)
        var onset = [Float](repeating: 0, count: max(0, energyEnvelope.count - 1))
        if energyEnvelope.count > 1 {
            for i in 1..<energyEnvelope.count {
                let diff = energyEnvelope[i] - energyEnvelope[i - 1]
                onset[i - 1] = diff > 0 ? diff : 0
            }
        }

        let estimatedBPM = estimateBPM(onset: onset, envelopeRate: targetEnvelopeRate)
        return MixtraxTrackAnalysis(
            bpm: estimatedBPM,
            loudnessDBFS: dbfs,
            normalizationGainDB: clampedGain,
            analyzedAt: Date().timeIntervalSince1970
        )
    }

    nonisolated private static func estimateBPM(onset: [Float], envelopeRate: Double) -> Double? {
        guard onset.count >= 400 else { return nil }

        // Remove mean so autocorrelation focuses on periodicity.
        var mean: Float = 0
        vDSP_meanv(onset, 1, &mean, vDSP_Length(onset.count))
        var centered = [Float](repeating: 0, count: onset.count)
        var negMean = -mean
        vDSP_vsadd(onset, 1, &negMean, &centered, 1, vDSP_Length(onset.count))

        let minBPM = 65.0
        let maxBPM = 175.0
        let minLag = max(1, Int((60.0 * envelopeRate / maxBPM).rounded()))
        let maxLag = min(centered.count / 2, Int((60.0 * envelopeRate / minBPM).rounded()))
        guard maxLag > minLag else { return nil }

        var bestLag = minLag
        var bestScore: Float = -Float.greatestFiniteMagnitude
        let n = centered.count

        for lag in minLag...maxLag {
            let len = n - lag
            var dot: Float = 0
            centered.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                vDSP_dotpr(base, 1, base + lag, 1, &dot, vDSP_Length(len))
            }
            let normalized = dot / Float(len)
            // Gentle perceptual weighting favoring the natural 95–138 BPM dance/pop range.
            let bpm = 60.0 * envelopeRate / Double(lag)
            let weight: Float = Float(exp(-0.5 * pow((bpm - 118.0) / 42.0, 2.0)))
            let weighted = normalized * (0.7 + 0.3 * weight)
            if weighted > bestScore {
                bestScore = weighted
                bestLag = lag
            }
        }

        let rawBPM = 60.0 * envelopeRate / Double(bestLag)
        guard rawBPM.isFinite, rawBPM >= 55, rawBPM <= 200 else { return nil }
        return (rawBPM * 10.0).rounded() / 10.0
    }
}
