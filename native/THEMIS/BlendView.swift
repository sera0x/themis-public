import SwiftUI
import UIKit

// MARK: - Blend models (server contract, see bundle178 README)
//
// One Blend = exactly 50 tracks a day: 25 picked from your
// listening, 25 from your partner's, interleaved. A track
// both sides picked appears once, tagged "both of you", and
// the side that lost the slot backfills -- the total stays
// 50 and the split stays 25/25. The server generates it
// daily (04:30 WAT); the client only renders what it sent,
// including the honest short count when a side has fewer
// than 25 eligible tracks. Match % is the cosine of the two
// taste vectors; nil means either side has under 10 signals
// and the page says "still learning" instead of a fake number.

/// One bad row must never kill the whole Blend list (2026-12-26:
/// every Blend load failed and the screen only said so; a single
/// malformed track/partner would have done the same). Lossy rows
/// decode to nil and are dropped, the rest still render.
private struct LossyBlendRow<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

private extension KeyedDecodingContainer {
    /// Int that also accepts a JSON double (72.0) or numeric string.
    /// decodeIfPresent already returns an optional and try? wraps
    /// it in another, so flatten explicitly -- the double-optional
    /// shorthand form failed CI (build184, BlendView optional).
    func blendInt(forKey key: Key) -> Int? {
        if let v: Int = (try? decodeIfPresent(Int.self, forKey: key)) ?? nil {
            return v
        }
        if let v: Double = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil {
            return Int(v.rounded())
        }
        if let v: String = (try? decodeIfPresent(String.self, forKey: key)) ?? nil {
            return Int(v)
        }
        return nil
    }
    func blendRows<T: Decodable>(forKey key: Key) -> [T] {
        let rows: [LossyBlendRow<T>]? =
            (try? decodeIfPresent([LossyBlendRow<T>].self, forKey: key)) ?? nil
        guard let rows else { return [] }
        return rows.compactMap { $0.value }
    }
}

struct BlendPartner: Decodable, Hashable {
    let username: String
    let displayName: String?
    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return username
    }
    enum CodingKeys: String, CodingKey {
        case username
        case displayName = "display_name"
    }
}

struct BlendSummary: Decodable, Identifiable, Hashable {
    let id: String
    let partner: BlendPartner
    let matchPercent: Int?
    let matchDelta: Int?
    let trackCount: Int
    /// First covers for the Home shelf card, server-sent.
    let coverTracks: [Track]

    enum CodingKeys: String, CodingKey {
        case id, partner
        case matchPercent = "match_percent"
        case matchDelta = "match_delta"
        case trackCount = "track_count"
        case coverTracks = "cover_tracks"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        partner = try c.decode(BlendPartner.self, forKey: .partner)
        matchPercent = c.blendInt(forKey: .matchPercent)
        matchDelta = c.blendInt(forKey: .matchDelta)
        trackCount = c.blendInt(forKey: .trackCount) ?? 0
        coverTracks = c.blendRows(forKey: .coverTracks)
    }

    var matchLine: String {
        guard let matchPercent else { return "taste match still learning" }
        return "\(matchPercent)% taste match"
    }
}

struct BlendTrack: Decodable, Identifiable {
    let track: Track
    /// "you" | "partner" | "both" -- whose listening this
    /// song came from, relative to the signed-in user.
    let source: String
    var id: String { "\(source):\(track.id)" }

    func tag(partnerLabel: String) -> String {
        switch source {
        case "you": return "from you"
        case "both": return "both of you"
        default: return "from \(partnerLabel)"
        }
    }
}

struct BlendDetail: Decodable {
    let id: String
    let partner: BlendPartner
    let matchPercent: Int?
    let matchDelta: Int?
    /// Date this list was generated for, e.g. "2026-12-26".
    let generatedFor: String?
    let tracks: [BlendTrack]

    enum CodingKeys: String, CodingKey {
        case id, partner, tracks
        case matchPercent = "match_percent"
        case matchDelta = "match_delta"
        case generatedFor = "generated_for"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        partner = try c.decode(BlendPartner.self, forKey: .partner)
        matchPercent = c.blendInt(forKey: .matchPercent)
        matchDelta = c.blendInt(forKey: .matchDelta)
        let generated: String? =
            (try? c.decodeIfPresent(String.self, forKey: .generatedFor)) ?? nil
        generatedFor = generated
        tracks = c.blendRows(forKey: .tracks)
    }

    var fromYou: Int { tracks.filter { $0.source == "you" || $0.source == "both" }.count }
    var fromPartner: Int { tracks.filter { $0.source == "partner" || $0.source == "both" }.count }
}

