import SwiftUI
import AVFoundation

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
    @State private var openingPlayer: AVAudioPlayer?
    @State private var pivotLabel: String?
    @State private var switching = false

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
                : "\(greet) Lining up your queue."
        case 1:
            if comingArtists.count >= 2 {
                return "\(comingArtists[0]), then \(comingArtists[1]). Same scene, keeping it locked."
            }
            if let first = comingArtists.first {
                return "\(first) next. Same scene, keeping it locked."
            }
            return "More from this scene, queued behind this one."
        default:
            if let pivotLabel {
                return "Switched to \(pivotLabel). Don't like it? Hit Switch again."
            }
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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dj-screen")
        .task { await start() }
        .onDisappear { DJVoice.shared.stop() }
    }

    /// Talk, tell what's coming, start playing. Opening sound
    /// first, then the DJ voice speaks the dynamic hi / coming-up
    /// line (server Kokoro am_echo, on-device TTS fallback -- see
    /// DJVoice) with the music paused, then playback starts. The
    /// voice route always returns (watchdog), so play never blocks.
    private func start() async {
        playOpeningSound()
        try? await Task.sleep(for: .seconds(0.35))
        var pending: [Track] = []
        if player.current == nil {
            loading = true
            do {
                let tracks = try await API.shared.feed(userId: session.userId, section: "home", k: 30)
                if tracks.isEmpty { failed = true } else { pending = tracks }
            } catch {
                failed = true
            }
            loading = false
        } else if player.isPlaying {
            player.pause()  // duck under the DJ line
        }
        // Phase text follows the voice: hi -> coming up -> playing.
        let phaseTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { phase = 1 }
        }
        let line: String
        if failed {
            line = "Hi, I'm your DJ. I could not line up songs. Hit Switch to try again."
        } else if !pending.isEmpty {
            var seen: Set<String> = []
            var artists: [String] = []
            for t in pending where seen.insert(t.displayArtist.lowercased()).inserted {
                artists.append(t.displayArtist)
                if artists.count == 2 { break }
            }
            line = DJLines.opening(artists: artists, count: pending.count, seed: lineSeed)
        } else {
            var artists: [String] = []
            if let cur = player.current { artists.append(cur.displayArtist) }
            if let next = comingArtists.first { artists.append(next) }
            line = DJLines.opening(artists: artists, count: upcoming.count + 1, seed: lineSeed)
        }
        await DJVoice.shared.speak(line)
        phaseTask.cancel()
        guard !Task.isCancelled else { return }
        phase = 2
        if !pending.isEmpty {
            player.play(pending, startAt: 0)
        } else if player.current != nil, !failed {
            player.resume()
        }
    }

    /// DJ Switch: pivot to a different vibe, labelled. The DJ
    /// speaks a short pivot line (same voice route) while the mood
    /// queue loads, then the new queue plays. If that fetch fails
    /// it just skips within the current queue -- never a dead tap,
    /// and the voice watchdog means play is never blocked.
    private func switchSong() {
        guard !switching else { return }
        switchCount += 1
        phase = 2
        failed = false
        let vibes: [(key: String, label: String)] = [
            ("night-drive", "Night Drive"), ("locked-in", "Locked In"),
            ("slow-morning", "Slow Morning"), ("afrobeats-heat", "Afrobeats Heat"),
            ("gym-mode", "Gym Mode"), ("heartbreak", "Heartbreak"),
        ]
        let vibe = vibes[(lineSeed + switchCount - 1) % vibes.count]
        switching = true
        if player.isPlaying { player.pause() }  // duck under the line
        Task {
            defer { switching = false }
            let moodTask = Task { () -> [Track] in
                do {
                    let payload = try await API.shared.mood(key: vibe.key)
                    return payload.items.filter { $0.isPlayable }
                } catch { return [] }
            }
            await DJVoice.shared.speak(
                DJLines.pivot(label: vibe.label, seed: lineSeed + switchCount))
            // Voice done: give the queue a short grace, then play
            // whatever we have -- never hold the music hostage.
            let tracks = await withTaskGroup(of: [Track]?.self) { group in
                group.addTask { await moodTask.value }
                group.addTask {
                    try? await Task.sleep(for: .seconds(6))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first ?? []
            }
            if !tracks.isEmpty {
                pivotLabel = vibe.label
                player.play(tracks, startAt: 0)
            } else if player.current != nil {
                player.next()
            } else {
                await start()
            }
        }
    }

    /// The approved opening hit, embedded (0.32s mp3) so it
    /// always plays instantly with no network or bundle lookup.
    private func playOpeningSound() {
        guard let data = Data(base64Encoded: Self.openingSoundBase64),
              let p = try? AVAudioPlayer(data: data) else { return }
        openingPlayer = p
        p.prepareToPlay()
        p.play()
    }

    private static let openingSoundBase64: String = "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" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVMHN5eDI3kFo0oQF2MlsA5TmyQBOIYPIGrec+KX86SV0FL2VKabpKZdmPlBN+OVBFDPi9" +
        "HtV91z2Xo9n/9+ucWswJniCMSCSejQDg24yO4ACE7roDYoJzbDZxjBQ5KtYgkTfu1/eKXIexydy20KdZ+nT2Lu+2jQhs0Af/7GKM" +
        "Qt+IDWPGc42NweNHl5A99OMoDR0HAggYaCkwcqVpidS0XcZc4MMPzAVO7sSp4qEQ3EoRTBcOmEhqhEeKkRsVIjw+cRMc1CRqMi0W" +
        "ddvf7Pursk1Oldb36ptrzPo3L0/r9it/bVYv0+sz1t1mD3+vhkvyMAaekDJGULAfJ1JQZ8AhBEJAK3nPEjc0A2lj1ppCdwEELbB6" +
        "//u0RIoP8gISwIP7GNA9AMgQfwkQDYUe/g/s48EeBWAB/aRQglZSkVSy78bd61J7a69dBmryH3o19emzR3MX9N5MQU1FMy4xMDCq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqowU/jKNxuUUjaRCNEyioCfN8kqQuE9Yw8C4DBwcMSKnWRO16iNaWmqHLka0ETCzx96BVYXe91w5W5D" +
        "A3qFzKrBdGwKse42thG6+uVcV01MrSt1Jsw+vpcNTgYPDXWhxUiWHDz0YyQJHQUEBxhYGRBSYriKXLxfhxnRjAEiIjEoimSkSNEV" +
        "URKqIkKjKKeLW5Zd6qkhMBSAVc0OrYCgVDBd+gypqkJ3kRncqsK9dT23VLqIdB8fa9zJecRx7Y5D2EDBj/UQ41RJoN7oLxzJxAMM" +
        "x6SlYQ6YAQTm+2wuBiwcvzY4uHEBBbAMuVtlVuIChda0C1lD0zVg8273GmseNu2pnQskQtFoClUEbciKrXXVpGi5lYoYLP5hG83K" +
        "3huDxLeZXABVnWyRr1QaACC5vLYxYYFLVMPixQyKKSweaGMLqF1b6HKWXjkm2ufaeHUo//u0RKcP8poFv4P4YIBsgxfwf2kaCowm" +
        "/A/gwkFbhJ+B/BhItYVvQCZu08xGs+0reomEUdpYibccbW4w+sxJsiBMQTBh+aY44Q9YN4yMATIaAL8R4TfAQE4kLH3QsIyIga0U" +
        "vf/6GHHBRRO+6rYLBmY3MpobjWCo5RGmgpyQDpt7bS4wqlyT+zHlYs128NoDGB4hnhvYSxOaL8XsmSugMoeIHi4GIG+Og6CNjMXi" +
        "4cGeIyRxhMqKozDoMw6jMVFmVSvHplkrLcrKuVce0rHoPXLZUWR6/LOWct8rLSqV8s5ZEnlRVHpLPj2HtHuPYeo9x6D0LZaPctLS" +
        "sqLR7j3HqVlRUPYrKh7lQ9R6D1LR7FZUPcsHsPUe5UVFRYPQeg9Y9iuVSsqi6WFZXLPKyzLJVlvkQiyMRRhpFkcwcv2+OsALnDim" +
        "DqcxwwDdAnC56mDWwowjYfLzp8nC9/SWtCFykNRFY6hSk11qb0LcJYeWfNB+1u6DSEOrZoL1NS7aJrmL2Ii7E7xm1wZMEzCHzm+H" +
        "f00xgyrM23ATSvUVmQ7BnOCsfEuOx+fRtdnJWfrx7zA5gvUwmDDRaPRnTaORyITKPkJfIiH6NkRhpGiaaITR5ni9Ox4eR5SSnwTs" +
        "8pnh2+aSfyHcdkk8r5GTGhPPK+nNCRHvHyMRzw8pjsnfc7pZHszx7Odx4zvD66bm8nTciJNE0pUUjpEQ8Tb17Ij3j9+d087yd9NM" +
        "+eHfNO/O59K9eTHaecz16mpXkqLmezIt6mHn//u0ZP6PIlQGQAP4YICsjOc1f00QCcgo/g/hIkNPtFxB/TxATDx7IaCJmfIpFo14" +
        "aSKme80JfOm3z2eWYlEs81VMQU1FMy4xMDBVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVUwfvm+O0yE5DiNDyUxBADBPKAtG5im7sVX/uIXYKwVSPatVN7BVV0USPFAQHxrkiqsUJJGxAlgu+PuGgVRRQ1rFPG1lqn3" +
        "GxcA0CznC71L5dIsx/Fi2gi4gAAYqrqqYKYYJq1IZm/S0nA4ECaIU9cLwt5hDIOnLAd4o+xT66/+ctHlAgYrB+gPCiEsVzCfJVoG" +
        "cXaghB+KMpcL81K1QCVDHwsDiOhxax1jOzt9BYE9eY4EQy/azS7RPwsFsCI5hAOYTBwrHi+BLZw5x4GYH2BcnyEMPGjiOSmEva/F" +
        "rcTlYtYdFAwzMjw9s7+XWxB1pu8RqdoaZDxZ+5LDZpyhpZDjIxbQgDNaDS6Dxht1U4YDrDCB1qzo9ghH7w2VYztrFx9YlQJFwzIh" +
        "QGOGoILTJbAlUyYEBrOkZzMA43ouLB0YAEMuVjGgMDA5e9W9y4Hb9nDEHwS4cBREkjejeB4H9/6fQOckgS6T0Sb3IBUeFIqOnhUc" +
        "OCo6kgSe9NCToET3o3oUkv+l393/70fRpJP6JEkhem9M+jQJvRo0CJ6FNGhc4mTSQdAg6BB0vwRDweFxYWFwRBAEg+Hw+CAuLAgC" +
        "QJC4//u0ZOAPAsUJv4P5GLBngLgJe7gATBBK/g/owwLvM52Z/aRwuLgkHhoP/9NC9El03f/8OgfwPS/T///6f/T//epMQU1FMy4x" +
        "MDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqMH+4ND2Uix84jo9XMSfAwzhgNLcaRXOTMZU1dlwNCcfJg0JjJlzKFlzk" +
        "Mmpbr5Pe0wgwMNvLAYAnRpKWpSStBfeotWfafgWhMUD2WpQ1BCeYgkRQpiYpQF3A/d657nHCdbbDbIWyA/B799N0MRlTPqwJsx+b" +
        "NfmxDNmkTZnDaBVIwkqLBUWCIGkQNIgKNFgASmAJwABQLIFkCzAsgG6AboBvBERHCOEcCtCRi8F5AshaYui6FpC0i54uBPxHaxVi" +
        "QiP+I/Eff/4NP4NX/wava//Bp+9v/g19r//9uDR//0GEe6lh8QiTecK4eNmN7gVIbJAwsOMtLV6zIXCEZGR8ZGR9EtW1ZqzVkGhE" +
        "IgoDK3EnPAx4HkGEV7A+hEbRFMwxe9yXP+80BTAjYGoHUtxtAbPPQ1Y1AZbTTVMjTBNsqwssAChMK+hYZGvNCI0k0Sfj04ENYFAl" +
        "dPs/UMw7GYzGZaCgwUFBSaat0X+ZfCFNxMXjQ4qNJyRVGAriwa7ERkDNEH////O//d+hA75U//u0ZMYPAxQSP4P7SLB9KmcAf20a" +
        "DGg2/g/pgoGWg+CZ7mAFOHcZevAnDiZWskQB4XQ2mbI9aofWuVoCH////7pMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqowi3BgPloV8zeyDXkyQUB7AaQMPskjREAE2N0y9Zg1kAvayYfIGSwhLIlCy5th8BhM01iwAeCqjlw8meUj" +
        "CY4wRFq5MOu0GpceAH2ciPM1zD3KHEqs4louLaBoIGCusmd2k3Jk0k0GkqBMCgCYekscjP0HkylAYHwMMBcvq//AuRLKWtayRBRR" +
        "Spt3qO8gMYaON44+DBAI2NBwYwIeOCwQOCGBggcCgwUbB+MDg8eBYIGNjgQLj8YDBwcHG4LjghseDghoLGBjYMH4PHgsbgRibdN0" +
        "fCQ0Rm34Fe5lBICkezqOAQcl61xlrcobfmAp+HZVF0gkguYqYlK0afGtZ0CjmqKwWgrR6kuGXONoKL6S9yDAdBjWo7e5CaAouAzb" +
        "o95cgtx7KoNppN2zdS07xyAGFfBmfRF05o1o/GpuCYFhsIa/Bw4snZkyBmYSOZFQVUkpnmMVvwMT6ihYYJK6q4JyV4b94pPFxcMW" +
        "tFJcsOGMiqxMm5k7hgxWkxk+CUK+yrLm53KFGvnm//u0ZMOPotUKv4P6MJB0S+eheMJeC+hK/g/kw0HVsx4V7AxJyK4FribOOcep" +
        "QpXJ9jLzhy1cvYI9uohXalAq8YpMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqjEq5VQ+wx29" +
        "NoUJJzLIQEgMaPJJlJ4NPhsQXymfpFhvBcVINS6QN9j3TqDg1qZEixKWRE4PMACxyjghizj4bYl6hRR44RbH7xh4uLNKlcIqijJg" +
        "iC409Y9UAzzxWgAFByGY4yzAHLbNHQ2093nDr4Mcecl/DszvEOW6Tp9EmnTMnpl78Clhjemf951DPP3UiKD5EmdgrU1sXNWK5pcr" +
        "/+ZTpXIzwonIMBHnHM+uZ5FX//tJU/TzeZObt+W4n0FUkuFEmJuwPB+K0A2a50MsmX0gRQhCUtIvExFduHEKt2ZA1B1l1MsjvJ66" +
        "562XT097o1/btSjdVpklabM1e179X6Om8n1U/0dkMujutuWzNykT3zkS931dLjncv2+TZgJJdWaBgXsmQBjfRiLIDgDxw4RWpmsP" +
        "w3YmMJvO5FrpBRO9aSlgepDO7NhWFqSNCfaTNmEknbSIG/4K/sP4MAfjPnH8vt4tmb/d3fpx5Hm8YUv7wxxSTZn0orlXuRgsrOVw" +
        "P1jmBylv//u0ZMKPAuoLvwP4MKBk6/gKe4MEC0mA+g/gosoWr51B/Jhou795H47nw21IcFQcjHd9wpz4bN2PtpDDce8BsUhMQU1F" +
        "My4xMDCqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqoxTtqC" +
        "PwahZTToArkzAEDCBYYeiLbFCqObI4Mss9JB8TRkzIQq+0UsHE47G/UcPtFTwsqZU4NSoGWgNjwLNTebMKrFHxRx5a7s+oekrKPw" +
        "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" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVV" +
        "VVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVVAADkuOdu3M9q" +
        "yOJUZN3gNNSyMMtCLMNRMUDBHRHMayFRJFoUo9MPT5SqbgtZlL+OM6MYdZwYm/MNS+KyqnlsSMCgVAkagSE2idaJ1onQlOU+VNy2" +
        "y2y2U+U6iRtkSlkWWiVlOo49RIvSLJGwlLZTonWjT7MVMVLTVzVy10+JGxTxLbLbLbT5T5T5LbJS5bafDnRRQRLKCBQaLBzj7mwJ" +
        "4dJEpwQ3mnUwYoQpmpxuR4lJVhLKiMEqdPlW5ra9VbnQZM4MYfp9YxAz6yuKyomEiiYSDGBRqCRsJG2i//u0ZG2P9MdYOJu4MfJf" +
        "A/YRc0YuQAABpAAAACAAADSAAAAEdstcnQkblPlGhspJLYqimKpZSSWxVFNTju7/9jRMQU1FMy4xMDCqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" +
        "qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq"
}

/// Option C hero: a morphing ring of white dots (size wave
/// travelling around it) with light bars pulsing in the empty
/// middle. Black/white silver only -- THEMIS accent.
struct DJDotRing: View {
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
