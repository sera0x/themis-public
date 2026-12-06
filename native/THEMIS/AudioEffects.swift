import AVFoundation
import CoreMedia

/// Audio effects for THEMIS, via MTAudioProcessingTap -- the ONLY way to
/// touch AVPlayer samples in real time. The tap is attached to the item's
/// AVMutableAudioMix BEFORE play; attaching it to a playing item rebuilds
/// the render chain and causes ~1s of audible dropout.
///
/// Installed by AudioTap (AudioTap.swift): ONE combined tap per item,
/// shared with the visualizer. An item has a single audioMix, so the
/// old installer here and the visualizer's installer overwrote each
/// other and the effects tap never ran (1.17df). The DSP itself
/// (TapState, below) is unchanged.
///
/// Effects (all in one tap, in order):
///  1. Sing (vocal removal): mid/side centre pull-out. The vocal is
///     usually centred (equal in L and R); subtracting a fraction of the
///     mid (L+R)/2 from each channel pulls the centre down. Amount 0.75
///     with a smoothed ramp so toggling it does not click.
///  2. Reverb: Schroeder -- 4 comb filters (feedback 0.84) in parallel
///     into 2 allpass filters in series. Delays scale with sample rate.
///  3. Crossfeed: a little of the other channel mixed in at a 1ms delay,
///     so headphones sound less hard-panned. Amount 0.3.
///
/// The process callback is real-time: no allocation, no locks, no ARC.
/// State lives in a plain class allocated in the tap init, freed in the
/// finalize callback.
struct AudioEffectSettings {
    var sing: Bool = false
    var singAmount: Float = 0.75
    var reverb: Bool = false
    var reverbMix: Float = 0.25
    var crossfeed: Bool = false
    var crossfeedAmount: Float = 0.3

    static let defaultsKey = "themis.audioEffects"

    static func load() -> AudioEffectSettings {
        guard let d = UserDefaults.standard.dictionary(forKey: defaultsKey) else { return AudioEffectSettings() }
        var s = AudioEffectSettings()
        s.sing = d["sing"] as? Bool ?? false
        s.singAmount = d["singAmount"] as? Float ?? 0.75
        s.reverb = d["reverb"] as? Bool ?? false
        s.reverbMix = d["reverbMix"] as? Float ?? 0.25
        s.crossfeed = d["crossfeed"] as? Bool ?? false
        return s
    }

    func save() {
        UserDefaults.standard.set([
            "sing": sing,
            "singAmount": singAmount,
            "reverb": reverb,
            "reverbMix": reverbMix,
            "crossfeed": crossfeed,
        ], forKey: Self.defaultsKey)
    }

    var anyOn: Bool { sing || reverb || crossfeed }
}

final class AudioEffects {
    static let shared = AudioEffects()
    var settings = AudioEffectSettings.load() {
        didSet { settings.save() }
    }

    /// NOTE (1.17df): the tap installer used to live here
    /// (`audioMix(for:)`), but an item has ONE audioMix and this
    /// installer and the visualizer's overwrote each other. The
    /// single combined installer is AudioTap (AudioTap.swift).

    /// The reverb delay lines are reference types (DelayLine), not
    /// [[Float]]: the old code did `var line = combs[ch][t];
    /// line[idx] = ...; combs[ch][t] = line` per sample, and Swift
    /// arrays are copy-on-write, so EVERY sample copied a ~50k-float
    /// buffer and wrote it back -- ~1MB of memcpy per sample, ~44GB/s
    /// at 44.1kHz. The audio thread saturated, the UI starved, and the
    /// app froze the moment a track played with reverb on (1.17df made
    /// the tap actually run, which is when this started). A DelayLine
    /// mutates its buffer in place: O(1) per sample, no copies.
    final class DelayLine {
        var buf: [Float]
        var pos = 0
        init(count: Int) { buf = [Float](repeating: 0, count: max(1, count)) }
        @inline(__always) func read() -> Float { buf[pos] }
        @inline(__always) func write(_ x: Float) {
            buf[pos] = x
            pos += 1
            if pos >= buf.count { pos = 0 }
        }
    }

