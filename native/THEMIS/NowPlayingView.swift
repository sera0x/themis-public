import SwiftUI

struct NowPlayingView: View {
    /// The morph namespace, and the close action. Both are nil when the
    /// player is opened from a pushed page (artist / playlist), where
    /// there is no mini player to morph from: then it falls back to the
    /// plain fullScreenCover behaviour and the environment dismiss.
    let namespace: Namespace.ID?
    let onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @State private var player = Player.shared

    init(namespace: Namespace.ID? = nil, onClose: (() -> Void)? = nil) {
        self.namespace = namespace
        self.onClose = onClose
    }

    /// Close the player: the overlay's action when one was given,
    /// otherwise the system dismiss for the pushed-page cover.
    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
    @State private var wash: Color?
    @State private var scrubbing: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    // Build 163 amended: no player->DJ overlay any more (pill
    // tap = DJ Switch in-player, below), so showDJ is gone.
    @State private var nav = Navigation.shared
    @State private var showSpeed = false
    @State private var library = LibraryState.shared
    @State private var downloads = DownloadStore.shared
    @State private var actions = ActionCenter.shared
    @State private var art = AnimatedArt.shared
    @State private var youTubeAuth = YouTubeAuth.shared
    @State private var showYouTubeLogin = false
    @State private var showYouTubePrompt = false
    /// The failure episode already prompted: the alert appears once per
    /// failure, not on every retry (FIX 8).
    @State private var promptedEpisode = 0
    /// The track's real animated cover (nil when Apple has none).
    /// Hoisted here so the full-screen background and the small
    /// square share one fetch -- the square no longer fetches itself.
    @State private var motionCover: MotionCover?

    /// (1.17dn) Motion plays inside the SHORT square in-app (the
    /// video is the square's content, not the full-screen
    /// background). Full-screen animated is lockscreen only. On Low
    /// Data the art stays small and static. Tracks without a real
    /// cover never get generated motion.
    private var bigAnimated: Bool {
        motionCover != nil && art.enabled
            && !player.motionGate.blocked
            && !UIAccessibility.isReduceMotionEnabled
    }

    @StateObject private var share = ShareCenter.shared

    @ObservedObject private var visualizer = AudioVisualizer.shared

    private var track: Track? { player.current }


