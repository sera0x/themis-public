import AVFoundation
import Foundation
import SwiftUI

/// Stats for nerds (56a): what the audio actually is, and what happens
/// to it on the way to the speaker.
///
/// Claimed vs measured are kept apart on purpose: the claimed format is
/// what the file says it is (codec, sample rate, channels, bit depth,
/// bitrate from the itag); the measured format is what the render chain
/// actually runs at (the tap's prepared format, the hardware rate, the
/// throughput the loader observed). A "down from ..." flag appears only
/// when both are known and the measured rate is lower.
///
/// iOS does not expose the Bluetooth codec / rate / bit depth or USB DAC
/// detail, so those are never promised: for Bluetooth/USB the output
/// row says so plainly.
@Observable
final class SignalStats {
    // Claimed (from the file's format description + the itag).
    var claimedCodec: String?
    var claimedSampleRate: Double?
    var claimedChannels: Int?
    var claimedBitDepth: Int?
    var claimedBitrateKbps: Double?
    // Measured (tap render format, hardware, throughput).
    var measuredSampleRate: Double?
    var measuredChannels: Int?
    var measuredBitrateKbps: Double?
    var hardwareSampleRate: Double?
    var outputName: String?
    var outputPort: String?
    // DSP.
    var loudnessGainDb: Float = 0
    var crossfeedOn: Bool = false
    // Verdict + pipeline.
    var verdict: String = "Waiting for audio…"
    var downFromKbps: Double?
    // Play-start metric (from PlaybackDiag).
    var playStartSuccess: String = "—"
    var playStartAvgMs: Double?

    var hasData: Bool { claimedCodec != nil || measuredSampleRate != nil }

    func reset() {
        claimedCodec = nil
        claimedSampleRate = nil
        claimedChannels = nil
        claimedBitDepth = nil
        claimedBitrateKbps = nil
        measuredSampleRate = nil
        measuredChannels = nil
        measuredBitrateKbps = nil
        hardwareSampleRate = nil
        outputName = nil
        outputPort = nil
        loudnessGainDb = 0
        crossfeedOn = false
        verdict = "Waiting for audio…"
        downFromKbps = nil
    }

    static func formatRate(_ hz: Double) -> String {
        hz >= 1000 ? String(format: "%.1f kHz", hz / 1000) : String(format: "%.0f Hz", hz)
    }
}

/// The tap and the loader write here (plain values, no observation);
/// the Player's sampler copies them into SignalStats on the main actor
/// every 5s and on item change, so the UI only ever reads main-actor
/// state. Same arrangement as AudioVisualizer.
final class SignalStatsProbe {
    static let shared = SignalStatsProbe()
    /// Render format the tap prepared with (the decoder's output).
    var renderSampleRate: Double?
    var renderChannels: Int?
    /// Rolling loader throughput in kbps, when a loader-backed item is
    /// downloading. Nil for proxy/local items.
    var throughputKbps: Double?
}

/// The stats sheet, opened from the track's ··· menu.
struct SignalStatsView: View {
    @State private var player = Player.shared

    private var stats: SignalStats { player.signalStats }

    var body: some View {
        NavigationStack {
            List {
                Section("Track info — claimed") {
                    row("Codec", stats.claimedCodec ?? "—")
                    row("Sample rate", stats.claimedSampleRate.map(SignalStats.formatRate) ?? "—")
                    row("Channels", stats.claimedChannels.map(String.init) ?? "—")
                    row("Bit depth", stats.claimedBitDepth.map { "\($0)-bit" } ?? "—")
                    row("Bitrate", stats.claimedBitrateKbps.map { String(format: "%.0f kbps", $0) } ?? "—")
                }
                Section("Measured") {
                    row("Render rate", stats.measuredSampleRate.map(SignalStats.formatRate) ?? "—")
                    row("Render channels", stats.measuredChannels.map(String.init) ?? "—")
                    row("Measured bitrate", stats.measuredBitrateKbps.map { String(format: "%.0f kbps", $0) } ?? "—")
                    if let down = stats.downFromKbps {
                        row("Down from", String(format: "%.0f kbps", down))
                    }
                    row("Hardware rate", stats.hardwareSampleRate.map(SignalStats.formatRate) ?? "—")
                    row("Output", [stats.outputName, stats.outputPort].compactMap { $0 }.joined(separator: " · "))
                    if stats.outputPort == "Bluetooth" || stats.outputPort == "USB" {
                        Text("iOS does not expose the Bluetooth codec, rate or bit depth, or USB DAC detail.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.dim)
                    }
                }
                Section("Signal path") {
                    ForEach(pipelineStages, id: \.0) { stage in
                        row(stage.0, stage.1)
                    }
                }
                Section("Verdict") {
                    Text(stats.verdict)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                Section("Play starts") {
                    row("Success rate", stats.playStartSuccess)
                    row("Time to first audio", stats.playStartAvgMs.map { String(format: "%.1f s", $0 / 1000) } ?? "—")
                }
            }
            .navigationTitle("Stats for nerds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { player.sampleSignalStats() }
    }

    @Environment(\.dismiss) private var dismiss

    private var pipelineStages: [(String, String)] {
        let s = stats
        let src = s.claimedSampleRate.map(SignalStats.formatRate) ?? "—"
        let render = s.measuredSampleRate.map(SignalStats.formatRate) ?? "—"
        let hw = s.hardwareSampleRate.map(SignalStats.formatRate) ?? "—"
        return [
            ("Track info", [s.claimedCodec ?? "—", src].joined(separator: " · ")),
            ("Decoder", "→ \(render)"),
            ("Resampler", render == src ? "none" : "\(src) → \(render)"),
            ("DSP", dspText),
            ("Output device", [s.outputName ?? "—", hw].joined(separator: " · ")),
        ]
    }

    private var dspText: String {
        var parts: [String] = []
        if stats.loudnessGainDb != 0 {
            parts.append(String(format: "Loudness %+.1f dB", stats.loudnessGainDb))
        }
        if stats.crossfeedOn { parts.append("Crossfeed") }
        return parts.isEmpty ? "bypassed" : parts.joined(separator: " · ")
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14.5))
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 14.5))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.trailing)
        }
    }
}
