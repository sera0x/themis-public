import Foundation

/// AutoMix / DJ transition math, ported from SimpMusic
/// `IosAutoMix.kt` + `TransitionPlanner.kt` + `TrackStructure.kt`
/// (GPL-3.0). Formulas and constants copied exact: fade-length
/// target by BPM, BPM-gap and Camelot key-gap factors, beat-count
/// quantisation, halftime/doubletime speed ratio quantised to 2%,
/// key pitch shift within ±2 semitones, DJ sigmoid filter bounds.
///
/// Metadata source differs: SimpMusic reads BPM/key from Tidal with
/// credentials from its remote config. THEMIS has no Tidal
/// credentials, so the server measures BPM (onset-autocorrelation
/// tempo) and key (chroma profile) from the track's own audio
/// fingerprint and serves them at GET /automix/meta. Same fields
/// (bpm, key, keyScale), honest source label in the payload.
enum AutoMix {
    static let fallbackDurationMs = 24000
    static let minDurationMs = 15000
    static let maxDurationMs = 45000
    static let beatCountOptions = [8, 16, 24, 32, 40, 48, 64, 80, 96]
    static let defaultBeatCount = 32
    static let bpmGapDurationScale = 2.0
    static let unknownGapDefaultFactor = 1.25
    static let djFilterSigmoidK: Float = 6
    static let lpfStartHz: Float = 20000
    static let lpfEndHz: Float = 200
    static let hpfStartHz: Float = 2000
    static let hpfEndHz: Float = 20
    static let bpmRatioMin: Float = 0.75
    static let bpmRatioMax: Float = 1.25
    static let speedPitchStep: Float = 0.02
    static let bpmRampPortion: Float = 0.6

    struct Meta: Decodable, Equatable {
        var videoId: String?
        var bpm: Int?
        var key: String?
        var keyScale: String?
        var camelot: String?
        var source: String?
        var structure: TrackStructure?
        enum CodingKeys: String, CodingKey {
            case bpm, key, camelot, source, structure
            case videoId = "video_id"
            case keyScale = "key_scale"
        }
        var keyLabel: String? {
            guard let key else { return nil }
            let scale = (keyScale?.lowercased().contains("min") == true) ? "min" : "maj"
            return camelot.map { "\(key) \(scale) · \($0)" } ?? "\(key) \(scale)"
        }
    }

    /// Port of SimpMusic TrackStructure (planner fields).
    struct TrackStructure: Decodable, Equatable {
        var bpm: Double?
        var beatMs: Double?
        var firstSoundMs: Int64?
        var lastSoundMs: Int64?
        var musicEndMs: Int64?
        var introEndMs: Int64?
        var lastChorusStartMs: Int64?
        var lastChorusEndMs: Int64?
        var lastDropSecondHalfMs: Int64?
        enum CodingKeys: String, CodingKey {
            case bpm
            case beatMs = "beat_ms"
            case firstSoundMs = "first_sound_ms"
            case lastSoundMs = "last_sound_ms"
            case musicEndMs = "music_end_ms"
            case introEndMs = "intro_end_ms"
            case lastChorusStartMs = "last_chorus_start_ms"
            case lastChorusEndMs = "last_chorus_end_ms"
            case lastDropSecondHalfMs = "last_drop_second_half_ms"
        }
    }

    /// Port of SimpMusic TransitionPlan / TransitionPlanner.plan.
    struct TransitionPlan: Equatable {
        var outgoingStartMs: Int64
        var outgoingEndMs: Int64
        var durationMs: Int64
        var incomingStartMs: Int64
        func startingAt(_ outgoingPositionMs: Int64) -> TransitionPlan? {
            if outgoingPositionMs < outgoingStartMs - 1000 { return nil }
            let late = max(0, outgoingPositionMs - outgoingStartMs)
            if durationMs - late < 1000 { return nil }
            return TransitionPlan(outgoingStartMs: outgoingStartMs + late,
                                  outgoingEndMs: outgoingEndMs,
                                  durationMs: durationMs - late,
                                  incomingStartMs: incomingStartMs + late)
        }
    }

    static func plan(outgoing: TrackStructure, incoming: TrackStructure?,
                     durationMs: Int64, outgoingSpeedRatio: Float) -> TransitionPlan? {
        guard let musicEnd = outgoing.musicEndMs else { return nil }
        let advance = Int64(Double(durationMs) * (1 + (Double(outgoingSpeedRatio) - 1) * (1 - Double(bpmRampPortion) / 2)))
        var secondHalf = outgoing.lastDropSecondHalfMs
        if secondHalf == nil, let dropStart = outgoing.lastChorusStartMs {
            let dropEnd = outgoing.lastChorusEndMs ?? musicEnd
            secondHalf = dropStart + (dropEnd - dropStart) / 2
        }
        let start = max(musicEnd - advance, secondHalf ?? Int64.min)
        if start <= (outgoing.firstSoundMs ?? 0) { return nil }
        let incomingStart = incoming?.introEndMs.map { max(0, $0 - durationMs) } ?? 0
        return TransitionPlan(outgoingStartMs: start, outgoingEndMs: start + advance,
                              durationMs: durationMs, incomingStartMs: incomingStart)
    }

    static func targetDurationMs(bpm: Int) -> Double {
        let clamped = min(max(bpm, 70), 170)
        return 30000.0 - Double(clamped - 70) * 230.0
    }

    static func bpmGapFactor(_ cur: Int, _ next: Int) -> Double {
        guard cur > 0, next > 0 else { return 1 }
        var ratio = Double(next) / Double(cur)
        while ratio > 1.5 { ratio /= 2 }
        while ratio < 0.67 { ratio *= 2 }
        return 1.0 + abs(1.0 - ratio) * bpmGapDurationScale
    }

