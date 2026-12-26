import AVFoundation
import CoreMedia
import Observation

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
///  1. Crossfeed: a little of the other channel mixed in at a 1ms delay,
///     so headphones sound less hard-panned. Amount 0.3.
/// Sing (vocal level, mid-side) lives in Now Playing now (Excel:
/// before freeze). Reverb stays removed.
///
/// The process callback is real-time: no allocation, no locks, no ARC.
/// State lives in a plain class allocated in the tap init, freed in the
/// finalize callback.
struct AudioEffectSettings {
    var crossfeed: Bool = false
    var crossfeedAmount: Float = 0.3
    var vocalLevel: Float = 1.0 // Sing: 1 full vocals, 0 removed

    static let defaultsKey = "themis.audioEffects"

    static func load() -> AudioEffectSettings {
        guard let d = UserDefaults.standard.dictionary(forKey: defaultsKey) else { return AudioEffectSettings() }
        var s = AudioEffectSettings()
        s.crossfeed = d["crossfeed"] as? Bool ?? false
        s.vocalLevel = d["vocalLevel"] as? Float ?? 1.0
        return s
    }

    func save() {
        UserDefaults.standard.set([
            "crossfeed": crossfeed,
            "vocalLevel": vocalLevel,
        ], forKey: Self.defaultsKey)
    }

    var anyOn: Bool { crossfeed || vocalLevel < 0.99 }
}

/// Live values the real-time tap reads every buffer. Written on the
/// main thread (Sing slider, AutoMix fade), read on the audio
/// thread. Aligned Float/Bool loads/stores only -- no locks, no
/// allocation, no UserDefaults on the render thread (the 1.17df
/// freeze). A torn read is impossible for aligned 32-bit values on
/// arm64; a one-buffer-stale value is inaudible.
final class LiveAudio {
    static let shared = LiveAudio()
    var vocalLevel: Float = AudioEffectSettings.load().vocalLevel
    // AutoMix DJ filter sweep (SimpMusic bounds in AutoMix.swift).
    var djActive = false
    var djOutgoingHash = 0
    var lpfCutoffHz: Float = AutoMix.lpfStartHz
    var hpfCutoffHz: Float = AutoMix.hpfEndHz
}

@Observable
final class AudioEffects {
    static let shared = AudioEffects()
    var settings = AudioEffectSettings.load() {
        didSet {
            settings.save()
            LiveAudio.shared.vocalLevel = settings.vocalLevel
        }
    }

    /// NOTE (1.17df): the tap installer used to live here
    /// (`audioMix(for:)`), but an item has ONE audioMix and this
    /// installer and the visualizer's overwrote each other. The
    /// single combined installer is AudioTap (AudioTap.swift).

    /// Per-tap mutable state. The process callback touches only these
    /// fields, so it never allocates or locks.
    final class TapState {
        var settings: AudioEffectSettings
        var sampleRate: Double = 44100
        var channels: Int = 2
        // Crossfeed: 1ms delay line per channel.
        var xfeed: [[Float]] = []
        var xfeedPos: [Int] = []
        var xfeedLen: Int = 0
        var playerHash: Int = 0
        // One-pole DJ filter state, per channel.
        var lpState: [Float] = [0, 0]
        var hpState: [Float] = [0, 0]
        var hpPrev: [Float] = [0, 0]

        init(settings: AudioEffectSettings) {
            self.settings = settings
        }

        func prepare(sampleRate: Double, channels: Int) {
            self.sampleRate = sampleRate
            self.channels = max(1, channels)
            xfeedLen = max(1, Int(0.001 * sampleRate))
            xfeed = (0..<self.channels).map { _ in [Float](repeating: 0, count: xfeedLen) }
            xfeedPos = [Int](repeating: 0, count: self.channels)
        }

        func process(_ ablPtr: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            // (build 62, E snapshot test) Use ONLY the creation-time
            // snapshot in `settings`. Re-reading AudioEffects.shared
            // .settings every buffer crosses threads on the real-time
            // audio thread, and its writer (didSet) does a
            // UserDefaults.set (lock/disk). When the writer wins the
            // render thread blocks and currentTime freezes at 0:00.
            // The crossfeed toggle therefore takes effect on the NEXT
            // track, not mid-song (as AudioTap.swift documents).
            guard channels >= 1, frames > 0 else { return }
            let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
            guard abl.count >= 1 else { return }
            let buf = abl[0]
            guard let mData = buf.mData else { return }
            let p = mData.assumingMemoryBound(to: Float.self)
            let isInterleaved = channels >= 2 && buf.mNumberChannels >= 2
            for f in 0..<frames {
                var l: Float, r: Float
                if isInterleaved {
                    l = p[f * 2]; r = p[f * 2 + 1]
                } else {
                    l = p[f]; r = l
                }
                // Crossfeed: a little of the other channel, 1ms late.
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
                // Sing: scale the mid (center/vocals), keep the
                // sides. LIVE level (Now Playing slider), not the
                // creation snapshot, so it works mid-song.
                let vocal = LiveAudio.shared.vocalLevel
                if vocal < 0.99, channels >= 2 {
                    let mid = (l + r) * 0.5, side = (l - r) * 0.5
                    let m = mid * vocal
                    l = m + side; r = m - side
                }
                // AutoMix DJ sweep: outgoing low-pass closes
                // 20kHz -> 200Hz, incoming high-pass opens
                // 2kHz -> 20Hz (SimpMusic IosAutoMix bounds).
                if LiveAudio.shared.djActive {
                    let sr = Float(sampleRate)
                    if playerHash == LiveAudio.shared.djOutgoingHash {
                        let fc = LiveAudio.shared.lpfCutoffHz
                        let a = 1 - exp(-2 * Float.pi * fc / sr)
                        lpState[0] += a * (l - lpState[0]); l = lpState[0]
                        lpState[1] += a * (r - lpState[1]); r = lpState[1]
                    } else {
                        let fc = LiveAudio.shared.hpfCutoffHz
                        let a = 1 - exp(-2 * Float.pi * fc / sr)
                        hpState[0] += a * (l - hpState[0])
                        hpState[1] += a * (r - hpState[1])
                        l -= hpState[0]; r -= hpState[1]
                    }
                }
                if isInterleaved {
                    p[f * 2] = l; p[f * 2 + 1] = r
                } else {
                    p[f] = l
                }
            }
        }

    }
}