struct BlendPendingInvite: Decodable, Identifiable {
    let code: String
    let fromUsername: String
    let fromName: String?
    var id: String { code }
    var fromLabel: String {
        if let fromName, !fromName.isEmpty { return fromName }
        return fromUsername
    }
    enum CodingKeys: String, CodingKey {
        case code
        case fromUsername = "from_username"
        case fromName = "from_name"
    }
}

struct BlendListPayload: Decodable {
    let blends: [BlendSummary]
    let pending: [BlendPendingInvite]
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blends = c.blendRows(forKey: .blends)
        pending = c.blendRows(forKey: .pending)
    }
    enum CodingKeys: String, CodingKey { case blends, pending }
}

// MARK: - Blend screen
//
// `blendId == nil` is the invite hub (your Blends, pending
// invites, invite link, accept by code). With an id it is
// that Blend's page: match %, the 25 + 25 rows with tags,
// play, leave. Leave deletes the Blend for both people.

struct BlendView: View {
    var blendId: String?
    var onClose: () -> Void
    @State private var player = Player.shared
    @State private var detail: BlendDetail?
    @State private var list: BlendListPayload?
    @State private var inviteURL: URL?
    @State private var acceptCode = ""
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var confirmLeave = false
    @State private var inviteCopied = false
    /// Set after an accept so the new Blend opens in place.
    @State private var openedId: String?

