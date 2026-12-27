import SwiftUI
import Observation
import UIKit

// MARK: - Circle models (server contract, see bundle178 README)
//
// Room state lives server-side in Redis; each phone resolves
// its own stream, the server only syncs state. `startedAtMs`
// is the epoch-ms moment `positionMs` was true, so a guest
// computes the live position as
//   positionMs + (playing ? now - startedAtMs : 0).

struct CircleMember: Decodable, Identifiable, Hashable {
    let username: String
    let displayName: String?
    var id: String { username }
    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return username
    }
    enum CodingKeys: String, CodingKey {
        case username
        case displayName = "display_name"
    }
}

struct CircleSuggestion: Decodable, Identifiable {
    let id: String
    let fromUsername: String
    let fromName: String?
    let track: Track
    var fromLabel: String {
        if let fromName, !fromName.isEmpty { return fromName }
        return fromUsername
    }
    enum CodingKeys: String, CodingKey {
        case id, track
        case fromUsername = "from_username"
        case fromName = "from_name"
    }
}

struct CircleRoom: Decodable {
    let code: String
    let host: String
    let members: [CircleMember]
    let track: Track?
    let queue: [Track]
    let queueIndex: Int
    let positionMs: Int
    let startedAtMs: Double
    let playing: Bool
    let suggestions: [CircleSuggestion]
    let ended: Bool

    enum CodingKeys: String, CodingKey {
        case code, host, members, track, queue, playing, suggestions, ended
        case queueIndex = "queue_index"
        case positionMs = "position_ms"
        case startedAtMs = "started_at_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        host = try c.decode(String.self, forKey: .host)
        members = try c.decodeIfPresent([CircleMember].self, forKey: .members) ?? []
        track = try c.decodeIfPresent(Track.self, forKey: .track)
        queue = try c.decodeIfPresent([Track].self, forKey: .queue) ?? []
        queueIndex = try c.decodeIfPresent(Int.self, forKey: .queueIndex) ?? 0
        positionMs = try c.decodeIfPresent(Int.self, forKey: .positionMs) ?? 0
        startedAtMs = try c.decodeIfPresent(Double.self, forKey: .startedAtMs) ?? 0
        playing = try c.decodeIfPresent(Bool.self, forKey: .playing) ?? false
        suggestions = try c.decodeIfPresent([CircleSuggestion].self, forKey: .suggestions) ?? []
        ended = try c.decodeIfPresent(Bool.self, forKey: .ended) ?? false
    }

    /// Live position in seconds, extrapolated from the stamp.
    var livePositionSeconds: Double {
        var ms = Double(positionMs)
        if playing, startedAtMs > 0 {
            ms += Date().timeIntervalSince1970 * 1000 - startedAtMs
        }
        return max(0, ms / 1000)
    }

    var shareURL: URL? {
        URL(string: "https://playthemis.xyz/c/\(code)")
    }
}

// MARK: - Circle store: SSE in, host state out, drift correction

/// Owns the one Circle this phone is in (host or guest).
/// Guests follow the host over SSE (`GET /circle/stream?code=`,
/// `event: state` / `event: ended`, JSON `data:` lines) and
/// correct drift only past 2.5s, with a seek cooldown so a
/// slow resolve can never seek-loop. The host posts state on
/// every transport change plus a 5s heartbeat (which is also
/// what keeps the room alive against the 30min silence death).
@MainActor
@Observable
final class CircleStore {
    static let shared = CircleStore()

    private(set) var room: CircleRoom?
    private(set) var connecting = false
    private(set) var reconnecting = false
    /// Honest guest state: this phone could not resolve the
    /// room's track. Never fake sync over silence.
    private(set) var resolveFailed = false
    var error: String?

    var isHost: Bool {
        guard let room else { return false }
        return room.host == Session.shared.userId
    }
    var memberCount: Int { room?.members.count ?? 0 }

    private var eventsTask: Task<Void, Never>?
    private var hostTask: Task<Void, Never>?
    private var lastSeekAt = Date.distantPast
    private var lastPostedTrackId: String?
    private var lastPostedPlaying: Bool?
    private var lastPostedAt = Date.distantPast
    private var lastPostedPosition: Double = 0

    private init() {}

    // MARK: Join / create / leave

