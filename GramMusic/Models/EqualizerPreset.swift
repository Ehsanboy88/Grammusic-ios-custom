import Foundation

/// One frequency band in the 10-band graphic equalizer.
public struct EqualizerBand: Identifiable, Hashable, Sendable {
    public let id: Int
    /// Center / cutoff frequency in Hz.
    public let frequency: Float
    /// Display label for UI (e.g. "32 Hz", "1 kHz").
    public let label: String
    /// Gain in decibels (-12.0 ... +12.0 dB).
    public var gain: Float

    public init(id: Int, frequency: Float, label: String, gain: Float = 0) {
        self.id = id
        self.frequency = frequency
        self.label = label
        self.gain = gain
    }
}

/// Studio-tuned 10-band audio equalizer presets (compatible with Apple Music / Pioneer aesthetics).
public enum EqualizerPreset: String, CaseIterable, Identifiable, Sendable, Equatable, Hashable {
    case flat = "Flat"
    case harmanCurve = "Harman Curve"
    case pioneerPunch = "Pioneer Punch"
    case jblSignature = "JBL Signature"
    case carBass = "Car Bass"
    case electronic = "Electronic"
    case vocalBooster = "Vocal Booster"
    case night = "Night"
    case bassBooster = "Bass Booster"
    case bassReducer = "Bass Reducer"
    case trebleBooster = "Treble Booster"
    case acoustic = "Acoustic"
    case rock = "Rock"
    case pop = "Pop"
    case hipHop = "Hip-Hop"
    case jazz = "Jazz"
    case classical = "Classical"
    case custom = "Custom"

    public var id: String { rawValue }

    /// Standard ISO 10-band octave centers in Hz.
    public static let defaultFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    public static let bandLabels: [String] = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    /// Gain values (in dB) for each of the 10 bands.
    public var gains: [Float] {
        switch self {
        case .flat:          return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .harmanCurve:   return [4.5, 4.0, 2.0, 0.5, -0.5, 0.0, 1.0, 2.0, 2.5, 2.0]
        case .pioneerPunch:  return [5.0, 6.0, 4.0, 1.0, -1.0, 0.5, 2.0, 3.5, 4.0, 3.0]
        case .jblSignature:  return [6.0, 5.5, 3.0, 0.0, -1.0, 0.0, 1.0, 2.5, 3.5, 3.0]
        case .carBass:       return [5.5, 6.0, 4.0, 1.5, -0.5, 0.0, 1.0, 2.0, 2.5, 2.0]
        case .electronic:    return [5.0, 4.5, 2.5, 0.0, -1.0, 1.0, 1.5, 3.0, 4.0, 4.5]
        case .vocalBooster:  return [-2.0, -1.5, 0.0, 1.5, 3.5, 4.5, 3.5, 2.0, 0.5, -0.5]
        case .night:         return [2.0, 2.5, 1.5, 0.5, 0.0, 0.5, 1.0, 0.5, -1.0, -2.0]
        case .bassBooster:   return [5.0, 5.5, 4.0, 2.5, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        case .bassReducer:   return [-6.0, -5.0, -3.5, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        case .trebleBooster: return [0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.5, 4.0, 5.0, 5.5]
        case .acoustic:      return [3.5, 3.0, 2.0, 1.0, 1.5, 1.5, 2.5, 3.0, 3.5, 2.5]
        case .rock:          return [4.5, 3.5, 2.0, 0.0, -1.5, -1.0, 1.0, 3.0, 4.0, 4.5]
        case .pop:           return [-1.0, 1.5, 3.0, 3.5, 2.0, 0.5, -0.5, 1.0, 2.0, 2.0]
        case .hipHop:        return [5.5, 5.0, 3.0, 1.0, -0.5, 0.0, 1.5, 2.0, 2.5, 3.0]
        case .jazz:          return [3.0, 2.5, 1.0, 1.5, -0.5, 0.0, 0.5, 1.5, 2.5, 3.0]
        case .classical:     return [3.5, 3.0, 2.0, 1.5, 0.0, 0.0, 1.0, 2.5, 3.0, 3.5]
        case .custom:        return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        }
    }

    public static func makeBands(gains: [Float]) -> [EqualizerBand] {
        (0..<defaultFrequencies.count).map { i in
            EqualizerBand(
                id: i,
                frequency: defaultFrequencies[i],
                label: bandLabels[i],
                gain: gains.indices.contains(i) ? gains[i] : 0
            )
        }
    }
}