    private var activeId: String? { openedId ?? blendId }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if loading {
                    HStack { Spacer(); WavyLoader(); Spacer() }
                        .padding(.vertical, 40)
                } else if let error {
                    ErrorNote(message: error) { Task { await load() } }
                        .padding(.horizontal, -16)
                } else if let detail {
                    detailSection(detail)
                } else {
                    hubSection
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 16)
            .padding(.bottom, 40)
        }
        .screenBackground()
        .task { await load() }
        .confirmationDialog(
            "Leave this Blend? It deletes for both of you.",
            isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave Blend", role: .destructive) {
                Task { await leave() }
            }
            Button("Stay", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            BlendMark(size: 28)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.map { "You + \($0.partner.label)" } ?? "Blend")
                    .font(.themis(28, weight: .bold))
                    .tracking(-0.8)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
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
            .accessibilityLabel("Close Blend")
        }
    }

    // MARK: One Blend: match %, 50 tagged rows, play, leave

    @ViewBuilder
    private func detailSection(_ detail: BlendDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let match = detail.matchPercent {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(match)%")
                        .font(.themis(44, weight: .bold))
                        .tracking(-1.5)
                        .foregroundStyle(Theme.text)
                    Text("taste match")
                        .font(.themis(15, weight: .medium))
                        .foregroundStyle(Theme.dim)
                    // Delta only when it really moved (spec: >= 2).
                    if let delta = detail.matchDelta, abs(delta) >= 2 {
                        Text(delta > 0 ? "+\(delta) today" : "\(delta) today")
                            .font(.themis(12, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Theme.surfaceHi, in: Capsule())
                    }
                }
            }
            Text("\(detail.tracks.count) songs")
                .font(.themis(13))
                .foregroundStyle(Theme.dim)
        }

        Button {
            let tracks = detail.tracks.map { $0.track }.filter { $0.isPlayable }
            guard !tracks.isEmpty else {
                ToastCenter.shared.show("No songs in this Blend yet.")
                return
            }
            player.play(tracks, startAt: 0)
        } label: {
            HStack(spacing: 8) {
                WebIcon(name: .play, size: 18)
                Text("Play Blend")
                    .font(.themis(16, weight: .bold))
            }
            .foregroundStyle(Color.black)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Color.white, in: Capsule())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("blend-play")

        VStack(alignment: .leading, spacing: 0) {
            ForEach(detail.tracks) { row in
                HStack(spacing: 12) {
                    Artwork(url: row.track.artURL(size: 240),
                            fallbacks: row.track.artFallbacks,
                            placeholderInitial: row.track.displayTitle)
                        .frame(width: Theme.rowCover, height: Theme.rowCover)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.rowCoverRadius,
                                                    style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.track.displayTitle)
                            .font(.themis(16, weight: .medium))
                            .foregroundStyle(player.current?.id == row.track.id
                                             ? Theme.accent : Theme.text)
                            .lineLimit(1)
                        Text(row.track.displayArtist)
                            .font(.themis(14))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(row.tag(partnerLabel: detail.partner.label))
                        .font(.themis(11, weight: .bold))
                        .foregroundStyle(row.source == "both"
                                         ? Color.black : Theme.text)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(row.source == "both"
                                    ? Color.white : Theme.surfaceHi,
                                    in: Capsule())
                        .lineLimit(1)
                }
                .frame(minHeight: Theme.rowHeight)
                .contentShape(Rectangle())
                .onTapGesture {
                    // A Blend row plays the Blend from that song,
                    // like any playlist page.
                    let tracks = detail.tracks.map { $0.track }
                        .filter { $0.isPlayable }
                    if let start = tracks.firstIndex(where: { $0.id == row.track.id }) {
                        player.play(tracks, startAt: start)
                    }
                }
            }
        }

        Button(role: .destructive) {
            confirmLeave = true
        } label: {
            Text("Leave Blend")
                .font(.themis(15, weight: .bold))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Theme.surface, in: Capsule())
        }
        .buttonStyle(PlainHit())
        .disabled(busy)
        .accessibilityIdentifier("blend-leave")
    }

    // MARK: Hub: your Blends, pending, invite, accept

    @ViewBuilder
    private var hubSection: some View {
        if let pending = list?.pending, !pending.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Invites for you")
                    .font(.themis(17, weight: .bold))
                    .foregroundStyle(Theme.text)
                ForEach(pending) { invite in
                    HStack(spacing: 12) {
                        WebIcon(name: .person_add, size: 20)
                            .foregroundStyle(Theme.text)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Theme.surfaceHi))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(invite.fromLabel)
                                .font(.themis(15, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("wants to Blend with you")
                                .font(.themis(12))
                                .foregroundStyle(Theme.dim)
                        }
                        Spacer()
                        Button {
                            Task { await accept(code: invite.code) }
                        } label: {
                            Text("Accept")
                                .font(.themis(13, weight: .bold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(PlainHit())
                        .disabled(busy)
                        .accessibilityIdentifier("blend-accept")
                    }
                }
            }
        }

        if let blends = list?.blends, !blends.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your Blends")
                    .font(.themis(17, weight: .bold))
                    .foregroundStyle(Theme.text)
                ForEach(blends) { blend in
                    Button {
                        openedId = blend.id
                        Task { await load() }
                    } label: {
                        HStack(spacing: 12) {
                            BlendCoverMosaic(tracks: blend.coverTracks, size: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("You + \(blend.partner.label)")
                                    .font(.themis(15, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Text("\(blend.matchLine) · \(blend.trackCount) songs")
                                    .font(.themis(12))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                            }
                            Spacer()
                            WebIcon(name: .chevron_forward, size: 14)
                                .foregroundStyle(Theme.faint)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                }
            }
        }

        VStack(alignment: .leading, spacing: 10) {
            Text("Blend with a friend")
                .font(.themis(17, weight: .bold))
                .foregroundStyle(Theme.text)
            if let inviteURL {
                HStack(spacing: 10) {
                    ShareLink(item: inviteURL) {
                        HStack(spacing: 6) {
                            WebIcon(name: .share_outline, size: 15)
                            Text("Share invite")
                                .font(.themis(14, weight: .bold))
                        }
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 18)
                        .frame(height: 46)
                        .background(Color.white, in: Capsule())
                    }
                    .accessibilityIdentifier("blend-invite-share")
                    Button {
                        UIPasteboard.general.string = inviteURL.absoluteString
                        inviteCopied = true
                        ToastCenter.shared.show("Invite link copied")
                        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); inviteCopied = false }
                    } label: {
                        WebIcon(name: inviteCopied ? .checkmark : .copy_outline, size: 16)
                            .foregroundStyle(Theme.text)
                            .frame(width: 46, height: 46)
                            .background(Circle().fill(Theme.surfaceHi))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityLabel("Copy invite link")
                }
            } else {
                Button {
                    Task { await makeInvite() }
                } label: {
                    Text(busy ? "Making link..." : "Make invite link")
                        .font(.themis(15, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(PlainHit())
                .disabled(busy)
                .accessibilityIdentifier("blend-invite")
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text("Got an invite code?")
                .font(.themis(15, weight: .bold))
                .foregroundStyle(Theme.text)
            HStack(spacing: 10) {
                TextField("Invite code", text: $acceptCode)
                    .font(.themis(15))
                    .autocorrectionDisabled()
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .background(Theme.surface,
                                in: RoundedRectangle(cornerRadius: Theme.fieldRadius,
                                                     style: .continuous))
                    .accessibilityIdentifier("blend-accept-code")
                Button {
                    Task { await accept(code: acceptCode) }
                } label: {
                    Text("Accept")
                        .font(.themis(15, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 20)
                        .frame(height: 50)
                        .background(Theme.surfaceHi, in: Capsule())
                }
                .buttonStyle(PlainHit())
                .disabled(busy || acceptCode.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: Actions

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        do {
            if let activeId {
                detail = try await API.shared.blend(id: activeId)
            } else {
                list = try await API.shared.blends()
            }
        } catch APIError.unauthorized {
            Session.shared.signOut()
        } catch let apiError as APIError {
            // Honest error: keep the server status/detail visible
            // (2026-12-26 every load 422ed behind a generic line,
            // which hid the cause). ErrorNote already offers retry.
            let detail = apiError.errorDescription ?? ""
            self.error = detail.isEmpty
                ? "Could not load your Blends."
                : "Could not load your Blends. \(detail)"
        } catch {
            self.error = "Could not load your Blends. \(error.localizedDescription)"
        }
    }

    private func makeInvite() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let invite = try await API.shared.blendInvite()
            inviteURL = URL(string: ShareLinks.publicURL(invite.url))
            if inviteURL == nil {
                ToastCenter.shared.show("Could not make an invite link.")
            }
        } catch {
            ToastCenter.shared.show("Could not make an invite link.")
        }
    }

    private func accept(code rawCode: String) async {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let created = try await API.shared.blendAccept(code: code)
            openedId = created.id
            ToastCenter.shared.show("Blend created")
            await load()
        } catch {
            ToastCenter.shared.show("Could not accept that invite.")
        }
    }

    private func leave() async {
        guard let detail, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.shared.blendLeave(id: detail.id)
            ToastCenter.shared.show("Blend deleted for both of you")
            onClose()
        } catch {
            ToastCenter.shared.show("Could not leave this Blend.")
        }
    }
}

/// Blend logo, option C "Merging bars" (Excel pick
/// 2026-12-26): white playlist rows + grey rows meeting at
/// a centre dot -- two lists becoming one. Vector shapes,
/// no image asset; readable at 16/24/48. Circle rings are
/// a different mark and stay untouched.
struct BlendMark: View {
    var size: CGFloat = 24
    var left: Color = .white
    var right: Color = Color(red: 0.65, green: 0.65, blue: 0.65)

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let rows: [CGFloat] = [0.22, 0.42, 0.62, 0.82]
            let gaps: [CGFloat] = [0.16, 0.07, 0.07, 0.16]
            let h = max(1.2, s * 0.075)
            for (i, y) in rows.enumerated() {
                let yy = s * y - h / 2
                let gap = s * gaps[i]
                let leftRect = CGRect(x: s * 0.10, y: yy,
                                      width: s * 0.40 - gap / 2, height: h)
                let rightRect = CGRect(x: s / 2 + gap / 2, y: yy,
                                       width: s * 0.40 - gap / 2, height: h)
                ctx.fill(Path(roundedRect: leftRect, cornerRadius: h / 2),
                         with: .color(left))
                ctx.fill(Path(roundedRect: rightRect, cornerRadius: h / 2),
                         with: .color(right))
            }
            let r = s * 0.055
            ctx.fill(Path(ellipseIn: CGRect(x: s / 2 - r, y: s / 2 - r,
                                            width: r * 2, height: r * 2)),
                     with: .color(left))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 2x2 cover mosaic for a Blend card; BlendMark tile when
/// the server sent no covers yet (new Blend, still learning).
struct BlendCoverMosaic: View {
    let tracks: [Track]
    var size: CGFloat = 56

    var body: some View {
        let covers = Array(tracks.prefix(4))
        Group {
            if covers.isEmpty {
                ZStack {
                    Theme.surfaceHi
                    BlendMark(size: size * 0.55)
                }
            } else if covers.count == 1, let only = covers.first {
                Artwork(url: only.artURL(size: 320),
                        fallbacks: only.artFallbacks,
                        placeholderInitial: only.displayTitle)
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        cell(covers[safe: 0])
                        cell(covers[safe: 1])
                    }
                    HStack(spacing: 0) {
                        cell(covers[safe: 2])
                        cell(covers[safe: 3])
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.artRadius, style: .continuous))
    }

    @ViewBuilder
    private func cell(_ track: Track?) -> some View {
        if let track {
            Artwork(url: track.artURL(size: 240),
                    fallbacks: track.artFallbacks,
                    placeholderInitial: track.displayTitle,
                    placeholderSize: 12)
                .frame(width: size / 2, height: size / 2)
        } else {
            Theme.surfaceHi.frame(width: size / 2, height: size / 2)
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