    func create() async {
        guard room == nil, !connecting else { return }
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            let created = try await API.shared.circleCreate()
            adopt(created)
            // Seed the room with whatever is already playing so
            // guests land mid-track instead of on an empty room.
            await postHostState(force: true)
        } catch {
            self.error = Self.circleErrorText(
                error, fallback: "Could not start a Circle. Try again.")
        }
    }

    /// Honest failure text (2026-12-26: a server 422 hid behind a
    /// generic "Try again" and nobody could tell why). Rate limit
    /// says wait, sign-in says sign in, server detail is shown.
    static func circleErrorText(_ error: Error, fallback: String) -> String {
        guard let api = error as? APIError else { return fallback }
        switch api {
        case .unauthorized:
            return "Sign in again, then start your Circle."
        case .message(let text, let code):
            if code == 429 {
                return "You have started a lot of Circles. Wait a bit, then try again."
            }
            return text.isEmpty ? fallback : text
        case .status(let code):
            if code == 429 {
                return "You have started a lot of Circles. Wait a bit, then try again."
            }
            return "\(fallback) (server \(code))"
        case .transport(let text), .decoding(let text):
            return text.isEmpty ? fallback : text
        }
    }

    func join(code rawCode: String) async {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        // Bundle191: codes are 6 now (4-letter legacy rooms
        // still join); label says 6.
        guard room == nil, !connecting, code.count == 6 || code.count == 4 else {
            if code.count != 6 && code.count != 4 {
                error = "Enter the 6-letter code."
            }
            return
        }
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            let joined = try await API.shared.circleJoin(code: code)
            adopt(joined)
            applyGuestState(joined, joining: true)
        } catch {
            if case APIError.message(_, let code) = error, code == 404 {
                self.error = "No Circle with that code, or it ended."
            } else {
                self.error = Self.circleErrorText(
                    error,
                    fallback: "Could not join that Circle. Check the code.")
            }
        }
    }

    /// Guest leave: disconnect, current track keeps playing
    /// locally as a normal queue. Host leave ends the room
    /// for everyone (no host transfer in v1).
    func leave() async {
        guard let room else { return }
        let wasHost = isHost
        disconnect()
        self.room = nil
        Player.shared.circleGuestMode = false
        resolveFailed = false
        try? await API.shared.circleLeave(code: room.code)
        ToastCenter.shared.show(wasHost ? "Circle ended" : "Left the Circle")
    }

    private func adopt(_ room: CircleRoom) {
        self.room = room
        Player.shared.circleGuestMode = !isHost
        resolveFailed = false
        startEvents(code: room.code)
        if isHost { startHostSync() }
    }

    private func disconnect() {
        eventsTask?.cancel(); eventsTask = nil
        hostTask?.cancel(); hostTask = nil
        reconnecting = false
    }

    private func roomEnded() {
        disconnect()
        room = nil
        Player.shared.circleGuestMode = false
        resolveFailed = false
        // The current track keeps playing locally; only the
        // sync stops. Say so plainly.
        ToastCenter.shared.show("Circle ended")
    }

    // MARK: Guest suggest / host approve

    func suggest(_ track: Track) async {
        guard let room, !isHost else { return }
        do {
            try await API.shared.circleSuggest(code: room.code, track: track)
            ToastCenter.shared.show("Suggested to the host")
        } catch {
            ToastCenter.shared.show("Could not suggest that song.")
        }
    }

    func decide(_ suggestion: CircleSuggestion, approve: Bool) async {
        guard let room, isHost else { return }
        do {
            let updated = try await API.shared.circleApprove(
                code: room.code, suggestionId: suggestion.id, approve: approve)
            self.room = updated
            if approve {
                // Approved songs join the host queue right after
                // the current track; the next host state post
                // carries the new queue to every guest.
                Player.shared.playNextCircleSuggestion(suggestion.track)
                await postHostState(force: true)
            }
        } catch {
            ToastCenter.shared.show("Could not update that suggestion.")
        }
    }

    // MARK: Host transport (host-only control, spec section 2)

    func hostToggle() {
        guard isHost else { return }
        Player.shared.toggle()
        Task { await postHostState(force: true) }
    }

    func hostNext() {
        guard isHost else { return }
        Player.shared.next()
        Task { await postHostState(force: true) }
    }

    func hostPrevious() {
        guard isHost else { return }
        Player.shared.previous()
        Task { await postHostState(force: true) }
    }

    // MARK: SSE client

    private func startEvents(code: String) {
        eventsTask?.cancel()
        eventsTask = Task { [weak self] in
            var backoff: Double = 2
            while !Task.isCancelled {
                do {
                    try await self?.streamEvents(code: code)
                    backoff = 2
                } catch {
                    // Transport drop: reconnect with backoff.
                    // The room itself is server state; a guest
                    // who reconnects re-syncs from the first
                    // state event, a host keeps posting.
                }
                guard let self, !Task.isCancelled, self.room != nil else { return }
                self.reconnecting = true
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 15)
            }
        }
    }

    private func streamEvents(code: String) async throws {
        // Canonical server SSE route (bundle179 contract fix):
        // GET /circle/stream?code=CODE, not /circle/{code}/events.
        var components = URLComponents(
            url: API.base.appendingPathComponent("circle/stream"),
            resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "code", value: code)]
        var request = URLRequest(
            url: components?.url
                ?? API.base.appendingPathComponent("circle/stream"))
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // Same explicit session cookie API.perform attaches:
        // the jar alone does not send it for every host era.
        if let token = API.sessionToken() {
            request.setValue("themis_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.timeoutInterval = 120
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 || status == 410 {
            roomEnded()
            return
        }
        guard status == 200 else { throw APIError.status(status) }
        reconnecting = false

        var eventName = "state"
        for try await line in bytes.lines {
            if Task.isCancelled { return }
            if line.hasPrefix("event:") {
                eventName = String(line.dropFirst(6))
                    .trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let payload = String(line.dropFirst(5))
                    .trimmingCharacters(in: .whitespaces)
                guard let data = payload.data(using: .utf8) else { continue }
                if eventName == "ended" {
                    roomEnded()
                    return
                }
                if let state = try? JSONDecoder().decode(CircleRoom.self, from: data) {
                    if state.ended {
                        roomEnded()
                        return
                    }
                    room = state
                    if !isHost { applyGuestState(state, joining: false) }
                }
            }
        }
    }

    // MARK: Guest sync: follow track, correct drift past 2.5s

    private func applyGuestState(_ state: CircleRoom, joining: Bool) {
        let player = Player.shared
        guard let track = state.track else { return }
        let target = state.livePositionSeconds

        if player.current?.id != track.id {
            // New track (or join mid-track): resolve on this
            // phone and land at the room position. Queue rows
            // ride along so Up Next matches the host.
            let queue = state.queue.isEmpty ? [track] : state.queue
            let start = queue.firstIndex(where: { $0.id == track.id })
                ?? min(max(0, state.queueIndex), queue.count - 1)
            guard track.isPlayable else {
                resolveFailed = true
                return
            }
            resolveFailed = false
            player.play(queue, startAt: start, startSeconds: target)
            if !state.playing { player.pause() }
            lastSeekAt = Date()
            return
        }

        resolveFailed = false
        if state.playing, !player.isPlaying, !player.isLoading {
            player.resume()
        } else if !state.playing, player.isPlaying {
            player.pause()
        }
        // Drift correction: seek only past 2.5s and at most
        // once per 3s, so buffering can never seek-loop.
        let drift = abs(player.position - target)
        if drift > 2.5, Date().timeIntervalSince(lastSeekAt) > 3,
           !player.isLoading {
            lastSeekAt = Date()
            player.seek(target)
        }
        _ = joining
    }

    // MARK: Host state posting

    private func startHostSync() {
        hostTask?.cancel()
        hostTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.isHost else { return }
                await self.postHostState(force: false)
            }
        }
    }

    private func postHostState(force: Bool) async {
        guard let room, isHost else { return }
        let player = Player.shared
        let now = Date()
        // Expected position if nothing changed since the last
        // post; a jump past 2.5s means the host seeked.
        let elapsed = lastPostedPlaying == true
            ? now.timeIntervalSince(lastPostedAt) : 0
        let expected = lastPostedPosition + elapsed
        let changed = force
            || player.current?.id != lastPostedTrackId
            || player.isPlaying != lastPostedPlaying
            || abs(player.position - expected) > 2.5
            || now.timeIntervalSince(lastPostedAt) >= 5
        guard changed else { return }
        lastPostedTrackId = player.current?.id
        lastPostedPlaying = player.isPlaying
        lastPostedPosition = player.position
        lastPostedAt = now
        try? await API.shared.circlePostState(
            code: room.code,
            track: player.current,
            queue: player.queue,
            queueIndex: player.index,
            positionMs: Int(player.position * 1000),
            playing: player.isPlaying)
    }
}