    struct CamelotCode: Equatable, CustomStringConvertible {
        var number: Int
        var isMinor: Bool
        var description: String { "\(number)\(isMinor ? "A" : "B")" }
    }

    static func keyToSemitone(_ key: String) -> Int {
        var normalized = key.trimmingCharacters(in: .whitespaces)
        normalized = normalized.replacingOccurrences(of: "Sharp", with: "#", options: .caseInsensitive)
        normalized = normalized.replacingOccurrences(of: "Flat", with: "b", options: .caseInsensitive)
        if let first = normalized.first {
            normalized = first.uppercased() + normalized.dropFirst()
        }
        switch normalized {
        case "C": return 0
        case "C#", "Db": return 1
        case "D": return 2
        case "D#", "Eb": return 3
        case "E": return 4
        case "F": return 5
        case "F#", "Gb": return 6
        case "G": return 7
        case "G#", "Ab": return 8
        case "A": return 9
        case "A#", "Bb": return 10
        case "B": return 11
        default: return -1
        }
    }

    static func keyToCamelot(key: String, keyScale: String?) -> CamelotCode? {
        let semitone = keyToSemitone(key)
        guard semitone >= 0 else { return nil }
        let isMinor = keyScale?.uppercased().contains("MIN") == true
        let minorByPitch = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10]
        let majorByPitch = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
        return CamelotCode(number: isMinor ? minorByPitch[semitone] : majorByPitch[semitone],
                           isMinor: isMinor)
    }

    static func camelotDistance(_ a: CamelotCode, _ b: CamelotCode) -> Int {
        let diff = abs(a.number - b.number)
        return min(diff, 12 - diff) + (a.isMinor != b.isMinor ? 1 : 0)
    }

    static func keyGapFactor(cur: Meta?, next: Meta?) -> Double {
        guard let curKey = cur?.key, let nextKey = next?.key,
              let curCamelot = keyToCamelot(key: curKey, keyScale: cur?.keyScale),
              let nextCamelot = keyToCamelot(key: nextKey, keyScale: next?.keyScale)
        else { return unknownGapDefaultFactor }
        switch camelotDistance(curCamelot, nextCamelot) {
        case ...1: return 1.0
        case 2: return 1.1
        case ...4: return 1.25
        default: return 1.4
        }
    }

    /// SimpMusic resolveAutoCrossfadeDurationMs, exact.
    static func durationMs(cur: Meta?, next: Meta?) -> Int {
        guard let curBpm = cur?.bpm, let nextBpm = next?.bpm, curBpm > 0, nextBpm > 0
        else { return fallbackDurationMs }
        let beatMs = 60000.0 / Double(curBpm)
        let adjusted = targetDurationMs(bpm: curBpm)
            * bpmGapFactor(curBpm, nextBpm)
            * keyGapFactor(cur: cur, next: next)
        let best = beatCountOptions.min {
            abs(Double($0) * beatMs - adjusted) < abs(Double($1) * beatMs - adjusted)
        } ?? defaultBeatCount
        return min(max(Int(Double(best) * beatMs), minDurationMs), maxDurationMs)
    }

    static func quantize(_ value: Float) -> Float {
        (value / speedPitchStep).rounded() * speedPitchStep
    }

    /// SimpMusic calculateBpmSpeedRatio, exact.
    static func speedRatio(cur: Meta?, next: Meta?) -> Float {
        guard let curBpm = cur?.bpm, let nextBpm = next?.bpm, curBpm > 0, nextBpm > 0
        else { return 1 }
        var ratio = Float(nextBpm) / Float(curBpm)
        while ratio > 1.5 { ratio /= 2 }
        while ratio < 0.67 { ratio *= 2 }
        guard ratio >= bpmRatioMin, ratio <= bpmRatioMax else { return 1 }
        return quantize(ratio)
    }

    /// SimpMusic calculateKeyPitchRatio, exact.
    static func keyPitchRatio(cur: Meta?, next: Meta?) -> Float {
        guard let curKey = cur?.key, let nextKey = next?.key,
              let curCamelot = keyToCamelot(key: curKey, keyScale: cur?.keyScale),
              let nextCamelot = keyToCamelot(key: nextKey, keyScale: next?.keyScale)
        else { return 1 }
        if camelotDistance(curCamelot, nextCamelot) <= 1 { return 1 }
        let semitone = keyToSemitone(curKey)
        guard semitone >= 0 else { return 1 }
        let minorByPitch = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10]
        let majorByPitch = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
        for shift in [-1, 1, -2, 2] {
            let shifted = (semitone + shift + 12) % 12
            let number = curCamelot.isMinor ? minorByPitch[shifted] : majorByPitch[shifted]
            let code = CamelotCode(number: number, isMinor: curCamelot.isMinor)
            if camelotDistance(code, nextCamelot) <= 1 {
                return Float(exp(log(2.0) * Double(shift) / 12.0))
            }
        }
        return 1
    }

    static func sigmoid(_ t: Float, k: Float = djFilterSigmoidK) -> Float {
        1.0 / (1.0 + exp(-k * (t - 0.5)))
    }

    static func exponentialInterpolate(start: Float, end: Float, t: Float) -> Float {
        guard start > 0, end > 0 else { return end }
        return exp(log(start) + (log(end) - log(start)) * t)
    }

    /// Smoothstep tempo ramp over first bpmRampPortion, then hold.
    static func rampedRatio(target: Float, progress: Float) -> Float {
        let t = min(1, max(0, progress / bpmRampPortion))
        let smooth = t * t * (3 - 2 * t)
        return 1 + (target - 1) * smooth
    }
}
