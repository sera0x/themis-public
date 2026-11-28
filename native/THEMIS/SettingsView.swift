import SwiftUI

/// Account and app settings. The name here is the one the app shows; the
/// sign-in identity (email or username) is fixed by however you signed up.
struct SettingsView: View {
    @State private var session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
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
                    musicSection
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
                            ProgressView().tint(Theme.bg)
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
                        Text("From your connected YouTube Music account")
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

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("App")
            VStack(spacing: 0) {
                infoRow("Version", Self.version)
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

/// Picker over the playlists already in the linked YouTube Music account.
/// Nothing is pasted: pick one, it is pulled into the local library.
struct ImportPlaylistsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [YtPlaylist] = []
    @State private var loading = true
    @State private var error: String?
    @State private var importing: String?
    @State private var imported: Set<String> = []
    @State private var result: String?

    var onImported: () -> Void = {}

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if loading {
                    ProgressView()
                        .tint(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if let error {
                    ErrorNote(message: error) { Task { await load() } }
                        .padding(.horizontal, 18)
                        .padding(.top, 20)
                } else if playlists.isEmpty {
                    Text("No playlists found in the connected account.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 18)
                        .padding(.top, 24)
                } else {
                    if let result {
                        Text(result)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                    }
                    ForEach(playlists) { playlist in
                        row(playlist)
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(height: 1)
                            .padding(.leading, 76)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .screenBackground()
        .navigationTitle("Import playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await load() }
        .task { if playlists.isEmpty { await load() } }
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
            .frame(width: 50, height: 50)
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
                ProgressView().tint(Theme.accent)
            } else {
                Button("Import") { Task { await importPlaylist(playlist) } }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .buttonStyle(.plain)
                    .disabled(importing != nil)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 68)
    }

    private func load() async {
        loading = playlists.isEmpty
        error = nil
        do {
            let payload = try await API.shared.ytmusicPlaylists()
            if payload.available {
                playlists = payload.items
            } else {
                error = "The connected YouTube Music account is not reachable right now."
            }
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func importPlaylist(_ playlist: YtPlaylist) async {
        importing = playlist.id
        result = nil
        defer { importing = nil }
        do {
            let payload = try await API.shared.importYtPlaylist(id: playlist.id)
            imported.insert(playlist.id)
            result = payload.imported > 0
                ? "Imported \(payload.imported) new songs from \(payload.playlist.title)."
                : "\(payload.playlist.title) was already in your library."
            onImported()
        } catch {
            result = error.localizedDescription
        }
    }
}
