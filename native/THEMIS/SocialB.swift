import SwiftUI

// Executor B: co-sign, recs inbox, followed-by. Share cards + taste match
// already live in ShareExport.swift / Social.swift; this adds the rest.

/// Display names must never show an email: anything from the first "@"
/// onward is dropped (handles/display names only).
func displayNameOnly(_ name: String) -> String {
    name.firstIndex(of: "@").map { String(name[..<$0]) } ?? name
}

/// Lossy list decode: one malformed item must never sink the
/// whole Recs page into blank black (build 158).
struct LossyList<T: Decodable>: Decodable {
    let items: [T]
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var out: [T] = []
        while !c.isAtEnd {
            if let item = try? c.decode(T.self) { out.append(item) }
            else { _ = try? c.decode(LossySkip.self) }
        }
        items = out
    }
    private struct LossySkip: Decodable {
        init(from decoder: Decoder) throws {
            if var c = try? decoder.unkeyedContainer() {
                while !c.isAtEnd { _ = try? c.decode(LossySkip.self) }
            } else if let c = try? decoder.container(keyedBy: AnyKey.self) {
                for key in c.allKeys { _ = try? c.decode(LossySkip.self, forKey: key) }
            }
        }
        private struct AnyKey: CodingKey {
            var stringValue: String; var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
    }
}

struct CoSignItem: Decodable, Identifiable {
    let id: String
    let fromName: String
    let fromHandle: String?
    let toHandle: String?
    let track: Track
    let reason: String
    let mine: Bool?
    enum CodingKeys: String, CodingKey {
        case id, track, reason, mine
        case fromName = "from_name"
        case fromHandle = "from_handle"
        case toHandle = "to_handle"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        fromName = (try c.decodeIfPresent(String.self, forKey: .fromName)) ?? ""
        fromHandle = try c.decodeIfPresent(String.self, forKey: .fromHandle)
        toHandle = try c.decodeIfPresent(String.self, forKey: .toHandle)
        track = try c.decode(Track.self, forKey: .track)
        reason = (try c.decodeIfPresent(String.self, forKey: .reason)) ?? ""
        mine = try c.decodeIfPresent(Bool.self, forKey: .mine)
    }
}

struct RecItem: Decodable, Identifiable {
    let id: String
    let fromName: String
    let toName: String
    let fromHandle: String?
    let toHandle: String?
    let track: Track
    let note: String
    let state: String
    enum CodingKeys: String, CodingKey {
        case id, track, note, state
        case fromName = "from_name"
        case toName = "to_name"
        case fromHandle = "from_handle"
        case toHandle = "to_handle"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        fromName = (try c.decodeIfPresent(String.self, forKey: .fromName)) ?? ""
        toName = (try c.decodeIfPresent(String.self, forKey: .toName)) ?? ""
        fromHandle = try c.decodeIfPresent(String.self, forKey: .fromHandle)
        toHandle = try c.decodeIfPresent(String.self, forKey: .toHandle)
        track = try c.decode(Track.self, forKey: .track)
        note = (try c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        state = (try c.decodeIfPresent(String.self, forKey: .state)) ?? "sent"
    }
}

struct PersonHit: Decodable, Identifiable {
    let username: String
    let name: String
    let picture: String?
    var id: String { username }
    enum CodingKeys: String, CodingKey { case username, name, picture }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        username = try c.decode(String.self, forKey: .username)
        name = (try? c.decode(String.self, forKey: .name)) ?? username
        picture = try? c.decodeIfPresent(String.self, forKey: .picture)
    }
}

/// "Followed by
/// "Followed by @friend + 2 you follow" — empty renders nothing.
struct FollowedByText: View {
    let artist: String
    /// Discover passes pill: true — dark capsule behind the reason
    /// line so it reads over bright artwork. Empty still renders
    /// nothing (no empty capsule).
    var pill = false
    @State private var text = ""
    var body: some View {
        Group {
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 12, weight: pill ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(pill ? 0.96 : 0.75))
                    .shadow(color: .black.opacity(0.75), radius: 8, x: 0, y: 2)
                    .padding(.horizontal, pill ? 10 : 0)
                    .padding(.vertical, pill ? 5 : 0)
                    .background(pill ? Color.black.opacity(0.62) : Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(pill ? 0.22 : 0), lineWidth: 1))
                    .shadow(color: .black.opacity(pill ? 0.6 : 0), radius: 10, x: 0, y: 3)
            }
        }
        .task(id: artist) { text = await API.shared.followedBy(artist: artist) }
    }
}

