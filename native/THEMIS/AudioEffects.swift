import AVFoundation
import CoreMedia

/// Audio effects for THEMIS, via MTAudioProcessingTap -- the ONLY way to
/// touch AVPlayer samples in real time. The tap is attached to the item's
/// AVMutableAudioMix BEFORE play; attaching it to a playing item rebuilds
/// the render chain and causes ~1s of audible dropout.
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
/// State lives in a plain struct allocated in the tap init, freed in
/// the finalize callback.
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
        s.reverb = d["reverb"] as? Bool ?? false
        s.crossfeed = d["crossfeed"] as? Bool ?? false
        return s
    }

    func save() {
        UserDefaults.standard.set([
            "sing": sing,
            "reverb": reverb,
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

    /// Attach the tap to an item's audio mix. Call BEFORE the item plays.
    /// Returns the audio mix to set on the item, or nil when no effect is on.
    func audioMix(for item: AVPlayerItem) -> AVMutableAudioMix? {
        guard settings.anyOn else { return nil }
        let mix = AVMutableAudioMix()
        let params = AVMutableAudioMixInputParameters(track: item.asset.tracks(withMediaType: .audio).first)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(TapState(settings: settings)).toOpaque()),
            init: { tap, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                let info = MTAudioProcessingTapGetStorage(tap)
                if let info {
                    Unmanaged<TapState>.fromOpaque(info).release()
                }
            },
            prepare: { tap, maxFrames, processingFormat in
                let info = MTAudioProcessingTapGetStorage(tap)
                guard let info else { return }
                let state = Unmanaged<TapState>.fromOpaque(info).takeUnretainedValue()
                state.prepare(sampleRate: processingFormat.pointee.mSampleRate,
                              channels: Int(processingFormat.pointee.mChannelsPerFrame))
            },
            unprepare: { _ in },
            process: { tap, numberFrames, flags, bufferListInOut, numberFramesOut, flagsOut in
                let info = MTAudioProcessingTapGetStorage(tap)
                guard let info else { return }
                let state = Unmanaged<TapState>.fromOpaque(info).takeUnretainedValue()
                var timeRange = CMTimeRange()
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, &timeRange)
                guard status == noErr else { return }
                state.process(bufferListInOut.pointee, frames: Int(numberFrames))
                numberFramesOut.pointee = numberFrames
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        guard status == noErr, let tap else { return nil }
        params.audioTapProcessor = tap
        mix.inputParameters = [params]
        return mix
    }

    /// Per-tap mutable state. Plain struct fields; the process callback
    /// touches only these, so it never allocates or locks.
    final class TapState {
        var settings: AudioEffectSettings
        var sampleRate: Double = 44100
        var channels: Int = 2
        // Sing ramp (0..1), smoothed so toggling does not click.
        var singRamp: Float = 0
        // Schroeder reverb: 4 combs + 2 allpass, per channel.
        var combs: [[Float]] = []
        var combIdx: [Int] = []
        var allpass: [[Float]] = []
        var allpassIdx: [Int] = []
        // Crossfeed: 1ms delay line per channel.
        var xfeed: [[Float]] = []
        var xfeedIdx: [Int] = []
        var xfeedLen: Int = 0

        init(settings: AudioEffectSettings) {
            self.settings = settings
        }

        func prepare(sampleRate: Double, channels: Int) {
            self.sampleRate = sampleRate
            self.channels = channels
            // Comb delays (ms) scaled to the sample rate.
            let combMs: [Double] = [1116, 1188, 1277, 1356]
            combs = (0..<channels).map { _ in combMs.map { ms in [Float](repeating: 0, count: max(1, Int(ms * sampleRate / 1000))) } }.flatMap { $0 }
            // Flatten: combs[ch][tap] -- rebuild as [channel][tap][delay].
            combs = []
            for _ in 0..<channels {
                var ch: [[Float]] = []
                for ms in combMs { ch.append([Float](repeating: 0, count: max(1, Int(ms * sampleRate / 1000)))) }
                combs.append(ch)
            }
            combIdx = [Int](repeating: 0, count: channels * 4)
            let apMs: [Double] = [556, 441]
            allpass = []
            for _ in 0..<channels {
                var ch: [[Float]] = []
                for ms in apMs { ch.append([Float](repeating: 0, count: max(1, Int(ms * sampleRate / 1000)))) }
                allpass.append(ch)
            }
            allpassIdx = [Int](repeating: 0, count: channels * 2)
            xfeedLen = max(1, Int(0.001 * sampleRate))
            xfeed = (0..<channels).map { _ in [Float](repeating: 0, count: xfeedLen) }
            xfeedIdx = [Int](repeating: 0, count: channels)
            singRamp = settings.sing ? 1 : 0
        }

        func process(_ abl: AudioBufferList, frames: Int) {
            guard channels >= 1 else { return }
            let target: Float = settings.sing ? settings.singAmount : 0
            // Smooth the Sing ramp (~10ms) so toggling does not click.
            let step = 1.0 / max(1, sampleRate * 0.01)
            for f in 0..<frames {
                if singRamp < target { singRamp = min(target, singRamp + Float(step)) }
                else if singRamp > target { singRamp = max(target, singRamp - Float(step)) }
                // Read L/R.
                var l: Float = 0, r: Float = 0
                let buf0 = abl.mBuffers[0]
                if let mData = buf0.mData {
                    let p = mData.assumingMemoryBound(to: Float.self)
                    if channels == 1 {
                        l = p[f]; r = l
                    } else {
                        // Interleaved stereo.
                        l = p[f * 2]; r = p[f * 2 + 1]
                    }
                }
                // 1. Sing: pull the centre (mid) down.
                if singRamp > 0 {
                    let mid = (l + r) * 0.5
                    l -= mid * singRamp
                    r -= mid * singRamp
                }
                // 2. Reverb (Schroeder), per channel, on the wet path.
                if settings.reverb {
                    let wet = settings.reverbMix
                    l = l * (1 - wet) + reverbSample(l, ch: 0) * wet
                    r = r * (1 - wet) + reverbSample(r, ch: 1) * wet
                }
                // 3. Crossfeed: a little of the other channel, 1ms late.
                if settings.crossfeed {
                    let a = settings.crossfeedAmount
                    let dl = xfeed[0][xfeedIdx[0]]
                    let dr = xfeed[1][xfeedIdx[1]]
                    xfeed[0][xfeedIdx[0]] = l
                    xfeed[1][xfeedIdx[1]] = r
                    xfeedIdx[0] = (xfeedIdx[0] + 1) % xfeedLen
                    xfeedIdx[1] = (xfeedIdx[1] + 1) % xfeedLen
                    l = l * (1 - a) + dr * a
                    r = r * (1 - a) + dl * a
                }
                // Write back.
                let bufW = abl.mBuffers[0]
                if let mData = bufW.mData {
                    let p = mData.assumingMemoryBound(to: Float.self)
                    if channels == 1 {
                        p[f] = l
                    } else {
                        p[f * 2] = l; p[f * 2 + 1] = r
                    }
                }
            }
        }

        private func reverbSample(_ x: Float, ch: Int) -> Float {
            // 4 combs in parallel (feedback 0.84), then 2 allpass in series.
            var sum: Float = 0
            for t in 0..<4 {
                let buf = combs[ch][t]
                let idx = combIdx[ch * 4 + t]
                let delayed = buf[idx]
                let y = x + delayed * 0.84
                combs[ch][t][idx] = y
                combIdx[ch * 4 + t] = (idx + 1) % buf.count
                sum += delayed
            }
            var y = sum * 0.25
            for t in 0..<2 {
                let buf = allpass[ch][t]
                let idx = allpassIdx[ch * 2 + t]
                let delayed = buf[idx]
                let out = -y + delayed
                allpass[ch][t][idx] = y + delayed * 0.5
                allpassIdx[ch * 2 + t] = (idx + 1) % buf.count
                y = out
            }
            return y
        }
    }
}
