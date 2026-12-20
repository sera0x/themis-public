import SwiftUI

/// DJ mode (Excel approved option C, 2026-12-20): dot-morph ring +
/// light bars on black, THEMIS logo MARK top-left only (no text),
/// DJ pill top-right. It talks, tells what is coming, and just
/// starts playing -- no stats, no Start button. The small DJ
/// Switch pill switches what is playing. Lines are dynamic:
/// built from the real queue (artists, count, time of day) and
/// rotate, never one hardcoded script.
struct DJView: View {
    @State private var nav = Navigation.shared
    @State private var player = Player.shared
    @State private var session = Session.shared
    @State private var phase = 0          // 0 hi, 1 coming up, 2 playing
    @State private var switchCount = 0
    @State private var loading = false
    @State private var failed = false
    @State private var lineSeed = Int.random(in: 0..<1000)

    private var upcoming: [Track] {
        guard player.index + 1 < player.queue.count else { return [] }
        return Array(player.queue[(player.index + 1)...])
    }

    /// Next distinct artists after the playing one -- Coming up
    /// must never repeat the artist already playing.
    private var comingArtists: [String] {
        var seen: Set<String> = []
        if let cur = player.current { seen.insert(cur.displayArtist.lowercased()) }
        var out: [String] = []
        for t in upcoming {
            let a = t.displayArtist
            if seen.insert(a.lowercased()).inserted { out.append(a) }
            if out.count == 2 { break }
        }
        return out
    }

    private var headline: String {
        switch phase {
        case 0: return "Hi, I'm your DJ."
        case 1: return "Coming up:"
        default:
            let lines = ["Playing now.", "Locked in.", "Keeping it rolling.", "This one's yours."]
            return lines[(lineSeed + switchCount) % lines.count]
        }
    }

    private var subline: String {
        let count = upcoming.count
        switch phase {
        case 0:
            let hour = Calendar.current.component(.hour, from: Date())
            let greet = hour < 5 ? "Late night session." : hour < 12 ? "Morning session."
                : hour < 18 ? "Afternoon session." : "Evening session."
            return count > 0
                ? "\(greet) We got \(count) songs coming up."
                : "\(greet) We got tons of songs coming up."
        case 1:
            if comingArtists.count >= 2 {
                return "\(comingArtists[0]), then \(comingArtists[1]). Same scene, keeping it locked."
            }
            if let first = comingArtists.first {
                return "\(first) next. Same scene, keeping it locked."
            }
            return "More from this scene, queued behind this one."
        default:
            if switchCount > 0 {
                return "Switched. Don't like it? Hit Switch again."
            }
            return "Don't like it? Hit Switch."
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    // Logo mark only, top-left. No THEMIS text.
                    Image("LaunchLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 28)
                        .accessibilityLabel("THEMIS")
                    Spacer()
                    Button { nav.showDJ = false } label: {
                        Text("DJ")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 9)
                            .overlay(Capsule().stroke(.white.opacity(0.8), lineWidth: 1))
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("dj-close")
                    .accessibilityLabel("Close DJ")
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                DJDotRing(playing: player.isPlaying)
                    .frame(maxWidth: .infinity)
                    .frame(height: 340)
                    .padding(.top, 26)

                VStack(alignment: .leading, spacing: 8) {
                    Text(headline)
                        .font(.system(size: 34, weight: .bold))
                        .tracking(-0.8)
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("dj-headline")
                    Text(subline)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dj-subline")
                }
                .padding(.horizontal, 24)
                .animation(.easeInOut(duration: 0.35), value: phase)
                .animation(.easeInOut(duration: 0.35), value: switchCount)

                if let cur = player.current {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Now playing")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(cur.displayTitle)
                            .font(.system(size: 24, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(cur.displayArtist)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .lineLimit(1)
                        if let next = upcoming.first {
                            Text("Next: \(next.displayArtist) — same scene")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)
                                .padding(.top, 10)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.25))
                                Capsule().fill(Color.white)
                                    .frame(width: geo.size.width * player.progress)
                            }
                        }
                        .frame(height: 2)
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 30)
                } else if loading {
                    HStack(spacing: 10) {
                        WavyLoader()
                        Text("Lining up your songs…")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.white.opacity(0.72))
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 30)
                } else if failed {
                    Text("Could not line up songs. Hit Switch to try again.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .padding(.horizontal, 24)
                        .padding(.top, 30)
                }

                Spacer(minLength: 12)

                HStack {
                    Spacer()
                    Button { switchSong() } label: {
                        Text("DJ Switch")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 15)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("dj-switch")
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 34)
            }
        }
        .accessibilityIdentifier("dj-screen")
        .task { await start() }
    }

    /// Talk, tell what's coming, start playing. If a song is
    /// already playing the DJ keeps it and announces the queue
    /// behind it; otherwise it lines up a feed queue and plays.
    private func start() async {
        if player.current == nil {
            loading = true
            do {
                let tracks = try await API.shared.feed(userId: session.userId, section: "home", k: 30)
                if tracks.isEmpty {
                    failed = true
                } else {
                    player.play(tracks, startAt: 0)
                }
            } catch {
                failed = true
            }
            loading = false
        }
        try? await Task.sleep(for: .seconds(2.2))
        if !Task.isCancelled { phase = 1 }
        try? await Task.sleep(for: .seconds(2.6))
        if !Task.isCancelled { phase = 2 }
    }

    private func switchSong() {
        switchCount += 1
        phase = 2
        if player.current != nil {
            player.next()
        } else {
            failed = false
            Task { await start() }
        }
    }
}