    var body: some View {
        ZStack {
            // Background is the colour wash only.
            ArtworkWash(color: player.followArtworkColors ? wash : nil)
            VStack(spacing: 0) {
                topBar
                stage


                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track?.title ?? "Nothing playing")
                        .accessibilityIdentifier("player-title")
                            .font(.themis(22, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Button {
                            if let name = track?.artist, !name.isEmpty {
                                // Open the artist the way Search does: on the
                                // Search tab's stack, with a back button and
                                // the mini player still visible. The sheet
                                // route had neither. Dismiss the player
                                // first, then push once it is gone.
                                let trimmed = name.split(separator: ",").first.map(String.init) ?? name
                                let clean = trimmed.trimmingCharacters(in: .whitespacesAndNewlines).themisArtist
                                close()
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 350_000_000)
                                    Navigation.shared.tab = .search
                                    Navigation.shared.searchPath.append(SearchRoute(artist: clean))
                                }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Text(track?.artist ?? "")
                                    .font(.themis(15))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                    .lineLimit(1)
                                WebIcon(name: .chevron_forward, size: 11)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .buttonStyle(PlainHit())
                        .disabled(track?.artist.isEmpty ?? true)
                        // (dt/150) Why this song: the server's reason for
                        // the pick ("because you liked X"). Only when the
                        // server actually sent one.
                        if let reason = track?.honestReasonLine {
                            Text(reason)
                                .font(.themis(12))
                                .foregroundStyle(Color.white.opacity(0.5))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        // Speed sits just above the like button, where the
                        // user asked for it, with a full 44pt tap target.
                        // This used to be a SwiftUI Menu, but taps on its
                        // rows never landed (the menu opened, nothing was
                        // set) and the label never refreshed -- the rate
                        // is a computed UserDefaults read, so @Observable
                        // never saw it change. Now an explicit Button
                        // opening a sheet of plain Buttons (each 44pt+,
                        // each calling setPlaybackRate and dismissing),
                        // and setPlaybackRate bumps playbackRateVersion,
                        // which the label reads via .id so it refreshes
                        // to the chosen speed at once.
                        Button {
                            Haptics.light()
                            showSpeed = true
                        } label: {
                            Text("\(String(format: "%g", player.playbackRate))x")
                                .font(.themis(13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .controlGlass(Capsule())
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .id(player.playbackRateVersion)
                        .accessibilityLabel("Playback speed")
                    }
                    // Like: back in the title row, below the speed menu.
                    if let track {
                        Button {
                            Haptics.medium()
                            Task { await library.toggleLike(track) }
                        } label: {
                            WebIcon(name: library.isLiked(track) ? .heart : .heart_outline, size: 22)
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                                .frame(width: 44, height: 44)
                                // Build 162 heart morph: dip, fill,
                                // swell ~1.5x, settle (420ms).
                                .heartSpinSplash(library.isLiked(track))
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel("Like")
                    }
                }
                // (1.17dk) minWidth: 0 pins this row to the proposed
                // width. Plain maxWidth: .infinity passes the child's
                // width through as its lower bound, so the row's
                // lineLimit(1) title/artist Texts -- whose ideal width
                // is their full unwrapped length -- reported that width
                // to the VStack, which adopted it and centred on the
                // screen, clipping every row on both sides. Pinned,
                // the Texts truncate inside 366pt instead.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .padding(.top, 16)

                scrubber
                    .padding(.top, 14)

                controls
                    .padding(.top, 6)

                extraRow
            }
            // (1.17dk) Structural guarantee for the whole column: a
            // FINITE maxWidth clamps the frame's reported size, so no
            // child -- content-wide or glass-inflated -- can push the
            // VStack past the screen again. 366pt of content + the
            // 24pt margins below = exactly the screen width.
            .frame(maxWidth: UIScreen.main.bounds.width - 48)
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
        .screenBackground()
        .statusBarHidden(false)
        .overlay {
            // The ··· sheet. It used to live only in MainTabs, which sits
            // behind this full-screen player, so tapping ··· here did
            // nothing visible until the player was minimised.
            if let track = actions.track {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { actions.track = nil }
                    TrackActionSheet(track: track)
                        .background(Theme.bg, in: RoundedRectangle(cornerRadius: Theme.sheetRadius, style: .continuous))
                        .frame(maxHeight: UIScreen.main.bounds.height * 0.58)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            // The in-app share preview page, above the player.
            if let preview = share.preview {
                SharePreviewView(preview: preview)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // The lyrics picker, above the share preview.
            if let picker = share.lyricsPicker {
                LyricsPickerView(data: picker)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }

        .onAppear {
            // The player is an overlay (MainTabs) or a cover over a
            // pushed page (artist/playlist): a field focused
            // underneath -- global search, Liked Songs filter, chat
            // composer -- keeps first responder, so its keyboard sat
            // over the full player (Excel 2026-12-21). The player has
            // no text field of its own; drop the keyboard on open,
            // every path. Sheets opened FROM the player (create
            // playlist name) still raise it normally.
            hideKeyboard()
            if player.presentLyrics { showLyrics = true; player.presentLyrics = false }
            if player.presentQueue { showQueue = true; player.presentQueue = false }
            maybeShowYouTubePrompt()
        }
        // (FIX 8) A track failed while the listener was signed out of
        // YouTube: the sign-in is a modal here, not the old 12pt link
        // under the times that was easy to miss.
        .onChange(of: player.youTubePromptEpisode) { _, _ in maybeShowYouTubePrompt() }
        // Bundle195: lyrics left open must not stay over new song.
        .onChange(of: track?.id) { _, _ in showLyrics = false }
        .task { await library.refresh() }
        .task(id: track?.id) {
            // Fetch the cover even when animation is off: the toggle
            // only appears when a cover exists, so gating the fetch
            // on the setting meant turning it off once removed the
            // way back. Only the video itself is gated on the
            // setting, in bigAnimated above. MotionCache retries a
            // failed fetch itself (cold server, 3G).
            motionCover = nil
            guard let track else { return }
            let found = await MotionCache.shared.cover(for: track)
            guard !Task.isCancelled else { return }
            motionCover = found
        }
        .sheet(isPresented: $showSpeed) { speedSheet }
        // Build 163 amended (Excel): the player DJ pill is DJ
        // Switch in-player; it never opens the DJ screen, so
        // the build159 DJ overlay is removed entirely. DJ is
        // entered from the Home card only.
        // Up next as a system sheet, like Playback speed (build
        // 104): the old hand-rolled overlay panel (dim scrim +
        // painted rounded rect + fixed 220pt list) never got the
        // system's Liquid Glass sheet material, drag-to-dismiss
        // or detents, and read as a flat card over the player.
        .sheet(isPresented: $showQueue) { QueueSheet() }
        .task(id: track?.id) { player.refreshAutoMixMeta() }
        .alert("Sign in with YouTube?", isPresented: $showYouTubePrompt) {
            Button("Sign in with YouTube") { showYouTubeLogin = true }
            Button("Not now", role: .cancel) { }
        } message: {
            Text("Fewer songs fail to start.")
        }
        .sheet(isPresented: $showYouTubeLogin) { YouTubeLoginView() }
    }

    /// (FIX 8) Surface the sign-in once for the failure episode that
    /// raised it; "Not now" is the whole dismissal, no storage needed.
    private func maybeShowYouTubePrompt() {
        guard player.youTubePromptEpisode > promptedEpisode,
              !youTubeAuth.isSignedIn else { return }
        promptedEpisode = player.youTubePromptEpisode
        showYouTubePrompt = true
    }

    /// Playback speed as explicit full-width Buttons in a sheet, not a
    /// Menu: every row is a real 44pt+ tap target that sets the rate and
    /// dismisses, with a checkmark on the current speed. The Menu's rows
    /// never landed their taps.
    private var speedSheet: some View {
        NavigationStack {
            List {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button {
                        player.setPlaybackRate(rate)
                        showSpeed = false
                    } label: {
                        HStack {
                            Text(rate == 1.0 ? "1x (Normal)" : "\(String(format: "%g", rate))x")
                                .font(.themis(16))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if player.playbackRate == rate {
                                WebIcon(name: .checkmark, size: 14)
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                }
            }
            .navigationTitle("Playback speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showSpeed = false }
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }

    // Web .np-top at phone width (max-width:520px): the "Now playing"
    // label is hidden, so the row is just the four buttons. Each button is
    // a 40px glass circle (.np-icon): white .07 over blur(14px), hairline.
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { close() } label: {
                WebIcon(name: .chevron_down, size: 22)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("player-close")
            .accessibilityLabel("Close player")

            Spacer()

            HStack(spacing: 10) {
                Button { showQueue = true } label: {
                    WebIcon(name: .list, size: 26)
                        .foregroundStyle(showQueue ? Theme.accent : .white)
                        .frame(width: 40, height: 40)
                        .npCircle()
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Up next")

                Button {
                    if let track { ActionCenter.shared.present(track) }
                } label: {
                    WebIcon(name: .ellipsis_horizontal, size: 26)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .npCircle()
                }
                .buttonStyle(PressScale(scale: 0.88))
                .accessibilityLabel("More options")
            }
        }
    }

    // Web .np-art: width min(78vw, 312px).
    // (1.17do) Restored 1.17dh. The dj full-width art (366pt on
    // iPhone 11) is the +54pt that made the square taller than the
    // older builds.
    private var artSize: CGFloat { min(UIScreen.main.bounds.width * 0.78, 312) }

    /// Swipe the stage: left next, right previous, down close.
    private var stageDrag: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { g in
                if g.translation.width < -60 { player.next() }
                else if g.translation.width > 60 { player.previous() }
                else if g.translation.height > 60 { close() }
            }
    }

    // Web .np-stage: flex:1, the cover centred in the space between the top
    // bar and the titles — not pushed up against the top bar.
    private var stage: some View {
        VStack(spacing: 0) {
            if showLyrics || vSize == .compact {
                // Web keeps lyrics inside the player sheet (np-lyrics),
                // not in a separate popup: the cover swaps for the words.
                // Bundle189 (Excel screenshot): the lyrics block was a
                // square pinned in the top half with empty space above
                // and the title far below. It now fills the whole
                // stage down to the title, so the line playing now
                // sits centred in the thumb zone and the lines around
                // it fill the space. The player is a dock exception
                // (it is the player); no dock is added here.
                LyricsPanel(track: track,
                            wash: player.followArtworkColors ? wash : nil)
                    .frame(maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                Spacer(minLength: 0)
                // (1.17dn) Animated tracks show the SHORT square too,
                // with the motion inside it (motionActive). The
                // square carries its own videocam badge.
                NowPlayingArtwork(track: track, size: artSize, color: $wash, cover: motionCover, motionActive: bigAnimated)
                    .playerArtMorph(namespace: namespace)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: track?.id)
                    .gesture(stageDrag)
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The current track's download progress (0-1) while it is
    /// downloading, nil otherwise. Shown in the scrubber times row.
    private var downloadStatus: String? {
        guard let vid = track?.videoId,
              let item = downloads.items[vid] else { return nil }
        switch item.state {
        case .downloading(let p):
            return p > 0 ? "Downloading… \(Int(p * 100))%" : "Preparing download…"
        case .queued: return "Queued for download"
        case .paused(let p): return p > 0 ? "Download paused at \(Int(p * 100))%" : "Download paused"
        case .failed: return "Download failed — retry in Downloads"
        case .done: return nil
        }
    }

    private var scrubber: some View {
        // Unknown catalogue total is an unknown state, not 0:01:
        // bar empty, total label --:--, seek inert until the
        // server confirm lands (What they say, catalogue NULL).
        let knownTotal = player.displayDuration > 2
        let total = knownTotal ? player.displayDuration : 1
        let value = scrubbing ?? player.position
        return VStack(spacing: 3) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16)).frame(height: 6)
                    Capsule().fill(Color.white)
                        .frame(width: max(0, min(1, value / total)) * width, height: 6)
                    // Build 162: knob always visible (was scrub-only,
                    // so the bar read as a bare grey line).
                    Circle()
                        .fill(Color.white)
                        .frame(width: 12, height: 12)
                        .scaleEffect(scrubbing == nil ? 0.85 : 1.15)
                        .offset(x: max(0, min(1, value / total)) * width - 6)
                }
                // 44pt hit target (was 22pt): the visible bar is 6pt,
                // so taps kept missing the strip and the timer felt
                // untappable. Tap (down+up) and drag both seek.
                .frame(height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let ratio = min(1, max(0, gesture.location.x / width))
                            scrubbing = ratio * total
                        }
                        .onEnded { _ in
                            if let target = scrubbing { player.seek(target) }
                            scrubbing = nil
                        }
                )
            }
            .frame(height: 44)

            HStack {
                Text(TrackRow.clock(value))
                Spacer()
                // The download status lives here, between the two times.
                // The like is back in the title row, where it belongs.
                if let status = downloadStatus {
                    Text(status)
                        .font(.themis(12))
                        .foregroundStyle(Color.white.opacity(0.75))
                }
                Spacer()
                Text(knownTotal ? TrackRow.clock(total) : "--:--")
            }
            .font(.themis(12).monospacedDigit())
            .foregroundStyle(Theme.faint)
            // A stop after the mid-song retries ran out used to leave
            // a dead player with no explanation (lastError was never
            // shown anywhere). Surface it under the times so the
            // listener knows the song is held, not finished — tapping
            // play reloads it from the held position.
            if let error = player.lastError {
                Text(error)
                    .font(.themis(12))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { player.toggleShuffle() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .shuffle24, size: 24)
                        .foregroundStyle(player.isShuffled ? Color.white : Theme.faint)
                        .shadow(color: .black.opacity(0.7), radius: 4, y: 1)
                    if player.isShuffled { Circle().fill(.white).frame(width: 4, height: 4).offset(y: 8) }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Shuffle")
            Spacer()
            Button { player.previous() } label: {
                WebIcon(name: .play_back, size: 30)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 4, y: 1)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Previous")
            Spacer()
            Button { Haptics.light(); player.toggle() } label: {
                ZStack {
                    Circle().fill(Color.white).frame(width: 66, height: 66)
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                    // Build 166 (Excel): no wave-bars loading
                    // animation in the transport -- always
                    // play/pause (pause while loading/buffering
                    // too; tap pauses). Same rule as miniplayer.
                    // Build 162 morph: glyph crossfades/scales through
                    // the swap while the button dips/swells (420ms).
                    Group {
                        if player.showsPauseIcon {
                            WebIcon(name: .pause24, size: 34)
                                .foregroundStyle(Color.black)
                        } else {
                            WebIcon(name: .play24, size: 34)
                                .foregroundStyle(Color.black)
                        }
                    }
                    .id(player.showsPauseIcon ? "pause" : "play")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.18), value: player.showsPauseIcon)
                }
                .playPauseMorph(player.showsPauseIcon)
            }
            .buttonStyle(PlainHit())
            // The label follows the state, so the UI test can prove
            // playback started: tapping flips it Play -> Pause.
            .accessibilityLabel(player.showsPauseIcon ? "Pause" : "Play")
            Spacer()
            Button { player.next() } label: {
                WebIcon(name: .play_forward, size: 30)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 4, y: 1)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel("Next")
            Spacer()
            Button { player.toggleRepeat() } label: {
                ZStack(alignment: .bottom) {
                    WebIcon(name: .repeat24, size: 24)
                        .foregroundStyle(player.repeatMode == .off ? Theme.faint : Color.white)
                        .shadow(color: .black.opacity(0.7), radius: 4, y: 1)
                    if player.repeatMode == .one {
                        Text("1").font(.themis(11, weight: .bold)).foregroundStyle(.white).offset(y: 8)
                    } else if player.repeatMode == .all {
                        Circle().fill(.white).frame(width: 5, height: 5).offset(y: 9)
                    }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(PressScale(scale: 0.9))
            .accessibilityLabel(player.repeatMode == .one ? "Repeat one" : (player.repeatMode == .all ? "Repeat all" : "Repeat off"))
        }
        .tint(.white)
        // (1.17dl) Dock removed at the user's request: the transport
        // is bare icons again, exactly as in 1.17dh -- no capsule, no
        // glass, no background, no shadow, no width cap.
        .padding(.top, 10)
    }

    /// Bundle191: AutoMix/FlowMix visible + tappable low in the
    /// thumb zone (was Settings-only / top label, Excel saw neither
    /// working). Plain text, no capsule/border.
    private var mixRow: some View {
        HStack(spacing: 28) {
            Button {
                player.autoMixOn.toggle()
                if player.autoMixOn { player.refreshAutoMixMeta() }
            } label: {
                Text(player.isCrossfading ? "AutoMix · blending" : player.isAutomixing ? "Automixing" : "AutoMix \(player.autoMixOn ? "on" : "off")")
                    .font(.themis(13, weight: .bold))
                    .foregroundStyle(player.autoMixOn ? .white : Color.white.opacity(0.45))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            Button { player.flowMixOn.toggle() } label: {
                Text("FlowMix \(player.flowMixOn ? "on" : "off")")
                    .font(.themis(13, weight: .bold))
                    .foregroundStyle(player.flowMixOn ? .white : Color.white.opacity(0.45))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
        }
        .frame(maxWidth: .infinity)
        .id(player.settingsVersion)
    }

    private var extraRow: some View {
        HStack(spacing: 10) {
            Button { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { showLyrics.toggle() } } label: {
                WebIcon(name: .lyrics24, size: 24)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Lyrics")
            Spacer()
            // Build 157 (Excel pick B): DJ pill bottom row centre,
            // between lyrics and share. Pill language copied exactly
            // from the DJ screen top-right pill (14 bold, 22/9
            // padding, white 0.8 capsule stroke).
            // Build 163 (Excel): NOT always-on. No pill before any
            // DJ use this session; it appears after the home DJ
            // card has been used and the DJ screen closed, then
            // stays for the session. The two Spacers stay either
            // way, so lyrics/share never move.
            // Build 163 AMENDED (Excel clarification): tap does
            // NOT reopen the DJ screen. It is DJ Switch from
            // inside the player -- switch to the next DJ song
            // and Brian talks again (DJSwitch.perform, the exact
            // DJ-screen Switch behaviour), staying in the player.
            if FeatureFlags.djEnabled && nav.djUsedThisSession {
                Button { DJSwitch.perform() } label: {
                    Text("DJ")
                        .font(.themis(14, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 9)
                        // Bundle191: translucent tinted pill,
                        // slim tinted border -- no white border
                        // on the coloured wash.
                        .background(Capsule().fill(
                            (wash ?? Color.white).opacity(0.18)))
                        .overlay(Capsule().stroke(
                            (wash ?? Color.white).opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("player-dj-button")
                .accessibilityLabel("DJ Switch")
            }
            Spacer()
            // Bundle 188 (Excel build 187): the player share
            // button goes STRAIGHT to the share sheet. It used to
            // open the ... menu, so sharing took a second tap on
            // Share inside it. The ... button in the top bar is
            // the only player route into that menu now. The
            // share preview overlay above renders share.preview
            // over the player, so no menu needs to close first.
            // Bundle189: on the lyrics page this same bottom-row
            // (thumb-zone) share button shares LYRICS instead --
            // tap it, pick up to 6 lines, Continue lands on the
            // full-bleed lyrics poster share sheet with the
            // usual targets. It used to open the song poster
            // even over the lyrics, and ShareCenter.shareLyrics
            // (picker + poster) had no caller at all. Off the
            // lyrics page it is the song share as before.
            Button {
                if let track {
                    if showLyrics { share.shareLyrics(track: track) }
                    else { share.shareArtwork(track: track) }
                }
            } label: {
                WebIcon(name: .share24, size: 24)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .npCircle()
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel(showLyrics ? "Share lyrics" : "Share track")
            .accessibilityIdentifier(showLyrics ? "player-share-lyrics" : "player-share")
        }
        .padding(.top, 8)
    }

    private var upNext: some View { EmptyView() }
}

/// Up next as a system sheet in the Playback-speed sheet's
/// shape (build 104): NavigationStack + List, inline title,
/// Done in the toolbar, medium/large detents, drag indicator.
/// The system presents it in Liquid Glass on iOS 26; nothing
/// here paints its own background, scrim or corner radius --
/// that hand-rolled overlay is what made the old queue read
/// as a flat card instead of a sheet. Now-playing row on top,
/// the whole remaining queue under it: tap to play, swipe to
/// remove, long-press drag to reorder (native List onMove,
/// so no red minus circles and no custom drop delegate).
struct QueueSheet: View {
    @State private var player = Player.shared
    @State private var showEqualiser = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rest = Array(player.queue.dropFirst(player.index + 1))
        return NavigationStack {
            List {
                if let now = player.current {
                    Section {
                        HStack(spacing: 12) {
                            Artwork(url: now.artURL(size: 240), fallbacks: now.artFallbacks, placeholderInitial: now.displayTitle)
                                .frame(width: 44, height: 44)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(now.title)
                                    .font(.themis(15, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text(now.artist)
                                    .font(.themis(13))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            if player.isPlaying {
                                EqBars(color: Theme.accent)
                            } else {
                                WebIcon(name: .pause24, size: 18)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .frame(minHeight: 52)
                        .trackMenu(now)
                        .accessibilityIdentifier("queue-now-playing")
                    } header: {
                        Text("Now playing")
                    }
                }
                Section {
                    if rest.isEmpty {
                        Text("Nothing up next yet.")
                            .font(.themis(15))
                            .foregroundStyle(Theme.dim)
                            .frame(minHeight: 44)
                    }
                    ForEach(Array(rest.enumerated()), id: \.element.id) { restIndex, track in
                        Button {
                            player.skip(to: track)
                        } label: {
                            HStack(spacing: 12) {
                                Artwork(url: track.artURL(size: 240), fallbacks: track.artFallbacks, placeholderInitial: track.displayTitle)
                                    .frame(width: 40, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title)
                                        .font(.themis(15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    Text(track.artist)
                                        .font(.themis(13))
                                        .foregroundStyle(Theme.dim)
                                        .lineLimit(1)
                                }
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                WebIcon(name: .reorder_three_outline, size: 18)
                                    .foregroundStyle(Theme.dim)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("queue-row")
                        // NO .trackMenu here: its contextMenu claims
                        // the long press, which is exactly the gesture
                        // List onMove needs to start a reorder drag --
                        // press-and-hold opened the menu (or did
                        // nothing) instead of lifting the row. The
                        // menu stays on the Now playing row above;
                        // up-next rows keep tap-to-play + swipe-remove.
                        // Swipe left to remove, the way Spotify
                        // does it -- no red minus circles.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                player.removeFromQueue(at: IndexSet([restIndex + player.index + 1]))
                            } label: {
                                Label {
                                    Text("Remove")
                                } icon: {
                                    WebIcon(name: .trash, size: 16)
                                }
                            }
                        }
                    }
                    // Native List reorder: long-press a row and
                    // drag it. source / destination are indices
                    // into `rest` (Up Next); the queue holds the
                    // current track first, so shift by
                    // player.index + 1. moveQueue removes then
                    // inserts, matching onMove's destination.
                    .onMove { source, destination in
                        let from = IndexSet(source.map { $0 + player.index + 1 })
                        let to = destination + player.index + 1
                        player.moveQueue(from: from, to: to)
                    }
                } header: {
                    HStack {
                        Text(rest.isEmpty ? "Up next" : "Up next · \(rest.count)")
                        Spacer()
                        if rest.count > 1 {
                            // Bundle198 queue reshuffle (Up Next
                            // only; picks stay first).
                            Button("Reshuffle") {
                                Haptics.light()
                                player.reshuffleUpcoming()
                            }
                            .font(.themis(13, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .accessibilityIdentifier("queue-reshuffle")
                        }
                        if !rest.isEmpty {
                            Button("Clear") { player.clearQueue() }
                                .font(.themis(13, weight: .bold))
                                .foregroundStyle(Theme.dim)
                                .accessibilityIdentifier("queue-clear")
                        }
                    }
                }
                // Bundle198: sleep timer + sound where the
                // listener already is (Settings keeps the full
                // rows; EQ/normalise existed only there).
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            sleepChip("Off", on: player.sleepUntil == nil && !player.sleepAtTrackEnd) {
                                player.cancelSleep()
                            }
                            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                                sleepChip("\(minutes)m", on: isSleeping(minutes)) {
                                    player.sleep(minutes: minutes)
                                }
                            }
                            sleepChip("End of track", on: player.sleepAtTrackEnd) {
                                player.sleepAtEndOfTrack()
                            }
                        }
                    }
                    if let remaining = player.sleepRemaining {
                        Text("Pausing in \(TrackRow.clock(remaining))")
                            .font(.themis(13))
                            .foregroundStyle(Theme.dim)
                    }
                } header: {
                    Text("Sleep timer")
                }
                Section {
                    Button { showEqualiser = true } label: {
                        HStack {
                            Text("Equaliser")
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text("Presets and five bands")
                                .font(.themis(13))
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    Toggle("Normalise volume", isOn: Binding(
                        get: { player.normaliseOn },
                        set: { player.normaliseOn = $0 }))
                    Toggle("Private session", isOn: Binding(
                        get: { PrivateSession.shared.isOn },
                        set: { PrivateSession.shared.isOn = $0 }))
                } header: {
                    Text("Sound & privacy")
                } footer: {
                    Text("Private session: plays don't count toward your taste, history or profile.")
                }
            }
            .sheet(isPresented: $showEqualiser) { EqualiserView() }
            .navigationTitle("Up next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("queue-done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("queue-sheet")
        // Bundle 182: opening Up next with <=3 rows kicks the
        // horizon refill, so "Nothing up next yet." is a
        // loading moment, not the final state. Append-only;
        // rows appear in place when the fetch lands.
        .onAppear { player.ensureQueueHorizon(reason: "queue-sheet") }
    }

    private func isSleeping(_ minutes: Int) -> Bool {
        guard let until = player.sleepUntil else { return false }
        return abs(until.timeIntervalSinceNow - Double(minutes * 60)) < 90
    }

    private func sleepChip(_ title: String, on: Bool,
                           action: @escaping () -> Void) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            Text(title)
                .font(.themis(13, weight: .semibold))
                .foregroundStyle(on ? Theme.bg : Theme.text)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(on ? Theme.accent : Theme.surface, in: Capsule())
        }
        .buttonStyle(PlainHit())
    }
}

/// Web .np-icon: 40px control circle. The disc comes from the shared
/// controlGlass (Theme.swift) -- one treatment for every glass icon,
/// readable on light and dark art in both Glass states. No clipShape:
/// the fill and the glass effect are already constrained to the Circle,
/// and clipping a glassEffect view flattens its edge refraction.
private extension View {
    func npCircle() -> some View {
        // (1.17do) The old branch split (liquidGlass when ON,
        // translucent black when OFF) is what left the ON discs
        // near-white and unreadable on light art.
        self
            .controlGlass(Circle())
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}

/// Lyrics inside the player, like the web's np-lyrics: timed lines from
/// /lyrics (startMs/endMs), the line playing now highlighted and kept in
/// view, instead of a separate popup sheet.
struct LyricsPanel: View {
    let track: Track?
    /// Bundle191: artwork wash colour; nil = black ground.
    var wash: Color? = nil
    @State private var player = Player.shared
    @State private var lines: [(start: Double, text: String, words: [(text: String, start: Double, end: Double)]?, translation: String?, meaning: String?, confidence: String?)] = []
    /// Bundle198 meanings quality footer (server-reported model/quality, nil = hidden).
    @State private var meaningsQualityLine: String?
    @State private var plain: String? = nil
    @State private var loading = true
    /// The language a translation is loading into right now, if any.
    /// Set the moment the language changes (before the fetch even
    /// starts) so the panel acknowledges the tap instantly; the old
    /// lyrics stay visible underneath until the new ones land. Without
    /// this the silent reload showed nothing for the ~3s a cold Groq
    /// translation takes, which read as "the tap does nothing".
    @State private var translatingLanguage: String? = nil
    /// Monotonic load id: a load that finishes after a newer one
    /// started is stale and must not overwrite the newer result (a
    /// cached language answers in ~6ms, a cold one in ~3s, so two fast
    /// taps would otherwise end on the slower, wrong language).
    @State private var loadToken = 0
    /// Translation (English) and line meanings are Groq-generated,
    /// fetched on demand and cached per song on the server. The
    /// switches live in the Now Playing three-dot (...) menu now, not
    /// on the panel -- this just reads the shared state.
    @State private var lyricsSettings = LyricsSettings.shared
    @State private var expandedMeaning: Int? = nil
    /// The "hold a line to see what it means" hint shows until the
    /// user expands a meaning once, then never again. Tap is seek
    /// (play from that line), so meanings moved to long-press.
    private static let meaningHintKey = "themis.meaningHintSeen"
    @State private var meaningHintSeen = UserDefaults.standard.bool(forKey: LyricsPanel.meaningHintKey)
    /// The "Tap a line to play from there" hint shows until the
    /// user taps a line once, then never again.
    private static let seekHintKey = "themis.lyricSeekHintSeen"
    @State private var seekHintSeen = UserDefaults.standard.bool(forKey: LyricsPanel.seekHintKey)
    /// Meanings were requested but none came back (fetch failed or
    /// Groq returned none): show a retry instead of a dead tap.
    @State private var meaningsFailed = false
    /// A silent meanings reload is in flight (toggle-on / retry).
    @State private var meaningsLoading = false
    /// Bumped when a reload publishes lines, so the panel scrolls
    /// back to the line playing now instead of leaving the user
    /// at earlier lyrics after a Meanings/Translate toggle.
    @State private var reloadGeneration = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if loading {
                        WavyLoader().padding(.top, 120).centeredLoader()
                    } else if lines.isEmpty {
                        Text(plain ?? "No lyrics for this one")
                            .font(.themis(16))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            let active = player.position >= line.start
                                && (i + 1 >= lines.count || player.position < lines[i + 1].start)
                            // Karaoke: when the server has REAL word timing
                            // (enhanced LRC), highlight word by word from it.
                            // When it does not -- most tracks -- highlight
                            // the WHOLE LINE, which is accurate. The old
                            // proportional word split guessed timing by word
                            // length and drifted from the voice, so it is
                            // gone: no fake word timing.
                            // Apple Music style: the line being sung is
                            // large, bold and white; the rest are smaller
                            // and dim. The flip is a spring (scale +
                            // opacity + a slight rise), not a snap.
                            // Translating: the translated line IS the
                            // main line (large, bold when active) and
                            // the original drops to a small plain line
                            // under it -- the user reads the translation
                            // first and still sees what was sung.
                            // Karaoke word highlighting only runs on the
                            // main line when NOT translating: the
                            // translation has no word timing.
                            let translating = lyricsSettings.translateOn
                                && (line.translation ?? "").isEmpty == false
                            VStack(alignment: .leading, spacing: 4) {
                                if translating, let tr = line.translation {
                                    Text(tr)
                                        .font(.themis(active ? 24 : 18, weight: active ? .bold : .regular))
                                        .foregroundStyle(active ? Theme.text : Theme.faint)
                                    Text(line.text)
                                        .font(.themis(15))
                                        .foregroundStyle(Theme.faint)
                                } else if let words = line.words, !words.isEmpty {
                                    Text(karaokeRealText(words: words, active: active))
                                        .font(.themis(active ? 24 : 18, weight: active ? .bold : .regular))
                                } else {
                                    Text(line.text)
                                        .font(.themis(active ? 24 : 18, weight: active ? .bold : .regular))
                                        .foregroundStyle(active ? Theme.text : Theme.faint)
                                }
                                if lyricsSettings.meaningsOn, let meaning = line.meaning, expandedMeaning == i {
                                    HStack(spacing: 6) {
                                        Text("Meaning")
                                            .font(.themis(11, weight: .bold))
                                            .foregroundStyle(Theme.dim.opacity(0.7))
                                            .textCase(.uppercase)
                                        // Bundle198: per-line confidence,
                                        // only when the server sends it.
                                        if let confidence = line.confidence {
                                            Text(confidence)
                                                .font(.themis(11, weight: .medium))
                                                .foregroundStyle(Theme.dim.opacity(0.7))
                                        }
                                    }
                                    Text(meaning)
                                        .font(.themis(14))
                                        .foregroundStyle(Theme.dim)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .topTrailing) {
                                // A line with a meaning says so: a small
                                // info mark until it is expanded.
                                if lyricsSettings.meaningsOn, line.meaning != nil, expandedMeaning != i {
                                    Image(systemName: "info.circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.dim.opacity(0.7))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                        .accessibilityLabel("Show meaning for this line")
                                        .accessibilityIdentifier("lyric_meaning_\(i)")
                                        .highPriorityGesture(TapGesture().onEnded {
                                            expandedMeaning = i
                                            if !meaningHintSeen {
                                                meaningHintSeen = true
                                                UserDefaults.standard.set(true, forKey: Self.meaningHintKey)
                                            }
                                        })
                                }
                            }
                            .scaleEffect(active ? 1.0 : 0.97, anchor: .leading)
                            .opacity(1.0) // bundle 182: faint #8A8A8A carries inactive, no second dim
                            .offset(y: active ? 0 : 2)
                            .animation(.spring(response: 0.5, dampingFraction: 0.85), value: active)
                            .id(i)
                            .onChange(of: active) { _, now in
                                if now {
                                    withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                                        proxy.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.68))
                                    }
                                }
                            }
                            // Tap a synced line: jump the song to that
                            // line and play from there (Excel ask,
                            // Apple Music behaviour). Explicit play:
                            // seek first, then resume if paused --
                            // resume() also stops any preview so the
                            // tapped line is the only thing sounding.
                            .contentShape(Rectangle())
                            .accessibilityAddTraits(.isButton)
                            .accessibilityLabel("Play from this line: \(line.text)")
                            .accessibilityIdentifier("lyric_line_\(i)")
                            // Exclusive gestures: hold = meaning,
                            // tap = seek. With separate onTapGesture
                            // + onLongPressGesture, releasing a hold
                            // ALSO fired the tap, seeking back to
                            // that line -- "tap meaning and it goes
                            // back to the previous lyrics".
                            .gesture(
                                LongPressGesture(minimumDuration: 0.45)
                                    .onEnded { _ in
                                        if line.meaning != nil {
                                            if expandedMeaning == i {
                                                expandedMeaning = nil
                                            } else {
                                                expandedMeaning = i
                                                if !meaningHintSeen {
                                                    meaningHintSeen = true
                                                    UserDefaults.standard.set(true, forKey: Self.meaningHintKey)
                                                }
                                            }
                                        }
                                    }
                                    .exclusively(before: TapGesture().onEnded {
                                        if !seekHintSeen {
                                            seekHintSeen = true
                                            UserDefaults.standard.set(true, forKey: Self.seekHintKey)
                                        }
                                        player.seek(line.start)
                                        if !player.isPlaying { player.resume() }
                                    })
                            )
                        }
                    }
                    if !lines.isEmpty, !seekHintSeen
                        || (lyricsSettings.meaningsOn
                            && lines.contains(where: { $0.meaning != nil })
                            && !meaningHintSeen) {
                        Text(!seekHintSeen
                             ? (lyricsSettings.meaningsOn && lines.contains(where: { $0.meaning != nil })
                                ? "Tap a line to play from there · hold a line for its meaning"
                                : "Tap a line to play from there")
                             : "Hold a line to see what it means")
                            .font(.themis(13))
                            .foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    if lyricsSettings.meaningsOn, meaningsFailed, !lines.isEmpty {
                        Button {
                            Task { await load(silent: true) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.circle")
                                Text("Meanings didn't load — tap to retry")
                            }
                            .font(.themis(13))
                            .foregroundStyle(Theme.dim)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                    }
                    if lines.contains(where: { $0.translation != nil || $0.meaning != nil }) {
                        // Bundle198: server-reported meanings
                        // model/quality, shown only when sent.
                        if let meaningsQualityLine {
                            Text(meaningsQualityLine)
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim.opacity(0.7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                                .accessibilityIdentifier("lyrics-meanings-quality")
                        }
                        Text("Translations & meanings are AI-generated and may be wrong.")
                            .font(.themis(12))
                            .foregroundStyle(Theme.dim.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                }
                .padding(.vertical, 20)
            }
            .onChange(of: reloadGeneration) { _, _ in
                if let i = lines.lastIndex(where: { $0.start <= player.position }) {
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                        proxy.scrollTo(i, anchor: UnitPoint(x: 0.5, y: 0.68))
                    }
                }
            }
            }
        }
        // Bundle191: Translate + Meaning both visible, low in
        // the thumb zone (were buried in the ... menu). Coloured
        // wash: translucent tinted pill, slim tinted border, no
        // white border. Black ground: plain text, no pill/border.
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                lyricsPill("Translate", icon: "character.bubble", on: lyricsSettings.translateOn) {
                    lyricsSettings.translateOn.toggle()
                }
                lyricsPill("Meaning", icon: "text.book.closed", on: lyricsSettings.meaningsOn) {
                    lyricsSettings.meaningsOn.toggle()
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 2)
        }
        .overlay(alignment: .topLeading) {
            // Loading overlays the scroll instead of sitting inside
            // it: inserting/removing a row at the top shifted every
            // line and read as jumping back to earlier lyrics.
            if translatingLanguage != nil || meaningsLoading {
                HStack(spacing: 8) {
                    WavyLoader().controlSize(.small)
                    Text(translatingLanguage.map { "Translating to \($0)\u{2026}" } ?? "Loading meanings\u{2026}")
                        .font(.themis(13))
                        .foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                // Bundle 185 glass audit: floating over lyrics,
                // so barGlass; was bg 0.85 in both modes.
                .barGlass(Capsule())
                .padding(8)
            }
        }
        .task(id: track?.id) { await load() }
        .onChange(of: lyricsSettings.translateOn) { _, _ in
            if lyricsSettings.translateOn { translatingLanguage = lyricsSettings.translateLanguage }
            Task { await load(silent: true) }
        }
        .onChange(of: lyricsSettings.translateLanguage) { _, _ in
            if lyricsSettings.translateOn { translatingLanguage = lyricsSettings.translateLanguage }
            Task { await load(silent: true) }
        }
        .onChange(of: lyricsSettings.meaningsOn) { _, _ in Task { await load(silent: true) } }
    }

    private func lyricsPill(_ title: String, icon: String, on: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.themis(11, weight: .bold))
            }
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.65))
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
                .background {
                    if let wash {
                        Capsule().fill(wash.opacity(on ? 0.38 : 0.18))
                    }
                }
                .overlay {
                    if let wash {
                        Capsule().stroke(wash.opacity(0.45), lineWidth: 1)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("lyrics-\(title.lowercased())-pill")
        .accessibilityLabel("\(title) \(on ? "on" : "off")")
    }

    /// Build one AttributedString for a lyric line from REAL word
    /// timing (enhanced LRC from the server). The word being sung now
    /// is bold white; sung words are dimmed; upcoming words mid-grey.
    /// A single Text wraps naturally so the lyrics read straight,
    /// line by line.
    private func karaokeRealText(words: [(text: String, start: Double, end: Double)], active: Bool) -> AttributedString {
        var result = AttributedString()
        for (i, w) in words.enumerated() {
            var part = AttributedString(w.text + (i + 1 == words.count ? "" : " "))
            let isCurrent = player.position >= w.start && player.position < w.end
            let isSung = player.position >= w.end
            if isCurrent {
                part.foregroundColor = Theme.text
                part.font = .themis(active ? 24 : 18, weight: .bold)
            } else if isSung {
                part.foregroundColor = Theme.faint
                part.font = .themis(active ? 24 : 18, weight: active ? .bold : .regular)
            } else {
                part.foregroundColor = Theme.faint
                part.font = .themis(active ? 24 : 18, weight: active ? .bold : .regular)
            }
            result.append(part)
        }
        return result
    }

    private func load(silent: Bool = false, allowPlainFallback: Bool = true) async {
        loadToken += 1
        let token = loadToken
        // Bundle197: peek the cache BEFORE the spinner. A cached
        // payload (exact variant, else plain fallback) renders
        // instantly with no loading state at all.
        let peekTranslate = lyricsSettings.translateOn ? lyricsSettings.translateLanguage : nil
        let peekMeanings = lyricsSettings.meaningsOn
        let peek = track.flatMap {
            LyricsAvailability.shared.cachedPayload(
                for: $0, translate: peekTranslate, meanings: peekMeanings)
        }
        if !silent { loading = peek == nil }
        if silent, lyricsSettings.meaningsOn, peek == nil { meaningsLoading = true; meaningsFailed = false }
        defer {
            if !silent { loading = false }
            if token == loadToken { translatingLanguage = nil; meaningsLoading = false }
        }
        // Clear the previous song's words first: without this a failed or
        // empty fetch for the new track left the old lyrics on screen,
        // which is exactly the stuck-lyrics bug (only visible when the
        // lyrics page stays open across a track change).
        if !silent {
            lines = []
            plain = nil
            meaningsQualityLine = nil
            expandedMeaning = nil
            meaningsFailed = false
        }
        guard let track, let vid = track.videoId else { plain = "No lyrics for this one"; return }
        // The web sends title + artist + duration with every lyrics request:
        // video_id alone makes the server answer empty for every song.
        // The plain text lives under "plain", not "lyrics" or "text".
        // (1.17dn) Meanings fetch, with one automatic retry. A cold
        // Groq explain is slow and can 429 / time out; the old code
        // swallowed the failure and left meaning-less lines with no
        // feedback, so tapping a line did nothing and read as broken.
        // Two attempts, then the panel says so and offers a retry.
        // Reopening the panel re-fetched every time, so the user
        // waited again on every open. Check the session payload cache
        // first: the early fetch in loadCurrent (and any earlier open)
        // already warmed it, so a reopen is instant with no network.
        // A miss falls through to the fetch loop below, which stores
        // its result for the next open.
        let translate = peekTranslate
        let meanings = peekMeanings
        // Exact hit: use it. Plain fallback: show the words now,
        // fetch the enriched variant silently after applying.
        var payload: LyricsPayload? = peek?.payload
        let needsEnrichment = peek != nil && peek?.exact == false
            && allowPlainFallback && (translate != nil || meanings)
        if !allowPlainFallback {
            payload = LyricsAvailability.shared.payload(
                for: track, translate: translate, meanings: meanings)
        }
        if payload == nil {
            for attempt in 0..<2 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 1_500_000_000) }
                guard token == loadToken else { return }
                do {
                    payload = try await API.shared.lyrics(
                        videoId: vid, title: track.title, artist: track.artist,
                        durationMs: track.durationMs ?? 0,
                        translate: translate,
                        meanings: meanings)
                    break
                } catch {
                    continue
                }
            }
            // Enrichment must never hide the lyrics themselves
            // (2026-12-23: Groq 429/SSL failures on meanings=1 left
            // the panel empty with base lyrics cached server-side).
            // One plain fetch: words now, meanings retry row after.
            if payload == nil, translate != nil || meanings {
                payload = try? await API.shared.lyrics(
                    videoId: vid, title: track.title, artist: track.artist,
                    durationMs: track.durationMs ?? 0,
                    translate: nil, meanings: false)
            }
        }
        // A newer load started while this one was in flight: its
        // result wins, this one is stale -- see loadToken above.
        guard token == loadToken else { return }
        if let payload {
            // Cache the payload so reopening the panel is instant.
            // A plain-fallback payload must not be stored under
            // the enriched key; the silent reload stores the real
            // enriched payload when it lands.
            if !needsEnrichment {
                LyricsAvailability.shared.store(
                    payload: payload, track: track, translate: translate, meanings: meanings)
            }
            // Publish whether this track has lyrics, so the three-dot
            // menu knows without fetching again. Only on a successful
            // fetch -- a failed fetch must not record "no lyrics".
            LyricsAvailability.shared.record(
                videoId: vid,
                hasLyrics: payload.available && (!payload.lines.isEmpty || !(payload.plain ?? "").isEmpty))
            meaningsQualityLine = payload.meaningsQualityLine
            if payload.available, !payload.lines.isEmpty {
                plain = nil
                // Bundle195 sync: LRC timed to original recording;
                // a shorter cover (Hello 2:46) highlighted lines
                // minutes early. Scale timestamps to track length
                // when they overrun it.
                let lastStart = payload.lines.map { $0.startMs / 1000 }.max() ?? 0
                let trackDur = Double(track.durationMs ?? 0) / 1000
                let scale = (trackDur > 30 && lastStart > trackDur) ? trackDur / lastStart : 1.0
                lines = payload.lines
                    .filter { !$0.text.isEmpty }
                    .map { (start: $0.startMs / 1000 * scale, text: $0.text,
                            words: $0.words?.map { (text: $0.text, start: $0.startMs / 1000 * scale, end: $0.endMs / 1000 * scale) },
                            translation: $0.translation, meaning: $0.meaning,
                                confidence: $0.meaningConfidenceLabel) }
                    .sorted { $0.start < $1.start }
                reloadGeneration += 1
            } else if let text = payload.plain, !text.isEmpty {
                // Plain-only payload: clear timed lines so a silent
                // reload never leaves the previous lyrics on screen.
                lines = []
                expandedMeaning = nil
                plain = text
            } else if !silent {
                lines = []
                expandedMeaning = nil
                plain = payload.label
            }
            // Meanings were requested and there are timed lines, but
            // none of them has one: the enrichment failed. Say so
            // (retry row below) instead of leaving lines with no info
            // mark and a dead tap.
            meaningsFailed = lyricsSettings.meaningsOn && !lines.isEmpty
                && !lines.contains(where: { $0.meaning != nil })
        } else if lyricsSettings.meaningsOn {
            // Both attempts failed: keep the old lines (if any) but
            // say the meanings did not load, with a tap to retry.
            meaningsFailed = true
        }
        if lines.isEmpty, (plain ?? "").isEmpty { plain = payload?.label ?? "No lyrics for this one" }
        // Words are on screen from the plain cache; meanings /
        // translation refresh silently behind them, no spinner.
        if needsEnrichment, token == loadToken {
            Task { await load(silent: true, allowPlainFallback: false) }
        }
    }
}

/// The mod's audio visualizer: a row of bars driven by the live bass /
/// mid / treble levels, glowing in the accent colour. Shown only while
/// the setting is on and a track is playing.
private struct VisualizerView: View {
    let color: Color
    @ObservedObject private var visualizer = AudioVisualizer.shared

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<28, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color.opacity(0.55))
                        .frame(width: max(2, (geo.size.width - 27 * 3) / 28),
                               height: barHeight(i, maxHeight: geo.size.height * 0.5))
                        .shadow(color: color.opacity(0.35), radius: 6, x: 0, y: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 8)
            .opacity(0.9)
        }
    }

    private func barHeight(_ i: Int, maxHeight: CGFloat) -> CGFloat {
        // Each bar follows one band (bass / mid / treble in turn) with
        // a fixed per-bar weight, so the row reads as a spectrum.
        let band = visualizer.bands[i % 3]
        let weight = Float(0.45 + 0.55 * abs(sin(Double(i) * 1.7)))
        let h = CGFloat(max(0.06, band * weight + visualizer.level * 0.12)) * maxHeight
        return max(4, h)
    }
}

/// Full-screen artwork: the cover edge to edge on black. Tap anywhere
/// or the X to close. This is what tapping the cover in Now Playing
/// opens; the lyrics button in the bottom row still toggles lyrics.

/// Applies the mini-player -> full-player artwork morph when a namespace
/// was given; a no-op for the pushed-page player, which has no mini
/// player to morph from.
private extension View {
    @ViewBuilder
    func playerArtMorph(namespace: Namespace.ID?) -> some View {
        if let namespace {
            self.matchedGeometryEffect(id: "playerArt", in: namespace)
        } else {
            self
        }
    }
}