// MARK: - Circle screen

struct CircleView: View {
    /// Deep-link join code (themis://circle?code= / /c/<code>).
    var initialCode: String = ""
    var onClose: () -> Void
    @State private var store = CircleStore.shared
    @State private var player = Player.shared
    @State private var joinCode = ""
    @State private var suggestQuery = ""
    @State private var suggestResults: [Track] = []
    @State private var searching = false
    @State private var confirmLeave = false
    @State private var codeCopied = false
    @FocusState private var suggestFocused: Bool

    var body: some View {
        // Bundle189: title/close stay top; the empty start/join
        // actions sit in the thumb zone (middle, biased low)
        // instead of stuck under the title with a dead bottom
        // half (Excel Dec 27). In-room content still scrolls.
        VStack(alignment: .leading, spacing: 20) {
            header
                .padding(.horizontal, Theme.margin)
                .padding(.top, 16)
            if let room = store.room {
                // Bundle191: keyboard must not cover the suggest
                // input -- scroll it into view on focus, drag
                // dismisses, Done in the keyboard bar.
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            roomSection(room)
                        }
                        .padding(.horizontal, Theme.margin)
                        .padding(.bottom, 40)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: suggestFocused) { _, focused in
                        if focused {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 350_000_000)
                                withAnimation {
                                    proxy.scrollTo("circle-suggest-field",
                                                   anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Spacer(minLength: 0)
                        startSection
                        Spacer(minLength: 0)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 40)
                    .containerRelativeFrame(.vertical)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .screenBackground()
        // Bundle189: tab + miniplayer stay stationed over this
        // overlay (MainTabs dock zIndex 4 > overlay 3), so the
        // content reserves the dock height at the bottom --
        // 120 with a track (56 tab + 8 gap + 56 mini), 56
        // tab-only. Centered empty actions sit above the dock,
        // still thumb-zone; scroll content clears it at the end.
        .safeAreaInset(edge: .bottom) {
            Color.clear.frame(height: player.hasTrack ? 120 : 56)
        }
        .confirmationDialog(
            store.isHost ? "End this Circle for everyone?" : "Leave this Circle?",
            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(store.isHost ? "End Circle" : "Leave", role: .destructive) {
                Task { await store.leave() }
            }
            Button("Stay", role: .cancel) {}
        }
        .onAppear {
            if joinCode.isEmpty { joinCode = initialCode }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Circle")
                    .font(.themis(28, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.text)
            }
            Spacer()
            Button { onClose() } label: {
                WebIcon(name: .close, size: 16)
                    .foregroundStyle(Theme.text)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.surfaceHi))
                    .contentShape(Circle())
            }
            .buttonStyle(PlainHit())
            .accessibilityLabel("Close Circle")
        }
    }