    /// Per-tap mutable state. The process callback touches only these
    /// fields, so it never allocates or locks.
    final class TapState {
        var settings: AudioEffectSettings
        var sampleRate: Double = 44100
        var channels: Int = 2
        var singRamp: Float = 0
        // Schroeder reverb, per channel: 4 combs, then 2 allpass.
        // DelayLine (reference type): per-sample writes mutate the
        // buffer in place instead of copying it (see DelayLine).
        var combs: [[DelayLine]] = []
        var allpass: [[DelayLine]] = []
        // Crossfeed: 1ms delay line per channel.
        var xfeed: [[Float]] = []
        var xfeedPos: [Int] = []
        var xfeedLen: Int = 0

        init(settings: AudioEffectSettings) {
            self.settings = settings
            self.singRamp = settings.sing ? 1 : 0
        }

        func prepare(sampleRate: Double, channels: Int) {
            self.sampleRate = sampleRate
            self.channels = max(1, channels)
            let combMs: [Double] = [1116, 1188, 1277, 1356]
            combs = (0..<self.channels).map { _ in
                combMs.map { ms in DelayLine(count: Int(ms * sampleRate / 1000)) }
            }
            let apMs: [Double] = [556, 441]
            allpass = (0..<self.channels).map { _ in
                apMs.map { ms in DelayLine(count: Int(ms * sampleRate / 1000)) }
            }
            xfeedLen = max(1, Int(0.001 * sampleRate))
            xfeed = (0..<self.channels).map { _ in [Float](repeating: 0, count: xfeedLen) }
            xfeedPos = [Int](repeating: 0, count: self.channels)
        }

        func process(_ ablPtr: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            // (dt/150) Live settings: refresh the snapshot from the shared
            // settings every buffer, so the vocal/reverb sliders move the
            // sound mid-song instead of waiting for the next track. A
            // struct copy, no allocation, safe on the real-time thread
            // (the didSet only fires on write).
            settings = AudioEffects.shared.settings
            guard channels >= 1, frames > 0 else { return }
            let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
            guard abl.count >= 1 else { return }
            let buf = abl[0]
            guard let mData = buf.mData else { return }
            let p = mData.assumingMemoryBound(to: Float.self)
            let isInterleaved = channels >= 2 && buf.mNumberChannels >= 2
            let target: Float = settings.sing ? settings.singAmount : 0
            let step: Float = 1.0 / Float(max(1, sampleRate * 0.01))
            for f in 0..<frames {
                if singRamp < target { singRamp = min(target, singRamp + step) }
                else if singRamp > target { singRamp = max(target, singRamp - step) }
                var l: Float, r: Float
                if isInterleaved {
                    l = p[f * 2]; r = p[f * 2 + 1]
                } else {
                    l = p[f]; r = l
                }
                // 1. Sing: pull the centre (mid) down.
                if singRamp > 0 {
                    let mid = (l + r) * 0.5
                    l -= mid * singRamp
                    r -= mid * singRamp
                }
                // 2. Reverb (Schroeder) on the wet path.
                if settings.reverb {
                    let wet = settings.reverbMix
                    l = l * (1 - wet) + reverbSample(l, ch: 0) * wet
                    r = r * (1 - wet) + reverbSample(r, ch: min(1, channels - 1)) * wet
                }
                // 3. Crossfeed: a little of the other channel, 1ms late.
                if settings.crossfeed, channels >= 2 {
                    let a = settings.crossfeedAmount
                    let dl = xfeed[0][xfeedPos[0]]
                    let dr = xfeed[1][xfeedPos[1]]
                    xfeed[0][xfeedPos[0]] = l
                    xfeed[1][xfeedPos[1]] = r
                    xfeedPos[0] = (xfeedPos[0] + 1) % xfeedLen
                    xfeedPos[1] = (xfeedPos[1] + 1) % xfeedLen
                    l = l * (1 - a) + dr * a
                    r = r * (1 - a) + dl * a
                }
                if isInterleaved {
                    p[f * 2] = l; p[f * 2 + 1] = r
                } else {
                    p[f] = l
                }
            }
        }

        private func reverbSample(_ x: Float, ch: Int) -> Float {
            guard ch < combs.count, ch < allpass.count else { return x }
            var sum: Float = 0
            for t in 0..<4 {
                let line = combs[ch][t]
                let delayed = line.read()
                line.write(x + delayed * 0.84)
                sum += delayed
            }
            var y = sum * 0.25
            for t in 0..<2 {
                let line = allpass[ch][t]
                let delayed = line.read()
                let out = -y + delayed
                line.write(y + delayed * 0.5)
                y = out
            }
            return y
        }
    }
}
