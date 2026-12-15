import Foundation
// Ported exact from SimpMusic IosAutoMix.kt (GPL-3.0)
enum AutoMix {
    static func targetDurationMs(bpm: Int) -> Double {
        let c = min(max(bpm, 70), 170)
        return 30000.0 - Double(c - 70) * 230.0
    }
    static func bpmGapFactor(_ cur: Int, _ next: Int) -> Double {
        var ratio = Double(next) / Double(cur)
        while ratio > 1.5 { ratio /= 2 }
        while ratio < 0.67 { ratio *= 2 }
        return 1.0 + abs(1.0 - ratio) * 2.0
    }
    static func durationMs(curBpm: Int?, nextBpm: Int?, keyFactor: Double = 1.25) -> Int {
        guard let cur = curBpm, let next = nextBpm, cur > 0, next > 0 else { return 24000 }
        let beatMs = 60000.0 / Double(cur)
        let adjusted = targetDurationMs(bpm: cur) * bpmGapFactor(cur, next) * keyFactor
        let best = [8,16,24,32,40,48,64,80,96].min { abs(Double($0)*beatMs - adjusted) < abs(Double($1)*beatMs - adjusted) } ?? 32
        return min(max(Int(Double(best) * beatMs), 15000), 45000)
    }
    static func speedRatio(curBpm: Int?, nextBpm: Int?) -> Float {
        guard let cur = curBpm, let next = nextBpm, cur > 0, next > 0 else { return 1 }
        var ratio = Float(next) / Float(cur)
        while ratio > 1.5 { ratio /= 2 }
        while ratio < 0.67 { ratio *= 2 }
        guard ratio >= 0.75, ratio <= 1.25 else { return 1 }
        return (ratio / 0.02).rounded() * 0.02
    }
}