/// Option C hero: a morphing ring of white dots (size wave
/// travelling around it) with light bars pulsing in the empty
/// middle. Black/white silver only -- THEMIS accent.
private struct DJDotRing: View {
    var playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let base = min(size.width, size.height) * 0.36
                let dots = 110
                for i in 0..<dots {
                    let a = Double(i) / Double(dots) * 2 * Double.pi
                    // Morph: two slow lobes breathing around the ring.
                    let morph: Double = 1.0
                        + 0.16 * sin(a * 2 + t * 0.55)
                        + 0.10 * sin(a * 3 - t * 0.38)
                    let r = base * morph
                    let p = CGPoint(x: centre.x + cos(a) * r,
                                    y: centre.y + sin(a) * r * 0.92)
                    // Bright size-wave travelling around the ring.
                    let wave: Double = pow(0.5 + 0.5 * sin(a * 2 - t * 1.6), 3)
                    let radius: CGFloat = CGFloat(1.1 + 3.4 * wave)
                    let alpha: Double = 0.22 + 0.78 * wave
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius,
                                               width: radius * 2, height: radius * 2)),
                        with: .color(.white.opacity(alpha)))
                }
                // Sparse particles outside the ring.
                for i in 0..<26 {
                    let seed = Double(i) * 2.399963
                    let a = seed + t * 0.02
                    let r = base * (1.25 + 0.35 * sin(seed * 7))
                    let p = CGPoint(x: centre.x + cos(a) * r,
                                    y: centre.y + sin(a) * r * 0.92)
                    context.fill(
                        Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)),
                        with: .color(.white.opacity(0.35)))
                }
                // Light bars in the middle, pulsing while playing.
                let bars = 13
                let barW: CGFloat = 3.5
                let gap: CGFloat = 9
                let totalW = CGFloat(bars) * barW + CGFloat(bars - 1) * gap
                for i in 0..<bars {
                    let phase: Double = Double(i) * 0.85
                    let amp: Double = playing ? (0.35 + 0.65 * abs(sin(t * 2.6 + phase))) : 0.3
                    let taper: Double = 1.0 - abs(Double(i) - 6.0) / 9.0
                    let h: CGFloat = CGFloat(14.0 + 34.0 * amp * taper)
                    let x: CGFloat = centre.x - totalW / 2 + CGFloat(i) * (barW + gap)
                    context.fill(
                        Path(roundedRect: CGRect(x: x, y: centre.y - h / 2,
                                                 width: barW, height: h),
                             cornerRadius: barW / 2),
                        with: .color(.white))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
