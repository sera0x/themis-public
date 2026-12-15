Audio quality")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text("Auto is high quality on Wi-Fi, data saver on mobile data")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                    Picker("Audio quality", selection: Binding(get: { player.audioQuality }, set: { player.audioQuality = $0 })) {
                        Text("Auto").tag(0)
                        Text("High").tag(1)
                        Text("Data saver").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                divider
                toggleRow(icon: .mute24, title: "Mute",
                          subtitle: "Silence playback without losing your volume",
                          isOn: Binding(get: { player.muted }, set: { value in
                              player.muted = value
                              player.setVolume(value ? 0 : 0.8)
                          }))
                divider
                webMusicRow(icon: .reorder_three_outline, title: "Equaliser",
                            subtitle: "Presets and five bands") { showEqualiser = true }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            sectionTitle("Sleep timer")
            VStack(spacing: 0) {
                sleepRow("Off", selected: player.sleepUntil == nil && !player.sleepAtTrackEnd) {
                    player.cancelSleep()
                }
                divider
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    sleepRow("\(minutes) minutes", selected: isSleeping(minutes)) {
                        player.sleep(minutes: minutes)
                    }
                    divider
                }
                sleepRow("End of this track", selected: player.sleepAtTrackEnd) {
                    player.sleepAtEndOfTrack()
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            if let remaining = player.sleepRemaining {
                Text("Pausing in \(TrackRow.clock(remaining))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
        }
        .sheet(isPresented: $showEqualiser) { EqualiserView() }
    }

    private var crossfadeRow: some View {
        HStack(spacing: 12) {
            WebIcon(name: .repeat_outline, size: 15)
                .foregroundStyle(Theme.text)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text("Crossfade")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text("Blend into the next track")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            Picker("", selection: Binding(get: { player.crossfadeSeconds }, set: { player.crossfadeSeconds = $0 })) {
                Text("Off").tag(0.0)
                Text("2 s").tag(2.0)
                Text("4 s").tag(4.0)
                Text("6 s").tag(6.0)
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
    }

    private func toggleRow(icon: WebIconName, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            WebIcon(name: icon, size: 15)
                .foregroundStyle(Theme.text)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(2)
            }
            Spacer()
            // (1.17dn) .tint(.white) made the ON track white, and the
            // iOS knob is white too, so the whole pill was one solid
            // white block with no visible knob. A mid-grey track
            // reads as on (knob right, track filled) without the
            // glare, and stays distinct from the dark off track.
            Toggle("", isOn: isOn).labelsHidden().tint(Theme.dim)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
    }

    private func webMusicRow(icon: WebIconName, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                WebIcon(name: icon, size: 15)
                    .foregroundStyle(Theme.text)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                WebIcon(name: .chevron_forward, size: 12)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }

    private func refreshLastfm() async {
        if let status = try? await API.shared.lastfmStatus() {
            if status.connected {
                lastfmText = "Connected — scrobbling your plays"
            } else if status.configured {
                lastfmText = "Configured — finish connecting on the server"
            } else {
                lastfmText = "Not connected — add your Last.fm keys on the server"
            }
        } else {
            lastfmText = "Not connected"
        }
    }

    private func isSleeping(_ minutes: Int) -> Bool {
        guard let until = player.sleepUntil else { return false }
        return abs(until.timeIntervalSinceNow - Double(minutes * 60)) < 45
    }

    private func sleepRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if selected {
                    WebIcon(name: .checkmark, size: 13)
                        .foregroundStyle(Theme.text)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var musicSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Music")
            VStack(spacing: 0) {
                musicRow(icon: .download_outline,
                         title: "Transfer music in",
                         subtitle: "Deezer search, public links, Soundiiz and TuneMyMusic") {
                    showImport = true
                }
                divider
                musicRow(icon: .person_add,
                         title: "Join a collaborative playlist",
                         subtitle: "Enter a friend's invite code") {
                    showJoin = true
                }
                divider
                musicRow(icon: .sparkles_outline,
                         title: "Playlist from an artist",
                         subtitle: "Pick an artist and THEMIS fills a playlist") {
                    showArtist = true
                }
                divider
                webMusicRow(icon: .document_text_outline, title: "Import Spotify history",
                            subtitle: "Your Extended streaming history JSON") {
                    showSpotifyHistory = true
                }
                divider
                webMusicRow(icon: .sparkles_outline, title: "Last.fm",
                            subtitle: lastfmText) {
                    Task { await refreshLastfm() }
                }
                divider
                webMusicRow(icon: .close_circle_outline, title: "Reset recommendations",
                            subtitle: "Forget what the recommender learned, keep your plays") {
                    Task {
                        try? await API.shared.resetRecommendations()
                        notice = "Recommendations reset. Your plays are kept."
                    }
                }
                divider
                webMusicRow(icon: .person_outline, title: "Add another account",
                            subtitle: "Sign in as a different user") {
                    showAddAccount = true
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .sheet(isPresented: $showSpotifyHistory) { SpotifyHistoryImportView() }
        .sheet(isPresented: $showAddAccount) { NavigationStack { LoginView() } }
        .task { await refreshLastfm() }
    }

    private func musicRow(icon: WebIconName, title: String, subtitle: String,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                WebIcon(name: icon, size: 15)
                    .foregroundStyle(Theme.text)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                WebIcon(name: .chevron_forward, size: 12)
                    .foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
    }

    /// What is actually on the phone. Downloads live outside the server's
    /// cache, so this is the only place that knows the true offline library.
    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Offline")
            VStack(spacing: 0) {
                infoRow("Downloaded", "\(downloads.downloaded.count) songs")
                divider
                infoRow("On this iPhone", downloads.sizeText(downloads.totalBytes))
                divider
                HStack { Text("Download quality").font(.system(size: 15)); Spacer(); Picker("", selection: $downloadQuality) { Text("Data saver").tag("low"); Text("Normal").tag("normal"); Text("High").tag("high") }.pickerStyle(.menu) }.padding(.horizontal, 14).frame(height: 50)
                if !downloads.downloaded.isEmpty {
                    divider
                    Button {
                        downloads.removeAll()
                    } label: {
                        HStack {
                            Text("Remove all downloads")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            Text("Download a song from its ⋯ menu, or tap the download button on a playlist header.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("App")
            VStack(spacing: 0) {
                infoRow("Version", Self.version)
                divider
                infoRow("Playback", "AAC 128 kbps · normalised")
                divider
                Button {
                    session.signOut()
                    dismiss()
                } label: {
                    HStack {
                        Text("Sign out")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
        .padding(.bottom, 10)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(Theme.dim)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.leading, 14)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.dim)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSave else { return }
        nameFocused = false
        saving = true
        notice = nil
        Task {
            defer { saving = false }
            do {
                let stored = try await API.shared.updateDisplayName(trimmed)
                await session.refreshMe()
                name = stored
                notice = "Saved."
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    static var version: String {
        let bundle = Bundle.main
        let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }
}
