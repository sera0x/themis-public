import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Account and app settings. The name here is the one the app shows; the
/// sign-in identity (email or username) is fixed by however you signed up.
struct SettingsView: View {
    @State private var session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var handle = ""
    @State private var savingHandle = false
    @State private var handleNotice: String?
    @FocusState private var handleFocused: Bool
    @State private var downloads = DownloadStore.shared
    @AppStorage("downloadQuality") private var downloadQuality = "high"
    @AppStorage(DJTalkMode.defaultsKey) private var djTalk = "normal"
    @State private var player = Player.shared
    @State private var lyricsSettings = LyricsSettings.shared
    @State private var animatedArt = AnimatedArt.shared
    @State private var youTubeAuth = YouTubeAuth.shared
    @State private var showYouTubeLogin = false
    @State private var saving = false
    @State private var notice: String?
    @State private var showImport = false
    @State private var showEqualiser = false
    @State private var vocalLevel = Double(AudioEffects.shared.settings.vocalLevel)
    @State private var showSpotifyHistory = false
    @State private var showAddAccount = false
    @State private var lastfmText = "Checking…"
    @State private var showJoin = false
    /// Country override for the Home country chart (PATCH /account).
    @State private var countryCode: String?
    @State private var savingCountry = false
    @State private var countryNotice: String?
    @State private var showArtist = false
    @State private var diagRefresh = 0
    @State private var diagSending = false
    @State private var diagNotice: String?
    // Bundle 185: profile image editable only here in Settings.
    @State private var showAvatarSource = false
    @State private var showAvatarLibrary = false
    @State private var showAvatarFiles = false
    @State private var showAvatarCamera = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var avatarBusy = false
    @State private var avatarNotice: String?
    @State private var avatarPreview: UIImage?
    // Build 205: manual update check (ignores the launch snooze).
    @State private var updateChecking = false
    @State private var manualUpdate: UpdateChecker.Available?
    @State private var updateNotice: String?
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
        // Bundle 184: track Player settings changes so toggles
        // move instantly (computed UserDefaults reads are not
        // @Observable-tracked; see Player.settingsVersion).
        let _ = player.settingsVersion
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    identity
                    nameSection
                    usernameSection
                    details
                    countrySection
                    appearanceSection
                    motionSection
                    youTubeSignInSection
                    playbackSection
                    musicSection
                    offlineSection
                    diagnosticsSection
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
            .confirmationDialog("Profile photo", isPresented: $showAvatarSource,
                                titleVisibility: .visible) {
                Button("Photo Library") { showAvatarLibrary = true }
                Button("Files") { showAvatarFiles = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Camera") { showAvatarCamera = true }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Choose where the photo comes from.")
            }
            .alert("New version",
                   isPresented: Binding(
                       get: { manualUpdate != nil },
                       set: { if !$0 { manualUpdate = nil } })) {
                if let update = manualUpdate {
                    Button("Update") {
                        UpdateChecker.shared.open(update)
                        manualUpdate = nil
                    }
                    Button("Later", role: .cancel) {
                        UpdateChecker.shared.snooze(update)
                        manualUpdate = nil
                    }
                }
            } message: {
                Text(manualUpdate?.message ?? "")
            }
            .alert("Check for update",
                   isPresented: Binding(
                       get: { updateNotice != nil },
                       set: { if !$0 { updateNotice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(updateNotice ?? "")
            }
            .photosPicker(isPresented: $showAvatarLibrary, selection: $avatarItem,
                          matching: .images)
            .onChange(of: avatarItem) { _, item in
                guard let item else { return }
                Task {
                    defer { avatarItem = nil }
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await uploadAvatar(image)
                    } else {
                        avatarNotice = "Could not read that photo."
                    }
                }
            }
            .fileImporter(isPresented: $showAvatarFiles,
                          allowedContentTypes: [.image]) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url),
                       let image = UIImage(data: data) {
                        Task { await uploadAvatar(image) }
                    } else {
                        avatarNotice = "Could not read that file. Pick an image."
                    }
                case .failure:
                    avatarNotice = "Could not open that file."
                }
            }
            .sheet(isPresented: $showAvatarCamera) {
                AvatarCameraPicker { image in
                    if let image { Task { await uploadAvatar(image) } }
                }
                .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showJoin) {
            CollabJoinView { _ in onLibraryChanged() }
        }
        .sheet(isPresented: $showArtist) {
            ArtistMixView { _ in onLibraryChanged() }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if name.isEmpty { name = me?.displayName ?? "" }
            if handle.isEmpty { handle = me?.handle ?? "" }
            if countryCode == nil {
                countryCode = me?.country ?? TrendingStore.shared.country
            }
        }
    }

    // MARK: - Pieces

    private var identity: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                Circle().fill(Theme.surfaceHi)
                if let avatarPreview {
                    Image(uiImage: avatarPreview).resizable().scaledToFill()
                        .clipShape(Circle())
                } else if let picture = me?.picture, let url = URL(string: picture), !picture.isEmpty {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        initial
                    }
                    .clipShape(Circle())
                } else {
                    initial
                }
                if avatarBusy {
                    WavyLoader().tint(.white)
                        .frame(width: 62, height: 62)
                        .background(Circle().fill(Color.black.opacity(0.4)))
                }
                }
                .frame(width: 62, height: 62)
                Button { showAvatarSource = true } label: {
                    Text("Edit")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.bg)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Theme.accent, in: Capsule())
                }
                .frame(minWidth: 48, minHeight: 48, alignment: .bottomTrailing)
                .buttonStyle(PlainHit())
                .disabled(avatarBusy)
                .offset(x: 10, y: 6)
                .accessibilityIdentifier("settings-avatar-edit")
                .accessibilityLabel("Edit profile photo")
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(me?.displayName ?? "")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(me.map { "@\($0.handle)" } ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let avatarNotice {
                Text(avatarNotice)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
                    .accessibilityIdentifier("settings-avatar-notice")
            }
        }
    }

    /// Centre-crop square, shrink to 512, upload to the existing
    /// POST profile/avatar (auth, own account server-side).
    private func uploadAvatar(_ image: UIImage) async {
        guard !avatarBusy else { return }
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { avatarNotice = "Could not read that photo."; return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let square = UIGraphicsImageRenderer(
            size: CGSize(width: 512, height: 512), format: format).image { _ in
            image.draw(in: CGRect(x: -(image.size.width - side) / side * 256,
                                  y: -(image.size.height - side) / side * 256,
                                  width: image.size.width / side * 512,
                                  height: image.size.height / side * 512))
        }
        guard let jpeg = square.jpegData(compressionQuality: 0.85),
              jpeg.count <= 2_000_000 else {
            avatarNotice = "That photo is too large."
            return
        }
        avatarPreview = square
        avatarBusy = true
        avatarNotice = nil
        defer { avatarBusy = false }
        do {
            _ = try await API.shared.uploadAvatar(image: jpeg)
            await session.refreshMe()
            avatarNotice = "Saved."
            ToastCenter.shared.show("Profile picture updated.")
        } catch {
            avatarPreview = nil
            avatarNotice = "Could not save that photo. Try again."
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
                .buttonStyle(PlainHit())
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

    /// Public username (@handle): what people search and see under
    /// your display name. Editable; server checks it is free.
    private var usernameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Username")
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Text("@").foregroundStyle(Theme.dim)
                    TextField("", text: $handle)
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.text)
                        .focused($handleFocused)
                        .submitLabel(.done)
                        .onSubmit(saveHandle)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1)
                )
                Button(action: saveHandle) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .fill(Theme.accent)
                        if savingHandle {
                            EqBars(color: Theme.bg, height: 10)
                        } else {
                            Text("Save")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.bg)
                        }
                    }
                    .frame(width: 78, height: 46)
                }
                .buttonStyle(PlainHit())
                .disabled(!canSaveHandle)
                .opacity(canSaveHandle ? 1 : 0.45)
            }
            Text(handleNotice ?? "3-24 letters, numbers, _ or -. People find you by this or your display name.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.dim)
        }
    }

    private var cleanHandle: String {
        handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
            .lowercased()
    }

    private var canSaveHandle: Bool {
        !savingHandle && cleanHandle.count >= 3 && cleanHandle != (me?.handle ?? "")
    }

    private func saveHandle() {
        guard canSaveHandle else { return }
        handleFocused = false
        savingHandle = true
        handleNotice = nil
        let wanted = cleanHandle
        Task {
            defer { savingHandle = false }
            do {
                let stored = try await API.shared.updateHandle(wanted)
                await session.refreshMe()
                handle = stored
                handleNotice = "Saved. You are @\(stored) now."
            } catch {
                handleNotice = error.localizedDescription
            }
        }
    }

    private var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !saving && !trimmed.isEmpty && trimmed != (me?.displayName ?? "")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Privacy")
            NavigationLink { PrivacySettingsView() } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Privacy")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("Visibility, messages and blocked people")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 8)
                    WebIcon(name: .chevron_forward, size: 14)
                        .foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .accessibilityIdentifier("settings-privacy")
            sectionTitle("Account")
            VStack(spacing: 0) {
                infoRow("Email", me?.email.isEmpty == false ? (me?.email ?? "") : "Not added")
                divider
                infoRow("Signed in with", providerLabel)
                divider
                infoRow("Username", me.map { "@\($0.handle)" } ?? "")
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
    }

    /// Countries the Home country chart can be pinned to. The
    /// server detects a country by default; picking one here
    /// overrides it on the account (PATCH /account {country}).
    private static let chartCountries: [(code: String, name: String)] = [
        ("NG", "Nigeria"), ("GH", "Ghana"), ("ZA", "South Africa"),
        ("KE", "Kenya"), ("US", "United States"), ("GB", "United Kingdom"),
        ("CA", "Canada"), ("AU", "Australia"), ("IN", "India"),
        ("BR", "Brazil"), ("JP", "Japan"), ("DE", "Germany"),
        ("FR", "France"),
    ]

    private var countrySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Charts")
            Menu {
                ForEach(Self.chartCountries, id: \.code) { country in
                    Button {
                        saveCountry(country.code)
                    } label: {
                        if countryCode == country.code {
                            Label(country.name, systemImage: "checkmark")
                        } else {
                            Text(country.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Country chart")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("The \"Top hits\" row on Home")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 8)
                    if savingCountry {
                        EqBars(color: Theme.dim, height: 10)
                    } else {
                        Text(Self.chartCountries.first { $0.code == countryCode }?.name
                             ?? TrendingStore.shared.countryName
                             ?? "Automatic")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.dim)
                        WebIcon(name: .chevron_down, size: 14)
                            .foregroundStyle(Theme.dim)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 58)
                .contentShape(Rectangle())
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .accessibilityIdentifier("settings-country-chart")
            if let countryNotice {
                Text(countryNotice)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private func saveCountry(_ code: String) {
        guard !savingCountry, code != countryCode else { return }
        let previous = countryCode
        countryCode = code
        savingCountry = true
        countryNotice = nil
        Task {
            defer { savingCountry = false }
            do {
                _ = try await API.shared.updateCountry(code)
                await session.refreshMe()
                // Home must refetch so the country row swaps over.
                TrendingStore.shared.invalidate()
                countryNotice = "Saved. Your Home chart updates on its next load."
            } catch {
                countryCode = previous
                countryNotice = "Could not save your country. Try again."
            }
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
                                WebIcon(name: .checkmark, size: 14)
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 58)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    if offset == 0 { divider }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
    }

    /// Build 172 diagnostics: anim/cold/end/resume counters,
    /// visible on the phone so a bug report can be read exactly
    /// (animated race, cold deadline, end watchdog, resume seek).
    /// Counters only -- no playback-route switch returns.
    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Diagnostics")
            VStack(alignment: .leading, spacing: 10) {
                Text(PlaybackDiag.summary)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .textSelection(.enabled)
                    .id(diagRefresh)
                HStack(spacing: 16) {
                    Button("Refresh") { diagRefresh += 1 }
                        .frame(minHeight: 48)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    // Bundle198 one-tap diagnostics send:
                    // counts-only upload now + summary copied
                    // for a support message.
                    Button(diagSending ? "Sending…" : "Send diagnostics") {
                        diagSending = true
                        DiagnosticsSend.send { ok in
                            diagSending = false
                            diagNotice = ok
                                ? "Sent. Summary also copied."
                                : "Could not send — summary copied instead."
                        }
                    }
                    .disabled(diagSending)
                    .frame(minHeight: 48)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    Button("Reset counters") {
                        PlaybackDiag.reset()
                        diagRefresh += 1
                    }
                    .frame(minHeight: 48)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                }
                if let diagNotice {
                    Text(diagNotice)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
    }

    // (dt/150) Playback Route section removed at the user's request:
    // "after we are done, remove that. No need showing users that."
    // The PlaybackRoute logic (phone-first default ON) and the diag
    // counters keep working; only the Settings UI is gone.

    /// Per-user YouTube login (1.17ds): the phone resolves for itself,
    /// and a signed-in account is far less likely to hit YouTube's
    /// bot-checks than an anonymous request. Optional, never forced;
    /// the server proxy stays the fallback either way.
    private var youTubeSignInSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("YouTube")
            if youTubeAuth.isSignedIn {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Signed in to YouTube")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("Signed in " + (youTubeAuth.signedInDateText ?? ""))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 8)
                    Button("Sign out") { youTubeAuth.signOut() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 14)
                .frame(height: 58)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            } else {
                Button { showYouTubeLogin = true } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sign in with YouTube")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                            Text("Plays more reliably")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer(minLength: 8)
                        WebIcon(name: .chevron_forward, size: 14)
                            .foregroundStyle(Theme.dim)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .sheet(isPresented: $showYouTubeLogin) {
                    YouTubeLoginView()
                }
            }
        }
    }

    /// Apple's animated covers, the same artwork the web player paints over
    /// the still. Also removable from the player itself with one tap.
    private var motionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Animated artwork")
            Button {
                animatedArt.enabled.toggle()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Moving covers")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("In the player and on the lock screen")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 8)
                    if animatedArt.enabled {
                        WebIcon(name: .checkmark, size: 14)
                            .foregroundStyle(Theme.text)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 58)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        }
    }

    /// Same timer the web player offers, with the same two modes: a countdown
    /// that fades the music out, or stop when this song ends.
    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Playback")
            VStack(spacing: 0) {
                crossfadeRow
                // Bundle 178: DJ talk setting hidden with DJ
                // flagged off; row + key stay for rollback/179.
                if FeatureFlags.djEnabled {
                    divider
                    djTalkRow
                }
                divider
                toggleRow(icon: .moon, title: "Private session",
                          subtitle: "Plays don't count toward taste, history or your profile (6 hours max)",
                          isOn: Binding(get: { PrivateSession.shared.isOn },
                                        set: { PrivateSession.shared.isOn = $0 }))
                divider
                toggleRow(icon: .checkmark, title: "Normalise volume",
                          subtitle: "Match loudness across tracks",
                          isOn: Binding(get: { player.normaliseOn }, set: { player.normaliseOn = $0 }))
                divider
                toggleRow(icon: .download_outline, title: "Low data mode",
                          subtitle: "Smaller artwork, no background downloads",
                          isOn: Binding(get: { player.lowDataOn }, set: { player.lowDataOn = $0 }))
                divider
                toggleRow(icon: .musical_notes, title: "Animated art",
                          subtitle: "Album covers that move, in the player and on the lock screen",
                          isOn: Binding(get: { animatedArt.enabled }, set: { animatedArt.enabled = $0 }))
                divider
                toggleRow(icon: .musical_notes, title: "Discover video previews",
                          subtitle: "Muted video over the cover",
                          isOn: Binding(get: { animatedArt.discoverVideo }, set: { animatedArt.discoverVideo = $0 }))
                divider
                toggleRow(icon: .image_outline, title: "Follow artwork colours",
                          subtitle: "The accent colour comes from the song's cover",
                          isOn: Binding(get: { player.followArtworkColors }, set: { player.followArtworkColors = $0 }))
                divider
                toggleRow(icon: .musical_notes, title: "FlowMix",
                          subtitle: "Keep the same feel when a queue ends",
                          isOn: Binding(get: { player.flowMixOn }, set: { player.flowMixOn = $0 }))
                divider
                // Crossfeed here; Sing + AutoMix live in Settings
                // too (Excel 2026-12-16: off the player).
                toggleRow(icon: .swap_horizontal, title: "Crossfeed",
                          subtitle: "Blend the channels a little so headphones sound less hard-panned",
                          isOn: Binding(get: { AudioEffects.shared.settings.crossfeed }, set: { AudioEffects.shared.settings.crossfeed = $0 }))
                divider
                VStack(alignment: .leading, spacing: 6) {
                toggleRow(icon: .musical_notes, title: "AutoMix",
                          subtitle: "Blend into the next song",
                          isOn: Binding(get: { player.autoMixOn },
                                        set: { player.autoMixOn = $0; if $0 { player.refreshAutoMixMeta() } }))
                }
                divider
                singRow
                divider
                VStack(alignment: .leading, spacing: 6) {
                    Text("Audio quality")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text("Auto saves data on mobile")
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
            sectionTitle("Lyrics")
            VStack(spacing: 0) {
                toggleRow(icon: .language_outline, title: "Translate lyrics",
                          subtitle: "Show lyrics in \(lyricsSettings.translateLanguage)",
                          isOn: Binding(get: { lyricsSettings.translateOn }, set: { lyricsSettings.translateOn = $0 }))
                if lyricsSettings.translateOn {
                    divider
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(TranslateLanguage.allCases) { lang in
                                Button { lyricsSettings.translateLanguage = lang.rawValue } label: {
                                    Text(lang.rawValue)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(lyricsSettings.translateLanguage == lang.rawValue ? Theme.bg : Theme.text)
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .background(lyricsSettings.translateLanguage == lang.rawValue ? Theme.accent : Theme.surfaceHi, in: Capsule())
                                }.buttonStyle(PlainHit())
                            }
                        }.padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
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


    /// Sing (moved off the player, Excel 2026-12-16): live vocal
    /// level, applies mid-song through LiveAudio. 100% = original,
    /// lower = vocals pulled down so you sing over the track.
    private var singRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                WebIcon(name: .musical_notes, size: 15)
                    .foregroundStyle(Theme.text)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sing")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text("Pull the centre vocal down and sing over the track")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                }
                Spacer()
                Text("Vocals \(Int(vocalLevel * 100))%")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            Slider(value: $vocalLevel, in: 0...1, step: 0.01) { _ in }
                .tint(Theme.dim)
                .onChange(of: vocalLevel) { _, value in
                    AudioEffects.shared.settings.vocalLevel = Float(value)
                }
            HStack(spacing: 10) {
                ForEach([0.0, 0.3, 0.6, 1.0], id: \.self) { level in
                    Button(level == 1 ? "Off" : "\(Int(level * 100))%") {
                        vocalLevel = level
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14).frame(height: 36)
                    // Selected = mid-grey, never all white.
                    .background(abs(vocalLevel - level) < 0.01 ? Theme.toggleOn : Color.white.opacity(0.12),
                                in: Capsule())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// Talk-less setting (Claude DJ spec): how often the DJ
    /// talks between mini-sets. Grey segmented control like
    /// Audio quality; same persisted key as the DJ screen pills.
    private var djTalkRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DJ talk")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)
            Text("Off never talks, Less every second set, Normal before every set")
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
            Picker("DJ talk", selection: $djTalk) {
                Text("Off").tag("off")
                Text("Less").tag("less")
                Text("Normal").tag("normal")
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings-dj-talk")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(BWToggleStyle())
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
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(2)
                    }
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
            .frame(minHeight: 48)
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
                            subtitle: "") {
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
        }
    }

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("App")
            VStack(spacing: 0) {
                infoRow("Version", Self.version)
                divider
                Button {
                    guard !updateChecking else { return }
                    updateChecking = true
                    Task {
                        defer { updateChecking = false }
                        switch await UpdateChecker.shared.checkManually() {
                        case .available(let update):
                            manualUpdate = update
                        case .upToDate:
                            updateNotice = "You're up to date."
                        case .failed:
                            updateNotice = "Couldn't check for updates. Try again when you're online."
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Text("Check for update")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text)
                        Spacer(minLength: 12)
                        if updateChecking {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                divider
                infoRow("Playback", "AAC 128 kbps · normalised")
                divider
                Link(destination: URL(string: "mailto:support@playthemis.xyz")!) {
                    infoRow("Support", "support@playthemis.xyz")
                }
                .buttonStyle(.plain)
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


/// Native camera for the Settings avatar edit (bundle 185).
/// allowsEditing gives the square crop; no custom cropper.
private struct AvatarCameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
                             UINavigationControllerDelegate {
        let parent: AvatarCameraPicker
        init(_ parent: AvatarCameraPicker) { self.parent = parent }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
            parent.dismiss()
            parent.onPick(image)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
            parent.onPick(nil)
        }
    }
}
