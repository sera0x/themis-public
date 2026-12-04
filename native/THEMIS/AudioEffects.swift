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
        guard let audioTrack = item.asset.tracks(withMediaType: .audio).first else { return nil }
        let mix = AVMutableAudioMix()
        let params = AVMutableAudioMixInputParameters(track: audioTrack)
        let state = TapState(settings: settings)
        let clientInfo = UnsafeMutableRawPointer(Unmanaged.passRetained(state).toOpaque())
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: clientInfo,
            init: { _, clientInfo, tapStorageOut in
                tapStorageOut.pointee = clientInfo
            },
            finalize: { tap in
                if let info = MTAudioProcessingTapGetStorage(tap) {
                    Unmanaged<TapState>.fromOpaque(info).release()
                }
            },
            prepare: { tap, _, processingFormat in
                guard let info = MTAudioProcessingTapGetStorage(tap) else { return }
                let state = Unmanaged<TapState>.fromOpaque(info).takeUnretainedValue()
                let fmt = processingFormat.pointee
                state.prepare(sampleRate: fmt.mSampleRate, channels: Int(fmt.mChannelsPerFrame))
            },
            unprepare: { _ in },
            process: { tap, numberFrames, flags, bufferListInOut, numberFramesOut, flagsOut in
                guard let info = MTAudioProcessingTapGetStorage(tap) else { return }
                let state = Unmanaged<TapState>.fromOpaque(info).takeUnretainedValue()
                var framesOut: CMItemCount = 0
                let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut, flagsOut, nil, &framesOut)
                guard status == noErr else { return }
                state.process(bufferListInOut, frames: Int(numberFrames))
                numberFramesOut.pointee = numberFrames
            }
        )
        var tap: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap)
        guard status == noErr, let tap else {
            Unmanaged<TapState>.fromOpaque(clientInfo).release()
            return nil
        }
        params.audioTapProcessor = tap
        mix.inputParameters = [params]
        return mix
    }

    /// Per-tap mutable state. The process callback touches only these
    /// fields, so it never allocates or locks.
    final class TapState {
        var settings: AudioEffectSettings
        var sampleRate: Double = 44100
        var channels: Int = 2
        var singRamp: Float = 0
        // Schroeder reverb, per channel: 4 combs, then 2 allpass.
        // combs[ch][tap] is the delay line; combPos[ch][tap] its write head.
        var combs: [[[Float]]] = []
        var combPos: [[Int]] = []
        var allpass: [[[Float]]] = []
        var allpassPos: [[Int]] = []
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
                combMs.map { ms in [Float](repeating: 0, count: max(1, Int(ms * sampleRate / 1000))) }
            }
            combPos = (0..<self.channels).map { _ in [Int](repeating: 0, count: 4) }
            let apMs: [Double] = [556, 441]
            allpass = (0..<self.channels).map { _ in
                apMs.map { ms in [Float](repeating: 0, count: max(1, Int(ms * sampleRate / 1000))) }
            }
            allpassPos = (0..<self.channels).map { _ in [Int](repeating: 0, count: 2) }
            xfeedLen = max(1, Int(0.001 * sampleRate))
            xfeed = (0..<self.channels).map { _ in [Float](repeating: 0, count: xfeedLen) }
            xfeedPos = [Int](repeating: 0, count: self.channels)
        }

        func process(_ ablPtr: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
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
                var line = combs[ch][t]
                let idx = combPos[ch][t]
                let delayed = line[idx]
                line[idx] = x + delayed * 0.84
                combs[ch][t] = line
                combPos[ch][t] = (idx + 1) % line.count
                sum += delayed
            }
            var y = sum * 0.25
            for t in 0..<2 {
                var line = allpass[ch][t]
                let idx = allpassPos[ch][t]
                let delayed = line[idx]
                let out = -y + delayed
                line[idx] = y + delayed * 0.5
                allpass[ch][t] = line
                allpassPos[ch][t] = (idx + 1) % line.count
                y = out
            }
            return y
        }
    }
}