struct SendRecSheet: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [PersonHit] = []
    @State private var picked: PersonHit?
    @State private var note = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(track.title) · \(track.artist)")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                TextField("Search listener", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: query) { _, q in
                        Task { hits = (try? await API.shared.peopleSearch(q)) ?? [] }
                    }
                ForEach(hits) { hit in
                    Button { picked = hit } label: {
                        HStack {
                            Text(displayNameOnly(hit.name)).foregroundStyle(Theme.text)
                            Text("@\(displayNameOnly(hit.username))").foregroundStyle(Theme.dim)
                            Spacer()
                            if picked?.id == hit.id { WebIcon(name: .checkmark, size: 16).foregroundStyle(Theme.text) }
                        }.padding(.vertical, 6)
                    }.buttonStyle(PlainHit())
                }
                TextField("Why this song? (optional)", text: $note)
                    .padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.dim) }
                Button {
                    guard let picked else { return }
                    busy = true
                    Task {
                        do {
                            try await API.shared.sendRec(to: picked.username, track: track, note: note)
                            // The song also lands in your chat thread
                            // with them as a card (like + double-tap),
                            // not only in Recs. A chat failure must
                            // not undo the rec that already sent.
                            try? await API.shared.sendChatSong(
                                track, to: picked.username, note: note)
                            ToastCenter.shared.show("Sent to \(displayNameOnly(picked.name))")
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                        busy = false
                    }
                } label: {
                    Text(busy ? "Sending…" : "Send")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.bg)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(PlainHit()).disabled(picked == nil || busy)
                .opacity(picked == nil ? 0.45 : 1)
                Spacer()
            }
            .padding(20).screenBackground()
            .navigationTitle("Send to a friend").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }.preferredColorScheme(.dark)
    }
}

struct RecsView: View {
    @State private var inbox: [RecItem] = []
    @State private var sent: [RecItem] = []
    @State private var cosigns: [CoSignItem] = []
    @State private var loading = true
    @State private var loadFailed = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if loading {
                    VStack(spacing: 12) {
                        WavyLoader()
                        Text("Loading recs…")
                            .font(.system(size: 14)).foregroundStyle(Theme.dim)
                    }
                    .padding(.top, 80).centeredLoader()
                    .accessibilityIdentifier("recs_loading")
                }
                section("Sent to you", inbox, inboxMode: true)
                section("You sent", sent, inboxMode: false)
                if !cosigns.isEmpty {
                    title("Co-signed")
                    ForEach(cosigns) { item in
                        row(track: item.track, head: "\(displayNameOnly(item.fromName)) · \(item.reason)", sub: nil) {
                            Player.shared.playSingle(item.track)
                        }
                    }
                }
                if !loading && loadFailed && inbox.isEmpty && sent.isEmpty && cosigns.isEmpty {
                    VStack(spacing: 12) {
                        Text("Couldn't load recs. Check your connection.")
                            .foregroundStyle(Theme.dim)
                            .multilineTextAlignment(.center)
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(.bordered).tint(.white)
                            .accessibilityIdentifier("recs_retry")
                    }
                    .padding(.top, 80).padding(.horizontal, 32).centeredLoader()
                } else if !loading && inbox.isEmpty && sent.isEmpty && cosigns.isEmpty {
                    Text("No recs yet. Send a song from any track menu.")
                        .foregroundStyle(Theme.dim)
                        .multilineTextAlignment(.center)
                        .padding(.top, 80).padding(.horizontal, 32).centeredLoader()
                        .accessibilityIdentifier("recs_empty")
                }
            }.padding(.vertical, 16)
        }
        .screenBackground()
        .navigationTitle("Recs").navigationBarTitleDisplayMode(.inline)
        // Pushed from Profile: without this the floating scrim
        // dimmed the back button and the top-bar avatar bled
        // over the page (build 104 general fix).
        .pushedDetailChrome()
        .task { await load() }
        .themisPullRefresh { await load() }
    }

    private func title(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.8)
            .foregroundStyle(Theme.dim).padding(.horizontal, 16)
    }

    @ViewBuilder private func section(_ t: String, _ items: [RecItem], inboxMode: Bool) -> some View {
        if !items.isEmpty {
            title(t)
            ForEach(items) { item in
                row(track: item.track,
                    head: inboxMode ? displayNameOnly(item.fromName) : "To \(displayNameOnly(item.toName)) · \(item.state)",
                    sub: item.note.isEmpty ? nil : item.note) {
                    Player.shared.playSingle(item.track)
                    if inboxMode { Task { await API.shared.recState(id: item.id, state: "played") } }
                }
            }
        }
    }

    private func row(track: Track, head: String, sub: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Artwork(url: track.artURL(size: 160)).frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(head).font(.system(size: 12)).foregroundStyle(Theme.dim).lineLimit(1)
                    Text(track.title).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text).lineLimit(1)
                    Text(sub ?? track.artist).font(.system(size: 12))
                        .foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer()
            }.padding(.horizontal, 16).contentShape(Rectangle())
        }.buttonStyle(PlainHit()).trackMenu(track)
    }

    private func load() async {
        loading = true
        async let r = API.shared.recs()
        async let c = API.shared.cosigns()
        // Honest failure (build 158): a swallowed throw used to
        // leave blank black / a fake empty state. Either call
        // failing with nothing to show = error + retry.
        var failed = false
        do { let r = try await r; inbox = r.inbox; sent = r.sent }
        catch { failed = true }
        do { cosigns = try await c } catch { failed = true }
        loadFailed = failed
        loading = false
    }
}