    // MARK: No room yet: create or join by code

    private var startSection: some View {
        // Centered invite flow, same language as Blend: big
        // title, short explanation, Start pill, join-by-code
        // below as the secondary path (Excel Dec 27).
        VStack(alignment: .center, spacing: 16) {
            Text("Listen together")
                .font(.themis(32, weight: .bold))
                .tracking(-1)
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text("Start a Circle and friends hear the same song at the same time. They can suggest songs \u{2014} you stay in control.")
                .font(.themis(15))
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Button {
                Task { await store.create() }
            } label: {
                Text(store.connecting ? "Starting..." : "Start a Circle")
                    .font(.themis(16, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 36)
                    .frame(height: 52)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(PlainHit())
            .disabled(store.connecting)
            .accessibilityIdentifier("circle-create")
            .padding(.top, 8)

            VStack(alignment: .center, spacing: 8) {
                Text("Join with a code")
                    .font(.themis(13, weight: .medium))
                    .foregroundStyle(Theme.dim)
                HStack(spacing: 10) {
                    TextField("K7M2X9", text: $joinCode)
                        .font(.themis(17, weight: .bold))
                        .tracking(3)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .background(Theme.surface,
                                    in: RoundedRectangle(cornerRadius: Theme.fieldRadius,
                                                         style: .continuous))
                        .accessibilityIdentifier("circle-join-code")
                    Button {
                        Task { await store.join(code: joinCode) }
                    } label: {
                        Text("Join")
                            .font(.themis(15, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 20)
                            .frame(height: 48)
                            .background(Theme.surfaceHi, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(store.connecting)
                    .accessibilityIdentifier("circle-join")
                }
            }
            .padding(.top, 24)

            if let error = store.error {
                Text(error)
                    .font(.themis(13))
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: In a room

    @ViewBuilder
    private func roomSection(_ room: CircleRoom) -> some View {
        // Code + share
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(room.code)
                    .font(.themis(30, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(Theme.text)
                Spacer()
                if let url = room.shareURL {
                    ShareLink(item: "Join my Circle on THEMIS: \(url.absoluteString)\nInvite code: \(room.code)") {
                        HStack(spacing: 6) {
                            WebIcon(name: .share_outline, size: 15)
                            Text("Share")
                                .font(.themis(14, weight: .bold))
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Theme.surfaceHi, in: Capsule())
                    }
                    .accessibilityIdentifier("circle-share")
                }
                Button {
                    UIPasteboard.general.string = room.code
                    codeCopied = true
                    ToastCenter.shared.show("Code copied")
                    Task { try? await Task.sleep(nanoseconds: 2_000_000_000); codeCopied = false }
                } label: {
                    WebIcon(name: codeCopied ? .checkmark : .copy_outline, size: 16)
                        .foregroundStyle(Theme.text)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Theme.surfaceHi))
                        .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Copy Circle code")
            }
            // Members
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(room.members) { member in
                        HStack(spacing: 6) {
                            WebIcon(name: .person, size: 12)
                            Text(member.username == room.host
                                 ? "\(member.label) · host" : member.label)
                                .font(.themis(12, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 12)
                        .frame(height: Theme.chipHeight)
                        .background(Theme.surfaceHi,
                                    in: RoundedRectangle(cornerRadius: Theme.chipRadius,
                                                         style: .continuous))
                    }
                }
            }
            if store.reconnecting {
                Text("Reconnecting...")
                    .font(.themis(12))
                    .foregroundStyle(Theme.dim)
            }
        }

        // Now playing
        if let track = room.track ?? player.current {
            HStack(spacing: 14) {
                Artwork(url: track.artURL(size: 320),
                        fallbacks: track.artFallbacks,
                        placeholderInitial: track.displayTitle,
                        placeholderSize: 28)
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius,
                                                style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.displayTitle)
                        .font(.themis(17, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    Text(track.displayArtist)
                        .font(.themis(14))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                    if store.resolveFailed {
                        Text("Could not load on your phone")
                            .font(.themis(12, weight: .medium))
                            .foregroundStyle(Theme.dim)
                    }
                }
                Spacer()
            }
            .padding(14)
            .background(Theme.surface,
                        in: RoundedRectangle(cornerRadius: Theme.cardRadius,
                                             style: .continuous))
        } else {
            Text("Nothing playing")
                .font(.themis(14))
                .foregroundStyle(Theme.dim)
        }

        // Transport: host only. Guests get suggest + leave.
        if store.isHost {
            HStack(spacing: 28) {
                Spacer()
                Button { store.hostPrevious() } label: {
                    WebIcon(name: .play_back, size: 26)
                        .foregroundStyle(Theme.text)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Previous")
                Button { store.hostToggle() } label: {
                    WebIcon(name: player.showsPauseIcon ? .pause : .play, size: 24)
                        .foregroundStyle(Color.black)
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("circle-host-toggle")
                .accessibilityLabel(player.showsPauseIcon ? "Pause" : "Play")
                Button { store.hostNext() } label: {
                    WebIcon(name: .play_forward, size: 26)
                        .foregroundStyle(Theme.text)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Next")
                Spacer()
            }
        }

        // Suggestions: host approves, guests make them.
        if store.isHost, !room.suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Suggestions")
                    .font(.themis(17, weight: .bold))
                    .foregroundStyle(Theme.text)
                ForEach(room.suggestions) { suggestion in
                    HStack(spacing: 12) {
                        Artwork(url: suggestion.track.artURL(size: 240),
                                fallbacks: suggestion.track.artFallbacks,
                                placeholderInitial: suggestion.track.displayTitle)
                            .frame(width: Theme.rowCover, height: Theme.rowCover)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius,
                                                        style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.track.displayTitle)
                                .font(.themis(15, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text("from \(suggestion.fromLabel)")
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            Task { await store.decide(suggestion, approve: false) }
                        } label: {
                            WebIcon(name: .close, size: 15)
                                .foregroundStyle(Theme.dim)
                                .frame(width: 40, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityLabel("Decline suggestion")
                        Button {
                            Task { await store.decide(suggestion, approve: true) }
                        } label: {
                            WebIcon(name: .checkmark, size: 16)
                                .foregroundStyle(Color.black)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.white))
                                .contentShape(Circle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("circle-approve")
                        .accessibilityLabel("Add to queue")
                    }
                }
            }
        }

        if !store.isHost {
            VStack(alignment: .leading, spacing: 10) {
                Text("Suggest a song")
                    .font(.themis(17, weight: .bold))
                    .foregroundStyle(Theme.text)
                HStack(spacing: 10) {
                    TextField("Search songs", text: $suggestQuery)
                        .focused($suggestFocused)
                        .id("circle-suggest-field")
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("Done") { suggestFocused = false }
                            }
                        }
                        .font(.themis(15))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(Theme.surface,
                                    in: RoundedRectangle(cornerRadius: Theme.fieldRadius,
                                                         style: .continuous))
                        .submitLabel(.search)
                        .onSubmit { Task { await searchSuggestions() } }
                        .accessibilityIdentifier("circle-suggest-search")
                    Button {
                        Task { await searchSuggestions() }
                    } label: {
                        Text(searching ? "..." : "Search")
                            .font(.themis(14, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 16)
                            .frame(height: 46)
                            .background(Theme.surfaceHi, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(searching)
                }
                ForEach(suggestResults) { track in
                    HStack(spacing: 12) {
                        Artwork(url: track.artURL(size: 240),
                                fallbacks: track.artFallbacks,
                                placeholderInitial: track.displayTitle)
                            .frame(width: Theme.rowCover, height: Theme.rowCover)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius,
                                                        style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.displayTitle)
                                .font(.themis(15, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            Text(track.displayArtist)
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            Task { await store.suggest(track) }
                        } label: {
                            Text("Suggest")
                                .font(.themis(13, weight: .bold))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 14)
                                .frame(height: Theme.chipHeight)
                                .background(Theme.surfaceHi,
                                            in: RoundedRectangle(cornerRadius: Theme.chipRadius,
                                                                 style: .continuous))
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier("circle-suggest")
                    }
                }
            }
        }

        // Up next (host queue, mirrored to guests)
        if !room.queue.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Up next")
                    .font(.themis(17, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .padding(.bottom, 4)
                ForEach(Array(room.queue.enumerated()), id: \.offset) { offset, track in
                    HStack(spacing: 12) {
                        Artwork(url: track.artURL(size: 240),
                                fallbacks: track.artFallbacks,
                                placeholderInitial: track.displayTitle)
                            .frame(width: Theme.rowCover, height: Theme.rowCover)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius,
                                                        style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.displayTitle)
                                .font(.themis(15, weight: .medium))
                                .foregroundStyle(offset == room.queueIndex
                                                 ? Theme.accent : Theme.text)
                                .lineLimit(1)
                            Text(track.displayArtist)
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim)
                                .lineLimit(1)
                        }
                        Spacer()
                        if offset == room.queueIndex {
                            WebIcon(name: .musical_notes, size: 14)
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .frame(minHeight: Theme.rowHeight)
                }
            }
        }

        Button(role: .destructive) {
            confirmLeave = true
        } label: {
            Text(store.isHost ? "End Circle" : "Leave Circle")
                .font(.themis(15, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Theme.surface, in: Capsule())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("circle-leave")
    }

    private func searchSuggestions() async {
        let query = suggestQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !searching else { return }
        searching = true
        defer { searching = false }
        let payload = try? await API.shared.search(query, similar: false)
        suggestResults = (payload?.results ?? [])
            .filter { $0.isPlayable }
            .prefix(8)
            .map { $0 }
        if suggestResults.isEmpty {
            ToastCenter.shared.show("No songs found for that.")
        }
    }
}
