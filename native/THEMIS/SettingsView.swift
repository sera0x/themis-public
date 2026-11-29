import SwiftUI
import UIKit

/// Account and app settings. The name here is the one the app shows; the
/// sign-in identity (email or username) is fixed by however you signed up.
struct SettingsView: View {
    @State private var session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var downloads = DownloadStore.shared
    @State private var player = Player.shared
    @State private var saving = false
    @State private var notice: String?
    @State private var showImport = false
    @FocusState private var nameFocused: Bool

    var onLibraryChanged: () -> Void = {}

    private var me: Me? { session.me }

    private var providerLabel: String {
        switch (me?.provider ?? "").lowercased() {
        case "google": return "Google"
        case "email": return "Email code"
        case "password": return "Password"
        case "legacy": return "Shared password"
        default: return "Signed in"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    identity
                    nameSection
                    details
                    appearanceSection
                    playbackSection
                    musicSection
                    offlineSection
                    appSection
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .screenBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
            }
            .navigationDestination(isPresented: $showImport) {
                ImportPlaylistsView { onLibraryChanged() }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if name.isEmpty { name = me?.displayName ?? "" }
        }
    }

    // MARK: - Pieces

    private var identity: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.surfaceHi)
                if let picture = me?.picture, let url = URL(string: picture), !picture.isEmpty {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        initial
                    }
                    .clipShape(Circle())
                } else {
                    initial
                }
            }
            .frame(width: 62, height: 62)

            VStack(alignment: .leading, spacing: 3) {
                Text(me?.displayName ?? "")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(me?.email.isEmpty == false ? (me?.email ?? "") : (me?.username ?? ""))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var initial: some View {
        Text(String((me?.displayName ?? "?").prefix(1)).uppercased())
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(Theme.text)
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Display name")
            HStack(spacing: 10) {
                TextField("", text: $name)
                    .textContentType(.nickname)
                    .autocorrectionDisabled()
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .stroke(Theme.hairline, lineWidth: 1)
                    )
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .onSubmit(save)
                Button(action: save) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(Theme.accent)
                        if saving {
                            EqBars(color: Theme.bg, height: 10)
                        } else {
                            Text("Save")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.bg)
                        }
                    }
                    .frame(width: 78, height: 46)
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.45)
            }
            if let notice {
                Text(notice)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !saving && !trimmed.isEmpty && trimmed != (me?.displayName ?? "")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Account")
            VStack(spacing: 0) {
                infoRow("Email", me?.email.isEmpty == false ? (me?.email ?? "") : "Not added")
                divider
                infoRow("Signed in with", providerLabel)
                divider
                infoRow("Username", me?.username ?? "")
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Appearance")
            VStack(spacing: 0) {
                ForEach(Array(Appearance.Mode.allCases.enumerated()), id: \.element.id) { offset, mode in
                    Button {
                        Appearance.shared.mode = mode
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text(mode.detail)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.dim)
                            }
                            Spacer(minLength: 8)
                            if Appearance.shared.mode == mode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 58)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if offset == 0 { divider }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            Text("Glass is the default on iPhone. Classic matches the web player.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
    }

    /// Same timer the web player offers, with the same two modes: a countdown
    /// that fades the music out, or stop when this song ends.
    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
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
            Button {
                showImport = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import playlists")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("Spotify, Apple Music, Deezer or YouTube Music")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 14)
                .frame(height: 62)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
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
                    .buttonStyle(.plain)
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
                .buttonStyle(.plain)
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

/// Import a playlist the way Soundiiz moves one between services: choose the
/// platform, paste a public link, and the server matches every song to a
/// YouTube Music recording. The connected YouTube Music account is still here
/// as a picker for anyone who already has their playlists there.
struct ImportPlaylistsView: View {
    enum Source: String, CaseIterable, Identifiable {
        case spotify, apple, deezer, youtube

        var id: String { rawValue }

        var title: String {
            switch self {
            case .spotify: return "Spotify"
            case .apple: return "Apple"
            case .deezer: return "Deezer"
            case .youtube: return "YouTube"
            }
        }

        var hint: String {
            switch self {
            case .spotify: return "open.spotify.com/playlist/…"
            case .apple: return "music.apple.com/…/playlist/…"
            case .deezer: return "deezer.com/playlist/…"
            case .youtube: return "Pick from your connected account"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var source: Source = .spotify
    @State private var link = ""
    @State private var starting = false
    @State private var job: ImportJob?
    @State private var pollTask: Task<Void, Never>?
    @State private var error: String?

    @State private var playlists: [YtPlaylist] = []
    @State private var loadingLists = false
    @State private var importing: String?
    @State private var imported: Set<String> = []

    var onImported: () -> Void = {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Source", selection: $source) {
                    ForEach(Source.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: source) { _, _ in
                    error = nil
                    job = nil
                }

                if source == .youtube {
                    youtubePicker
                } else {
                    linkImport
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .screenBackground()
        .navigationTitle("Import playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            if source == .youtube, playlists.isEmpty { await loadLists() }
        }
        .onChange(of: source) { _, newValue in
            if newValue == .youtube, playlists.isEmpty {
                Task { await loadLists() }
            }
        }
        .onDisappear { pollTask?.cancel() }
    }

    // MARK: - Link import

    private var linkImport: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste a public playlist link from \(source == .apple ? "Apple Music" : source.title). Every song is matched to a playable recording here — nothing is linked to your account on the other service.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.dim)

            VStack(alignment: .leading, spacing: 10) {
                TextField(source.hint, text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .stroke(Theme.hairline, lineWidth: 1)
                    )

                HStack(spacing: 10) {
                    Button {
                        if let text = UIPasteboard.general.string { link = text }
                    } label: {
                        Text("Paste")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Theme.surfaceHi, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: start) {
                        ZStack {
                            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                .fill(Theme.accent)
                            if starting {
                                EqBars(color: Theme.bg, height: 10)
                            } else {
                                Text("Import")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.bg)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(starting || link.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(link.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
                }
            }

            if let error {
                Text(error)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
            }

            if let job {
                jobCard(job)
            }
        }
    }

    private func jobCard(_ job: ImportJob) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(job.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(statusLine(job))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 8)
                if job.isRunning {
                    EqBars(color: Theme.text, height: 12)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(height: 3)
                    Capsule().fill(Color.white)
                        .frame(width: max(2, geo.size.width * job.progress), height: 3)
                }
            }
            .frame(height: 3)

            if !job.isRunning {
                if job.state == "error" {
                    Text(job.detail ?? "The import stopped.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                } else {
                    Text(job.imported > 0
                         ? "Imported \(job.imported) new songs into your library."
                         : "Everything in that playlist was already in your library.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.text)
                    if !job.unmatched.isEmpty {
                        Text("\(job.unmatched.count) song\(job.unmatched.count == 1 ? "" : "s") could not be matched.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    private func statusLine(_ job: ImportJob) -> String {
        if job.state == "error" { return "Import failed" }
        if job.isRunning { return "Matching \(job.done) of \(job.total) songs" }
        return "\(job.total) songs · \(job.sourceName)"
    }

    private func start() {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !starting else { return }
        starting = true
        error = nil
        job = nil
        Task {
            defer { starting = false }
            do {
                let started = try await API.shared.importLink(url: trimmed)
                job = started
                guard let id = started.jobId else {
                    error = "The server did not start that import."
                    return
                }
                poll(id)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func poll(_ id: String) {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let fresh = try? await API.shared.importStatus(jobId: id) else { continue }
                job = fresh
                if !fresh.isRunning {
                    onImported()
                    link = ""
                    return
                }
            }
        }
    }

    // MARK: - YouTube Music account

    private var youtubePicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            if loadingLists {
                SkeletonTracks(count: 6)
            } else if playlists.isEmpty {
                Text("No playlists found in the connected account.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.dim)
                    .padding(.top, 10)
            } else {
                ForEach(playlists) { playlist in
                    row(playlist)
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                        .padding(.leading, 62)
                }
            }
        }
    }

    private func row(_ playlist: YtPlaylist) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Theme.surfaceHi
                if let thumb = playlist.thumbnail, let url = URL(string: thumb) {
                    Artwork(url: url)
                } else {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.dim)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(playlist.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(playlist.count > 0 ? "\(playlist.count) songs" : "Playlist")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 8)

            if imported.contains(playlist.id) {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
            } else if importing == playlist.id {
                EqBars(color: Theme.text, height: 11)
            } else {
                Button("Import") { Task { await importPlaylist(playlist) } }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .buttonStyle(.plain)
                    .disabled(importing != nil)
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 66)
    }

    private func loadLists() async {
        loadingLists = true
        error = nil
        do {
            let payload = try await API.shared.ytmusicPlaylists()
            playlists = payload.available ? payload.items : []
            if !payload.available {
                error = "The connected YouTube Music account is not reachable right now."
            }
        } catch {
            self.error = error.localizedDescription
        }
        loadingLists = false
    }

    private func importPlaylist(_ playlist: YtPlaylist) async {
        importing = playlist.id
        error = nil
        defer { importing = nil }
        do {
            let payload = try await API.shared.importYtPlaylist(id: playlist.id)
            imported.insert(playlist.id)
            onImported()
            if payload.imported == 0 {
                error = "\(payload.playlist.title) was already in your library."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
