import SwiftUI

/// One chat message. The wire shape is from/text/ts today; the server
/// lane may add directed (to/to_handle), reply (reply_to/reply_text/
/// reply_from) and song (title/artist/video_id/thumbnail, flat or
/// nested under song/track) fields, plus sender display_name/picture.
/// Everything beyond from/text/ts decodes defensively as optional, so
/// a richer payload never sinks the whole inbox.
struct ChatMessage: Codable, Identifiable {
    var id: String { ts + "|" + from + "|" + (to ?? "") + "|" + text }
    let from: String
    let text: String
    let ts: String
    let to: String?
    let displayName: String?
    let picture: String?
    let replyTo: String?
    let replyText: String?
    let replyFrom: String?
    let songTitle: String?
    let songArtist: String?
    let songVideoId: String?
    let songThumbnail: String?
    /// Server-sent own-flag (is_mine/mine/own/from_me) when present.
    let mineFlag: Bool?
    /// Server message id when sent (report message_id).
    let serverId: String?

    init(from: String, text: String, ts: String, to: String? = nil,
         displayName: String? = nil, picture: String? = nil,
         replyTo: String? = nil, replyText: String? = nil,
         replyFrom: String? = nil, songTitle: String? = nil,
         songArtist: String? = nil, songVideoId: String? = nil,
         songThumbnail: String? = nil, mineFlag: Bool? = nil,
         serverId: String? = nil) {
        self.from = from; self.text = text; self.ts = ts; self.to = to
        self.displayName = displayName; self.picture = picture
        self.replyTo = replyTo; self.replyText = replyText
        self.replyFrom = replyFrom; self.songTitle = songTitle
        self.songArtist = songArtist; self.songVideoId = songVideoId
        self.songThumbnail = songThumbnail; self.mineFlag = mineFlag
        self.serverId = serverId
    }

    private struct SongPayload: Decodable {
        let title: String?; let artist: String?
        let videoId: String?; let thumbnail: String?
        enum CodingKeys: String, CodingKey {
            case title, artist, thumbnail, cover
            case videoId = "video_id"
            case thumbnailHD = "thumbnail_hd"
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            artist = try c.decodeIfPresent(String.self, forKey: .artist)
            videoId = try c.decodeIfPresent(String.self, forKey: .videoId)
            thumbnail = try c.decodeIfPresent(String.self, forKey: .thumbnail)
                ?? c.decodeIfPresent(String.self, forKey: .thumbnailHD)
                ?? c.decodeIfPresent(String.self, forKey: .cover)
        }
    }

    private struct ReplyPayload: Decodable {
        let ts: String?; let text: String?; let from: String?
        enum CodingKeys: String, CodingKey { case ts, text, body, from, sender, handle }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ts = try c.decodeIfPresent(String.self, forKey: .ts)
            text = try c.decodeIfPresent(String.self, forKey: .text)
                ?? c.decodeIfPresent(String.self, forKey: .body)
            from = try c.decodeIfPresent(String.self, forKey: .from)
                ?? c.decodeIfPresent(String.self, forKey: .sender)
                ?? c.decodeIfPresent(String.self, forKey: .handle)
        }
    }

    enum CodingKeys: String, CodingKey {
        case from, sender, handle, text, body, ts, to, song, track, picture, avatar
        case title, artist, thumbnail, cover
        case createdAt = "created_at"
        case toHandle = "to_handle"
        case recipient
        case displayName = "display_name"
        case replyTo = "reply_to"
        case replyText = "reply_text"
        case replyFrom = "reply_from"
        case replySender = "reply_sender"
        case videoId = "video_id"
        case thumbnailHD = "thumbnail_hd"
        case isMine = "is_mine"
        case mine, own
        case fromMe = "from_me"
        case messageId = "message_id"
        case serverId = "id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try c.decodeIfPresent(String.self, forKey: .from)
            ?? c.decodeIfPresent(String.self, forKey: .sender)
            ?? c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text)
            ?? c.decodeIfPresent(String.self, forKey: .body) ?? ""
        // ts arrives as an ISO string today; tolerate epoch numbers too.
        if let s = (try? c.decodeIfPresent(String.self, forKey: .ts)) ?? nil
            ?? (try? c.decodeIfPresent(String.self, forKey: .createdAt)) ?? nil {
            ts = s
        } else if let n = (try? c.decodeIfPresent(Double.self, forKey: .ts)) ?? nil {
            ts = String(Int(n))
        } else {
            ts = ""
        }
        to = (try? c.decodeIfPresent(String.self, forKey: .to)) ?? nil
            ?? (try? c.decodeIfPresent(String.self, forKey: .toHandle)) ?? nil
            ?? (try? c.decodeIfPresent(String.self, forKey: .recipient)) ?? nil
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        picture = try c.decodeIfPresent(String.self, forKey: .picture)
            ?? (try c.decodeIfPresent(String.self, forKey: .avatar))
        // reply_to is a ts string, or an embedded {ts,from,text} object.
        let replyObj = (try? c.decodeIfPresent(ReplyPayload.self, forKey: .replyTo)) ?? nil
        replyTo = (try? c.decodeIfPresent(String.self, forKey: .replyTo)) ?? replyObj?.ts
        replyText = try c.decodeIfPresent(String.self, forKey: .replyText) ?? replyObj?.text
        replyFrom = try c.decodeIfPresent(String.self, forKey: .replyFrom)
            ?? ((try? c.decodeIfPresent(String.self, forKey: .replySender)) ?? nil) ?? replyObj?.from
        let nested = ((try? c.decodeIfPresent(SongPayload.self, forKey: .song)) ?? nil)
            ?? ((try? c.decodeIfPresent(SongPayload.self, forKey: .track)) ?? nil)
        var st = nested?.title
        if st == nil { st = try c.decodeIfPresent(String.self, forKey: .title) }
        songTitle = st
        var sa = nested?.artist
        if sa == nil { sa = try c.decodeIfPresent(String.self, forKey: .artist) }
        songArtist = sa
        var sv = nested?.videoId
        if sv == nil { sv = try c.decodeIfPresent(String.self, forKey: .videoId) }
        songVideoId = sv
        var th = nested?.thumbnail
        if th == nil { th = try c.decodeIfPresent(String.self, forKey: .thumbnail) }
        if th == nil { th = try c.decodeIfPresent(String.self, forKey: .thumbnailHD) }
        if th == nil { th = try c.decodeIfPresent(String.self, forKey: .cover) }
        songThumbnail = th
        var mf = try c.decodeIfPresent(Bool.self, forKey: .isMine)
        if mf == nil { mf = try c.decodeIfPresent(Bool.self, forKey: .mine) }
        if mf == nil { mf = try c.decodeIfPresent(Bool.self, forKey: .own) }
        if mf == nil { mf = try c.decodeIfPresent(Bool.self, forKey: .fromMe) }
        mineFlag = mf
        // message_id / id, string or number, when the server sends it.
        if let s = (try? c.decodeIfPresent(String.self, forKey: .messageId)) ?? nil
            ?? (try? c.decodeIfPresent(String.self, forKey: .serverId)) ?? nil {
            serverId = s
        } else if let n = (try? c.decodeIfPresent(Int.self, forKey: .messageId)) ?? nil
            ?? (try? c.decodeIfPresent(Int.self, forKey: .serverId)) ?? nil {
            serverId = String(n)
        } else {
            serverId = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(from, forKey: .from)
        try c.encode(text, forKey: .text)
        try c.encode(ts, forKey: .ts)
        try c.encodeIfPresent(to, forKey: .to)
        try c.encodeIfPresent(replyTo, forKey: .replyTo)
        try c.encodeIfPresent(replyText, forKey: .replyText)
        try c.encodeIfPresent(replyFrom, forKey: .replyFrom)
    }

    var date: Date? { ChatTime.parse(ts) }
    var hasSong: Bool { !(songTitle ?? "").isEmpty || !(songVideoId ?? "").isEmpty }
    var hasReply: Bool { !(replyText ?? "").isEmpty }

    /// Mine when the server says so, when `from` is one of my
    /// handles/names, or when a directed message is addressed to
    /// somebody who is not me (it can only be in my list if I sent it).
    func isMine(myKeys: Set<String>) -> Bool {
        if let mineFlag { return mineFlag }
        if myKeys.contains(from.lowercased()) { return true }
        if let to, !to.isEmpty, !myKeys.contains(to.lowercased()) { return true }
        return false
    }

    /// The other party's handle, or nil for an unattributable legacy
    /// own message (no `to`): no client could file that under a person.
    func otherHandle(myKeys: Set<String>) -> String? {
        if isMine(myKeys: myKeys) {
            guard let to, !to.isEmpty else { return nil }
            return to
        }
        return from.isEmpty ? nil : from
    }

    var previewText: String {
        if !text.isEmpty { return text }
        if hasSong { return "♪ \(songTitle ?? "Song")" }
        return ""
    }

    var songTrack: Track? {
        guard hasSong else { return nil }
        return Track(id: songVideoId ?? songTitle ?? "song",
                     videoId: songVideoId,
                     title: songTitle ?? "Song",
                     artist: songArtist ?? "",
                     thumbnail: songThumbnail)
    }
}

/// Timestamp parsing/labels for chat. ts may be ISO-8601, a plain
/// "yyyy-MM-dd HH:mm:ss", or epoch seconds/millis as a string.
enum ChatTime {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let iso = ISO8601DateFormatter()
    private static let plain: [DateFormatter] = [
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss",
        "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss",
        "yyyy-MM-dd HH:mm", "yyyy-MM-dd",
    ].map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    static func parse(_ ts: String) -> Date? {
        let s = ts.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        if let n = Double(s), s.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) {
            return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
        }
        if let d = isoFractional.date(from: s) ?? iso.date(from: s) { return d }
        for f in plain { if let d = f.date(from: s) { return d } }
        return nil
    }

    /// Bubble/inbox clock label, mock style: "4:11".
    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm"
        return f.string(from: date)
    }

    /// Inbox row time: today "4:11", else "Yesterday", else "12 Dec".
    static func rowLabel(_ date: Date?) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return clock(date) }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = cal.isDate(date, equalTo: Date(), toGranularity: .year)
            ? "d MMM" : "d MMM yyyy"
        return f.string(from: date)
    }

    /// Thread day pill: "Today" / "Yesterday" / "12 Dec 2026".
    static func dayLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM yyyy"
        return f.string(from: date)
    }

    static func sorted(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.sorted {
            ($0.date ?? .distantPast, $0.ts) < ($1.date ?? .distantPast, $1.ts)
        }
    }
}

/// Display name + picture for a handle, from notes, message payloads
/// or /social/users/<handle> — whichever answered first.
struct ChatPerson: Equatable {
    var name: String = ""
    var picture: String = ""
}

/// Circle avatar with letter fallback, shared by rows and thread header.
struct ChatAvatar: View {
    let name: String
    var picture: String = ""
    var size: CGFloat = 56

    var body: some View {
        ZStack {
            Circle().fill(Theme.surfaceHi).frame(width: size, height: size)
            if !picture.isEmpty, let url = API.mediaURL(picture) {
                Artwork(url: url).frame(width: size, height: size).clipShape(Circle())
            } else {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Inbox: notes tray on top (yours first, then people you
/// follow -- following shows their note, not mutual-only), then one
/// conversation row per other handle — avatar, display name, last
/// preview ("You: …" when mine), time and the white per-sender
/// unread badge captured before markRead clears it. Tapping a row
/// opens that thread. Opened from a profile (toHandle) it is the
/// thread directly, no inbox in between.
struct ChatView: View {
    var toHandle: String? = nil
    @State private var messages: [ChatMessage] = []
    @State private var notes: [FriendNote] = []
    @State private var people: [String: ChatPerson] = [:]
    @State private var me: SocialProfile?
    @State private var loading = true
    @State private var didLoad = false
    @State private var openedThreads: Set<String> = []
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var badges = MessageBadges.shared
    @State private var showComposer = false
    // Share-a-song picker state. A note is a song, not a thought:
    // there is no text draft anymore.
    @State private var noteQuery = ""
    @State private var noteResults: [Track] = []
    @State private var noteSearching = false
    @State private var pickedTrack: Track?
    @State private var clipStart: Double = 0
    @State private var clipDuration: Double = 30
    @State private var openedNote: FriendNote?
    @State private var noteError = ""
    @State private var noteBusy = false

    private var myNote: FriendNote? {
        // Live now-playing is NOT your note (profile bubble only).
        // Counting it here made Clear look dead: clearing the set
        // note instantly resurfaced the playing song as the note.
        notes.first { $0.isSelf == true && $0.hasSong && $0.kind != "live" }
    }
    /// Everyone you follow with a note, song or text, beside
    /// yours. Deduped by handle (set + live can both arrive for
    /// one person; duplicate ForEach ids drop bubbles), first
    /// content-bearing note per person wins, server order kept.
    private var others: [FriendNote] {
        var seen: Set<String> = []
        return notes.filter { note in
            guard note.isSelf != true, note.hasContent,
                  !note.handle.isEmpty else { return false }
            return seen.insert(note.handle.lowercased()).inserted
        }
    }
    private var myName: String {
        session.me?.displayName ?? me?.displayName ?? session.me?.username ?? "You"
    }
    private var myPicture: String { session.me?.picture ?? me?.picture ?? "" }
    /// Lowercased handles/names that mean "me" in a message's from/to.
    private var myKeys: Set<String> {
        var keys: Set<String> = []
        for value in [me?.handle, session.me?.username,
                      session.me?.displayName, me?.displayName] {
            if let value, !value.isEmpty { keys.insert(value.lowercased()) }
        }
        return keys
    }

    private struct Conversation: Identifiable {
        let handle: String
        let last: ChatMessage
        var id: String { handle.lowercased() }
    }

    private var conversations: [Conversation] {
        var byHandle: [String: (handle: String, last: ChatMessage)] = [:]
        for m in ChatTime.sorted(messages) {
            guard let other = m.otherHandle(myKeys: myKeys) else { continue }
            byHandle[other.lowercased()] = (other, m)
        }
        return byHandle.values
            .map { Conversation(handle: $0.handle, last: $0.last) }
            .sorted {
                ($0.last.date ?? .distantPast) > ($1.last.date ?? .distantPast)
            }
    }

    private func person(for handle: String) -> ChatPerson {
        if let p = people[handle.lowercased()], !p.name.isEmpty { return p }
        if let note = notes.first(where: { $0.handle.lowercased() == handle.lowercased() }) {
            return ChatPerson(name: note.displayName, picture: note.picture)
        }
        return people[handle.lowercased()] ?? ChatPerson(name: handle)
    }

    private func unreadCount(for handle: String) -> Int {
        if openedThreads.contains(handle.lowercased()) { return 0 }
        for (sender, count) in badges.capturedBySender
        where sender.lowercased() == handle.lowercased() {
            return count
        }
        return 0
    }

    var body: some View {
        Group {
            if let toHandle {
                ChatThreadView(handle: toHandle,
                               displayName: person(for: toHandle).name,
                               picture: person(for: toHandle).picture)
            } else {
                inbox
            }
        }
        .task {
            // Capture per-sender unread BEFORE markRead clears it:
            // the pill/app badges clear on open, the row badges are
            // this snapshot. MainTabs may race us to markRead on tab
            // change; it captures into the same snapshot first.
            badges.noteInboxOpened()
            if let state = try? await API.shared.unread(), !state.bySender.isEmpty {
                badges.captureBySender(state.bySender)
            } else if !badges.bySender.isEmpty {
                badges.captureBySender(badges.bySender)
            }
            await badges.markRead()
            await load()
            didLoad = true
            // Live sync: previews/notes refresh every 5s while the
            // inbox (or a thread over it) is up. Messages only --
            // no markRead, the unread snapshot must survive.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                if let fresh = try? await API.shared.chatMessages() {
                    messages = fresh
                }
                if let fresh = try? await API.shared.friendNotes() {
                    notes = fresh
                }
            }
        }
        .onAppear {
            // Back from a thread / tab: refresh previews quietly.
            // No markRead here — the snapshot must survive the visit.
            if didLoad, toHandle == nil { Task { await load() } }
        }
        // Bundle198: Notes Post is a modal -- dock hidden, Post
        // owns the bottom safe area (screenshot: miniplayer
        // title overlapped the Post button).
        .sheet(isPresented: $showComposer) { composer }
        .sheet(item: $openedNote) { note in
            SongNoteSheet(note: note, onChangeSong: note.isSelf == true ? {
                // Own note: Change song swaps this sheet for the
                // share-a-song composer (post / clear live there).
                openedNote = nil
                pickedTrack = myNote?.track
                noteQuery = ""
                noteResults = []
                noteError = ""
                Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    showComposer = true
                }
            } : nil)
                .preferredColorScheme(.dark)
        }
    }

    private var inbox: some View {
        VStack(spacing: 0) {
            // Bundle 187 (Excel Dec 27): bell up at the top-left
            // on its OWN row above the title, mirroring the
            // floating avatar top-right -- not on the title's
            // line (185). Top padding drops 54 -> 6 so the
            // title stays where it was and the bell takes the
            // empty band above it. Badge stays on the bell's
            // top-trailing corner.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    NavigationLink { NotificationsView() } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "bell")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white) // bundle189: white, no scrim over header
                                .frame(width: 44, height: 44)
                                .background(Theme.surface, in: Circle())
                            if badges.totalBadge > 0 {
                                Text(badges.badgeText)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 5)
                                    .frame(minWidth: 18, minHeight: 18)
                                    .background(Color.white, in: Capsule())
                                    .offset(x: 4, y: -4)
                            }
                        }
                        .contentShape(Circle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityLabel("Notifications")
                    .accessibilityIdentifier("inbox_bell")
                    Spacer(minLength: 0)
                }
                Text("Messages")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)
            notesTray
            Divider().overlay(Theme.hairline)
            if loading {
                Spacer(); WavyLoader(); Spacer()
            } else if conversations.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    WebIcon(name: .chatbubble_outline, size: 36).foregroundStyle(Theme.dim)
                    Text("No messages yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Say something to start the conversation.").font(.system(size: 13)).foregroundStyle(Theme.dim)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(conversations) { convo in
                            conversationRow(convo)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
        }
        // The docked tab bar (56) + gap (8) + mini player (56)
        // overlay the bottom: 120pt with a track, 56 without.
        // 125/65 keep the old 5/9pt clearances (was 140/80 over
        // the floating pill stack).
        .padding(.bottom, player.hasTrack ? 125 : 65)
        .screenBackground()
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar) // root bar stays (hidden root = double bar on pushes, b124-128)
        // Root of the inbox stack: no back, ever. Toolbar-hidden
        // alone left a dim floating glass chevron on the inbox
        // (build 93 screenshot); hiding the back item removes it.
        // No root backHidden: creates second bar on chat push (build 124/127 evidence).
    }

    private func conversationRow(_ convo: Conversation) -> some View {
        let person = person(for: convo.handle)
        let mine = convo.last.isMine(myKeys: myKeys)
        let preview = (mine ? "You: " : "") + convo.last.previewText
        let unread = unreadCount(for: convo.handle)
        return NavigationLink {
            ChatThreadView(handle: convo.handle,
                           displayName: person.name,
                           picture: person.picture,
                           onOpen: { openedThreads.insert(convo.handle.lowercased()) })
        } label: {
            HStack(spacing: 14) {
                ChatAvatar(name: person.name, picture: person.picture, size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text(person.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text(preview)
                        .font(.system(size: 15))
                        .foregroundStyle(unread > 0 ? Theme.text : Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(ChatTime.rowLabel(convo.last.date))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                    if unread > 0 {
                        Text(unread > 99 ? "99+" : "\(unread)")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(Color.white, in: Capsule())
                            .accessibilityIdentifier("inbox_badge_\(convo.handle)")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .accessibilityIdentifier("inbox_row_\(convo.handle)")
        .accessibilityLabel("\(person.name), \(preview)"
            + (unread > 0 ? ", \(unread) unread" : ""))
    }

    private var notesTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 6) {
                // Yours first, always -- empty bubble invites a tap,
                // a posted note shows its song card.
                Button {
                    // Tapping a note opens its small popup, which
                    // previews the song's best part on a separate
                    // player. It must NEVER playSingle: that
                    // replaced the listener's queue with a radio
                    // queue seeded from the note and stopped their
                    // song for good. The composer is for an empty
                    // note, or via Change song on the popup.
                    if let mine = myNote, mine.track?.isPlayable == true {
                        openedNote = mine
                    } else {
                        pickedTrack = myNote?.track
                        noteQuery = ""
                        noteResults = []
                        noteError = ""
                        showComposer = true
                    }
                } label: {
                    AvatarBubble(
                        bubble: myNote?.bubbleText ?? "Share a song…",
                        bubbleSub: myNote?.bubbleSub ?? "",
                        name: "Your note",
                        picture: myPicture,
                        dimBubble: myNote == nil,
                        avatarName: myName,
                        songArtwork: myNote?.songArtwork,
                        isSongCard: myNote != nil)
                }
                .buttonStyle(PlainHit())
                .accessibilityIdentifier("your_note")
                .accessibilityLabel(myNote.map {
                    "Your note, \($0.title) by \($0.artist)"
                } ?? "Share a song")
                ForEach(others) { n in
                    Button {
                        // Popup + best-part preview only (see your
                        // note above): the current song/queue keep
                        // their place and resume when it closes.
                        openedNote = n
                    } label: {
                        AvatarBubble(
                            bubble: n.bubbleText ?? n.displayName,
                            bubbleSub: n.bubbleSub,
                            name: n.displayName,
                            picture: n.picture,
                            songArtwork: n.songArtwork,
                            isSongCard: n.hasSong)
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("note_card_\(n.handle)")
                    .accessibilityLabel(n.hasSong
                        ? "\(n.displayName)'s note, \(n.title) by \(n.artist)"
                        : "\(n.displayName)'s note, \(n.text)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }

    /// Share a song: search, pick one, post it as your note.
    /// No text field -- a note is the song card, nothing else.
    private var composer: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                AvatarBubble(
                    bubble: pickedTrack?.displayTitle ?? "Share a song…",
                    bubbleSub: pickedTrack?.displayArtist ?? "",
                    name: myName,
                    picture: myPicture,
                    dimBubble: pickedTrack == nil,
                    avatarName: myName,
                    songArtwork: pickedTrack?.artURL(size: 256),
                    isSongCard: pickedTrack != nil)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("note_selected_card")
                if let pickedTrack {
                    NoteClipPicker(track: pickedTrack,
                                   start: $clipStart, duration: $clipDuration)
                }
                HStack(spacing: 8) {
                    WebIcon(name: .search_outline, size: 18)
                        .foregroundStyle(Theme.dim)
                    TextField("Search a song…", text: $noteQuery)
                        .foregroundStyle(Theme.text)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await searchNoteSongs() } }
                        .accessibilityIdentifier("note_song_search")
                    if noteSearching { ProgressView().tint(.white) }
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                }
                if let current = player.current, pickedTrack?.id != current.id {
                    Button { pickedTrack = current } label: {
                        HStack(spacing: 10) {
                            WebIcon(name: .musical_notes, size: 18)
                                .foregroundStyle(Theme.text)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Now playing").font(.system(size: 12))
                                    .foregroundStyle(Theme.dim)
                                Text("\(current.displayTitle) — \(current.displayArtist)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.text).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("note_pick_now_playing")
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(noteResults) { track in
                            Button { pickedTrack = track } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Theme.surfaceHi)
                                            .frame(width: 44, height: 44)
                                        if let url = track.artURL(size: 256) {
                                            Artwork(url: url)
                                                .frame(width: 44, height: 44)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.displayTitle)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Theme.text).lineLimit(1)
                                        Text(track.displayArtist)
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.dim).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    if pickedTrack?.id == track.id {
                                        WebIcon(name: .checkmark, size: 18)
                                            .foregroundStyle(Theme.text)
                                    }
                                }
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainHit())
                            .accessibilityIdentifier("note_song_result")
                            .accessibilityLabel("\(track.displayTitle) by \(track.displayArtist)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                if !noteError.isEmpty {
                    Text(noteError).font(.system(size: 13))
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("note_error")
                }
            }
            .padding(.horizontal, 20).padding(.top, 16)
            .screenBackground()
            .navigationTitle("Share a song")
            .navigationBarTitleDisplayMode(.inline)
            // Bundle198: Post in a reserved bottom safe-area
            // row -- layout space, never under the miniplayer.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Text("Visible for 24 hours.")
                        .font(.system(size: 12)).foregroundStyle(Theme.dim)
                    Button {
                        guard let pickedTrack else { return }
                        Task {
                            try? await API.shared.setNote(
                                text: "", track: pickedTrack,
                                clipStartMs: Int(clipStart * 1000),
                                clipDurationMs: Int(clipDuration * 1000))
                            showComposer = false
                            await load()
                        }
                    } label: {
                        Text("Post")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(pickedTrack == nil)
                    .opacity(pickedTrack == nil ? 0.35 : 1)
                    .accessibilityIdentifier("note_post")
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .background(Theme.bg)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showComposer = false }
                }
                if myNote != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Clear", role: .destructive) {
                            Task {
                                noteBusy = true; noteError = ""
                                do {
                                    try await API.shared.clearNote()
                                    // Optimistic: drop own set note now;
                                    // load() then confirms server truth.
                                    notes.removeAll { $0.isSelf == true && $0.kind != "live" }
                                    pickedTrack = nil
                                    showComposer = false
                                    await load()
                                } catch {
                                    noteError = "Could not clear your note. Try again."
                                }
                                noteBusy = false
                            }
                        }
                        .disabled(noteBusy)
                        .accessibilityIdentifier("note_clear")
                    }
                }
            }
            .onChange(of: pickedTrack?.id) { _, _ in
                let total = Double(pickedTrack?.durationMs ?? 180_000) / 1000
                clipDuration = 30
                clipStart = total > 40 ? min(total * 0.25, 45) : 0
            }
            .task(id: noteQuery) {
                // Debounced live search; empty query clears results.
                let q = noteQuery.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { noteResults = []; return }
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                await searchNoteSongs()
            }
        }
        .presentationDetents([.large])
    }

    private func searchNoteSongs() async {
        let q = noteQuery.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        noteSearching = true
        defer { noteSearching = false }
        if let payload = try? await API.shared.search(q, similar: false) {
            noteResults = payload.results.filter { $0.isPlayable }
        }
    }

    private func load() async {
        messages = (try? await API.shared.chatMessages()) ?? messages
        notes = (try? await API.shared.friendNotes()) ?? notes
        me = (try? await API.shared.socialMe()) ?? me
        // Seed people from notes + sender fields on the messages.
        for note in notes where note.isSelf != true {
            people[note.handle.lowercased()] =
                ChatPerson(name: note.displayName, picture: note.picture)
        }
        for m in messages where !m.isMine(myKeys: myKeys) {
            let key = m.from.lowercased()
            guard !key.isEmpty else { continue }
            var p = people[key] ?? ChatPerson()
            if p.name.isEmpty, let name = m.displayName, !name.isEmpty { p.name = name }
            if p.picture.isEmpty, let pic = m.picture, !pic.isEmpty { p.picture = pic }
            people[key] = p
        }
        loading = false
        await resolvePeople()
    }

    /// Fill in display name/picture for row handles still showing the
    /// bare handle. Rows render first; this refines them in place.
    private func resolvePeople() async {
        let missing = conversations.map(\.handle).filter { handle in
            let p = person(for: handle)
            return p.name == handle || p.picture.isEmpty
        }
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: (String, SocialProfile?).self) { group in
            for handle in missing {
                group.addTask { (handle, try? await API.shared.socialUser(handle)) }
            }
            for await (handle, profile) in group {
                guard let profile else { continue }
                people[handle.lowercased()] = ChatPerson(
                    name: profile.displayName, picture: profile.picture)
            }
        }
    }
}

/// Report a listener (build 144): reason pick + optional
/// also-block, POST /social/report. Shared by the chat thread
/// menu, a message's long-press (message_id when known) and the
/// profile menu. Confirm is this sheet; result toasts honestly.
struct ReportSheet: View {
    let handle: String
    var messageId: String? = nil
    var onReported: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var reason = "Spam"
    @State private var alsoBlock = false
    @State private var busy = false
    private let reasons = ["Spam", "Harassment", "Hate",
                           "Sexual content", "Other"]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Tell us why. They will not be told who reported them.")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.dim)
                }
                Section {
                    ForEach(reasons, id: \.self) { r in
                        Button { reason = r } label: {
                            HStack {
                                Text(r).foregroundStyle(Theme.text)
                                Spacer()
                                if reason == r {
                                    WebIcon(name: .checkmark, size: 16)
                                        .foregroundStyle(Theme.text)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                        .accessibilityIdentifier(
                            "report_reason_" + r.lowercased()
                                .replacingOccurrences(of: " ", with: "_"))
                    }
                }
                Section {
                    Toggle(isOn: $alsoBlock) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also block @\(handle)")
                            Text("They will not be able to message you")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.dim)
                        }
                    }
                    .toggleStyle(BWToggleStyle())
                    .accessibilityIdentifier("report_also_block")
                }
                Section {
                    Button {
                        busy = true
                        Task {
                            do {
                                try await API.shared.report(
                                    handle: handle,
                                    messageId: messageId,
                                    reason: reason, block: alsoBlock)
                                ToastCenter.shared.show(
                                    "Report sent. Thank you.")
                                dismiss()
                                onReported(alsoBlock)
                            } catch {
                                busy = false
                                ToastCenter.shared.show(
                                    "Could not send report. Try again.")
                            }
                        }
                    } label: {
                        Text(busy ? "Sending…" : "Send report")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("report_send")
                }
            }
            .navigationTitle("Report @\(handle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("report_sheet")
    }
}

/// One conversation: header (avatar, name, @handle, … menu with
/// profile/block), day pills, bubbles (own white right, other grey
/// left, time under each), reply quotes inside bubbles, song-card
/// bubbles, and the pill composer with the white up-arrow send.
/// Text only — no call/video/voice/mic/camera anywhere.
struct ChatThreadView: View {
    let handle: String
    var displayName: String = ""
    var picture: String = ""
    var onOpen: (() -> Void)? = nil

    @State private var messages: [ChatMessage] = []
    /// Own messages shown instantly, before the server confirms.
    /// Polls replace `messages` only, so a poll landing mid-send
    /// can never make your own bubble vanish.
    @State private var pending: [ChatMessage] = []
    @State private var me: SocialProfile?
    @State private var profile: SocialProfile?
    @State private var loading = true
    @State private var draft = ""
    @State private var replyingTo: ChatMessage?
    @State private var showProfile = false
    @State private var showSongPicker = false
    @State private var showReport = false
    @State private var confirmBlock = false
    /// Failed sends stay as bubbles with tap-to-retry (build 144);
    /// they used to vanish and only restore the draft.
    @State private var failed: [ChatMessage] = []
    /// Failed ids the server permanently rejected (403 gate):
    /// bubble shows "Not sent" with NO tap-to-retry (build 158).
    @State private var failedPermanent: Set<String> = []
    @State private var session = Session.shared
    @State private var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @FocusState private var composerFocused: Bool

    private var name: String {
        if let profile, !profile.displayName.isEmpty { return profile.displayName }
        return displayName.isEmpty ? handle : displayName
    }
    private var avatarPicture: String {
        if let profile, !profile.picture.isEmpty { return profile.picture }
        return picture
    }
    private var myKeys: Set<String> {
        var keys: Set<String> = []
        for value in [me?.handle, session.me?.username,
                      session.me?.displayName, me?.displayName] {
            if let value, !value.isEmpty { keys.insert(value.lowercased()) }
        }
        return keys
    }
    private var threadMessages: [ChatMessage] {
        ChatTime.sorted((messages + pending + failed).filter {
            $0.otherHandle(myKeys: myKeys)?.lowercased() == handle.lowercased()
        })
    }
    /// Messages grouped under their day pill, oldest day first.
    private var days: [(day: Date, messages: [ChatMessage])] {
        var grouped: [(Date, [ChatMessage])] = []
        for m in threadMessages {
            let day = Calendar.current.startOfDay(for: m.date ?? Date())
            if grouped.last?.0 == day {
                grouped[grouped.count - 1].1.append(m)
            } else {
                grouped.append((day, [m]))
            }
        }
        return grouped.map { (day: $0.0, messages: $0.1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // ONE back: this row's chevron. The system back item is
            // hidden below (navigationBarBackButtonHidden) -- hiding
            // the toolbar alone never removed the iOS 26 floating
            // glass circle (build 92: system circle + this chevron;
            // build 93: two stacked system circles, no custom one).
            HStack(spacing: 10) {
                // No custom chevron: system back above is the ONE back (build 124).
                ChatAvatar(name: name, picture: avatarPicture, size: 38)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("@\(handle)")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Menu {
                    Button { showProfile = true } label: { Text("View profile") }
                    Button { showReport = true } label: {
                        Text("Report @\(handle)")
                    }
                    .accessibilityIdentifier("thread_report")
                    Button(role: .destructive) {
                        confirmBlock = true
                    } label: { Text("Block @\(handle)") }
                    .accessibilityIdentifier("thread_block")
                } label: {
                    WebIcon(name: .ellipsis_horizontal, size: 22)
                        .foregroundStyle(Theme.text)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Conversation options")
                .accessibilityIdentifier("thread_menu")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .accessibilityIdentifier("thread_header")
            if loading {
                Spacer(); WavyLoader(); Spacer()
            } else if threadMessages.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    WebIcon(name: .chatbubble_outline, size: 36).foregroundStyle(Theme.dim)
                    Text("No messages yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Say something to start the conversation.").font(.system(size: 13)).foregroundStyle(Theme.dim)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(days, id: \.day) { group in
                                Text(ChatTime.dayLabel(group.day))
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.dim)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Theme.surfaceHi, in: Capsule())
                                    .padding(.vertical, 10)
                                    .accessibilityIdentifier("chat_day_pill")
                                ForEach(group.messages) { m in
                                    ChatBubble(
                                        message: m,
                                        mine: m.isMine(myKeys: myKeys),
                                        replyName: replyName(for: m),
                                        onReply: { setReply(m) },
                                        failed: failed.contains {
                                            $0.id == m.id },
                                        failedPermanent: failedPermanent.contains(m.id),
                                        onRetry: {
                                            Task { await retry(m) }
                                        })
                                        .id(m.id)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: threadMessages.count) { _, _ in
                        if let last = threadMessages.last {
                            withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                    .onAppear {
                        if let last = threadMessages.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }
            if profile?.canMessage == false {
                gateBanner
            } else {
                composerBar
            }
        }
        // The thread covers the full screen OPAQUE. It used to rely on
        // screenBackground() alone with a bottom pad reserving room
        // for the mini player, so the Search page behind it (search
        // field, loading bars, mini player) bled through around the
        // composer. Chrome hides while chatPushed (MainTabs); this
        // frame+fill guarantees nothing underneath can show, loading
        // state included. The composer owns the bottom and rides the
        // keyboard safe area -- no mini-player reservation.
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        // No system bar, no system back item: the header row's
        // chevron is the only back, on every entry path (inbox row,
        // profile Message). navigationBarBackButtonHidden is the
        // piece builds 92/93 missed -- toolbar-hidden by itself
        // left the floating glass back circle(s) on screen.
        .navigationBarTitleDisplayMode(.inline)
        // NO pushedDetailChrome/toolbarBackground-visible here:
        // build 124 shot showed two stacked system bars in chat
        // (Recs/Notifications single with it, chat double -- its
        // root hides back+bar). chatDepth already signals pushed.
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationDestination(isPresented: $showProfile) {
            OtherProfileView(handle: handle)
        }
        .sheet(isPresented: $showReport) {
            ReportSheet(handle: handle) { blocked in
                if blocked { dismiss() }
            }
        }
        .confirmationDialog("Block @\(handle)?",
                            isPresented: $confirmBlock,
                            titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    if (try? await API.shared.block(
                        user: handle, unblock: false)) != nil {
                        ToastCenter.shared.show("Blocked @\(handle)")
                        dismiss()
                    } else {
                        ToastCenter.shared.show(
                            "Could not block. Try again.")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They will not be able to message you. You can unblock in Settings.")
        }
        .sheet(isPresented: $showSongPicker) {
            ChatSongPicker(handle: handle, name: name) { track in
                // Bundle 184: sending clears the quote composer too.
                draft = ""
                withAnimation { replyingTo = nil }
                // Instant card; the 2.5s poll swaps in server truth.
                let card = ChatMessage(
                    from: me?.handle ?? session.me?.username ?? "you",
                    text: "", ts: Self.nowISO(), to: handle,
                    songTitle: track.title, songArtist: track.artist,
                    songVideoId: track.videoId,
                    songThumbnail: track.thumbnail, mineFlag: true)
                pending.append(card)
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    pending.removeAll { $0.id == card.id }
                    await refresh()
                }
            }
        }
        .onAppear { Navigation.shared.chatAppeared() }
        .onDisappear { Navigation.shared.chatDisappeared() }
        .task {
            onOpen?()
            await load()
            // Live sync: their messages land within ~2.5s while the
            // thread is open (was: load once, never again -- you had
            // to leave and re-enter to see a reply).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { break }
                await refresh()
            }
        }
    }

    /// Honest gate state (build 158): the server says this
    /// listener only accepts messages from people they follow,
    /// so no composer/share-song is offered at all instead of a
    /// send that 403s behind a generic retry toast. Thread stays
    /// readable; a follow-back unlocks via the poll in refresh().
    private var gateBanner: some View {
        Text(profile?.messageGate == "blocked"
             ? "You can't message \(name)."
             : "\(name) only accepts messages from people they follow. They don't follow you yet.")
            .font(.system(size: 14))
            .foregroundStyle(Theme.dim)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(Theme.bg)
            .accessibilityIdentifier("chat_gate_banner")
    }

    /// One honest failure path for send/retry: permanent server
    /// rejections show the server's own reason and get no retry;
    /// transport/5xx/429 keep tap-to-retry.
    private func markFailed(_ bubble: ChatMessage, error: Error) {
        pending.removeAll { $0.id == bubble.id }
        failed.append(bubble)
        if let apiError = error as? APIError, !apiError.isRetryable {
            failedPermanent.insert(bubble.id)
            ToastCenter.shared.show(apiError.localizedDescription)
            // Gate state may have changed under us: re-read it so
            // the banner replaces the composer right away.
            Task { profile = (try? await API.shared.socialUser(handle)) ?? profile }
        } else {
            ToastCenter.shared.show(
                "Message did not send — tap it to retry")
        }
    }

    private var composerBar: some View {
        VStack(spacing: 8) {
            if let replyingTo {
                HStack(spacing: 10) {
                    Rectangle().fill(Color.white).frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(replyName(for: replyingTo, quoting: true))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(replyingTo.previewText)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button { self.replyingTo = nil } label: {
                        WebIcon(name: .close, size: 16)
                            .foregroundStyle(Theme.dim)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityLabel("Cancel reply")
                    .accessibilityIdentifier("chat_quote_close")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.surfaceHi, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("chat_quote_bar")
            }
            HStack(spacing: 10) {
                // Share a song into this thread (card with like +
                // double-tap-to-like), same as Android's composer.
                Button { showSongPicker = true } label: {
                    WebIcon(name: .musical_notes, size: 22)
                        .foregroundStyle(Theme.text)
                        .frame(width: 48, height: 48)
                        .background(Theme.surfaceHi, in: Circle())
                }
                .buttonStyle(PlainHit())
                .accessibilityLabel("Share a song")
                .accessibilityIdentifier("chat_share_song")
                TextField("Message...", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .background(Theme.surfaceHi, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .accessibilityIdentifier("chat_composer")
                Button {
                    // Bundle 184: capture + clear the composer
                    // (draft AND quote bar) synchronously on tap,
                    // not inside the async send Task -- the quote
                    // reply composer stayed up after sending.
                    let text = draft.trimmingCharacters(
                        in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    let reply = replyingTo
                    draft = ""
                    withAnimation { replyingTo = nil }
                    Task { await send(text: text, reply: reply) }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 48, height: 48)
                        .background(
                            draft.trimmingCharacters(in: .whitespaces).isEmpty
                                ? Color.white.opacity(0.35) : Color.white,
                            in: Circle())
                }
                .buttonStyle(PlainHit())
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("chat_send")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        // Opaque composer strip: messages/search content must never
        // show through behind the pill while typing.
        .padding(.bottom, 2)
        .background(Theme.bg)
    }

    private func setReply(_ message: ChatMessage) {
        withAnimation { replyingTo = message }
        composerFocused = true
    }

    /// Name over a reply quote: "You" for mine, their display name
    /// for theirs, the raw handle when nothing better is known.
    private func replyName(for message: ChatMessage, quoting: Bool = false) -> String {
        let from = quoting ? message.from : (message.replyFrom ?? "")
        if from.isEmpty {
            return message.isMine(myKeys: myKeys) ? name : "You"
        }
        if myKeys.contains(from.lowercased()) { return "You" }
        if from.lowercased() == handle.lowercased() { return name }
        return from
    }

    private func load() async {
        messages = (try? await API.shared.chatMessages()) ?? messages
        me = (try? await API.shared.socialMe()) ?? me
        if profile == nil {
            profile = try? await API.shared.socialUser(handle)
        }
        loading = false
    }

    /// Poll refresh: messages only, never socialMe/profile (that
    /// sequential chain was why even your own message took ages).
    private func refresh() async {
        if let fresh = try? await API.shared.chatMessages() {
            messages = fresh
        }
        // While gated, re-check the gate on the same poll so a
        // follow-back unlocks the composer without leaving.
        if profile?.canMessage == false,
           let fresh = try? await API.shared.socialUser(handle) {
            profile = fresh
        }
    }

    private static func nowISO() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }

    private func send(text: String, reply: ChatMessage?) async {
        // Instant bubble: your message shows the moment you tap
        // send, not after POST + full reload + socialMe.
        let optimistic = ChatMessage(
            from: me?.handle ?? session.me?.username ?? "you",
            text: text, ts: Self.nowISO(), to: handle,
            replyTo: reply?.ts, replyText: reply?.previewText,
            replyFrom: reply?.from, mineFlag: true)
        pending.append(optimistic)
        do {
            let stored = try await API.shared.sendChat(
                text, to: handle, reply: reply)
            confirm(optimistic, stored: stored)
        } catch {
            // A server that rejects the reply keys still gets the
            // text -- but never re-POST a permanent rejection
            // (403 gate): that second 403 was pure noise.
            let retryable = (error as? APIError)?.isRetryable ?? true
            if reply != nil, retryable,
               let stored = try? await API.shared.sendChat(text, to: handle) {
                confirm(optimistic, stored: stored)
            } else {
                markFailed(optimistic, error: error)
            }
        }
    }

    /// Tap-to-retry a failed bubble: same text, fresh bubble.
    private func retry(_ message: ChatMessage) async {
        failed.removeAll { $0.id == message.id }
        failedPermanent.remove(message.id)
        let optimistic = ChatMessage(
            from: message.from, text: message.text,
            ts: Self.nowISO(), to: handle,
            replyTo: message.replyTo, replyText: message.replyText,
            replyFrom: message.replyFrom, mineFlag: true)
        pending.append(optimistic)
        do {
            let stored = try await API.shared.sendChat(
                message.text, to: handle)
            confirm(optimistic, stored: stored)
        } catch {
            markFailed(optimistic, error: error)
        }
    }

    /// Swap the optimistic bubble for the server's stored copy
    /// (deduped against a poll that may already have brought it).
    private func confirm(_ optimistic: ChatMessage, stored: ChatMessage?) {
        pending.removeAll { $0.id == optimistic.id }
        if let stored, !messages.contains(where: { $0.id == stored.id }) {
            messages.append(stored)
        } else if stored == nil {
            Task { await refresh() }
        }
    }
}

/// One bubble + its time underneath. Own: white, right, black text.
/// Other: grey, left, white text. Reply quote sits inside the top
/// of the bubble; a song message renders as a tappable song card.
/// Long-press or swipe sideways to reply.
struct ChatBubble: View {
    let message: ChatMessage
    let mine: Bool
    let replyName: String
    var onReply: () -> Void = {}
    var failed: Bool = false
    var failedPermanent: Bool = false
    var onRetry: () -> Void = {}
    @State private var dragX: CGFloat = 0
    @State private var showReport = false

    var body: some View {
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 56) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                bubble
                if failed, failedPermanent {
                    Text("Not sent")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("chat_failed_permanent")
                } else if failed {
                    Button { onRetry() } label: {
                        Text("Not sent · Tap to retry")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("chat_failed_retry")
                } else if let date = message.date {
                    Text(ChatTime.clock(date))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                        .padding(.horizontal, 4)
                }
            }
            if !mine { Spacer(minLength: 56) }
        }
        .offset(x: dragX)
        .gesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    if abs(value.translation.width) > abs(value.translation.height) {
                        dragX = min(max(value.translation.width, -72), 72)
                    }
                }
                .onEnded { value in
                    if abs(value.translation.width) > 56 { onReply() }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        dragX = 0
                    }
                }
        )
        .contextMenu {
            Button { onReply() } label: { Text("Reply") }
            if !mine {
                Button { showReport = true } label: {
                    Text("Report message")
                }
                .accessibilityIdentifier("bubble_report")
            }
        }
        .sheet(isPresented: $showReport) {
            ReportSheet(handle: message.from,
                        messageId: message.serverId)
        }
        .accessibilityIdentifier("thread_bubble")
    }

    @ViewBuilder
    private var bubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if message.hasReply {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(mine ? Color.black : Color.white)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(replyName)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(mine ? .black : Theme.text)
                            .lineLimit(1)
                        Text(message.replyText ?? "")
                            .font(.system(size: 13))
                            .foregroundStyle(mine ? Color.black.opacity(0.6) : Theme.dim)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    mine ? Color.black.opacity(0.08) : Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if message.hasSong {
                songCard
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 16))
                    .foregroundStyle(mine ? .black : Theme.text)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            mine ? Color.white : Theme.surfaceHi,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var songCard: some View {
        SongCardRow(track: message.songTrack,
                    title: message.songTitle ?? "Song",
                    artist: message.songArtist ?? "",
                    artwork: message.songThumbnail.flatMap { API.mediaURL($0) }
                        ?? message.songVideoId.flatMap {
                            $0.isEmpty ? nil : API.artURL(videoId: $0, size: 256)
                        },
                    onDark: !mine)
            .frame(width: 248)
    }
}

/// A song card with a like button and double-tap-to-like (heart
/// burst). Single tap plays; double tap likes (never unlikes --
/// the heart button is the toggle). Shared by chat song bubbles
/// and the inbox note sheet.
struct SongCardRow: View {
    let track: Track?
    let title: String
    let artist: String
    var artwork: URL? = nil
    var onDark: Bool = true
    @State private var library = LibraryState.shared
    @State private var burst = false

    private var liked: Bool { track.map { library.isLiked($0) } ?? false }
    private var fg: Color { onDark ? Theme.text : .black }
    private var sub: Color { onDark ? Theme.dim : Color.black.opacity(0.6) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(onDark ? Color.white.opacity(0.12)
                                 : Color.black.opacity(0.08))
                    .frame(width: 52, height: 52)
                if let artwork {
                    Artwork(url: artwork)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    WebIcon(name: .musical_notes, size: 24)
                        .foregroundStyle(fg)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                if !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 14))
                        .foregroundStyle(sub)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button {
                guard let track else { return }
                Task { await library.toggleLike(track) }
            } label: {
                WebIcon(name: liked ? .heart : .heart_outline, size: 22)
                    .foregroundStyle(fg)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("song_card_like")
            .accessibilityLabel(liked ? "Unlike \(title)" : "Like \(title)")
        }
        .contentShape(Rectangle())
        .overlay {
            if burst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .gesture(
            TapGesture(count: 2).exclusively(before: TapGesture())
                .onEnded { value in
                    switch value {
                    case .first:
                        doubleTapLike()
                    case .second:
                        if let track, track.isPlayable {
                            Player.shared.playSingle(track)
                        }
                    }
                }
        )
        .accessibilityIdentifier("thread_song_card")
        .accessibilityLabel("\(title) by \(artist)")
    }

    private func doubleTapLike() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) {
            burst = true
        }
        Haptics.light()
        if let track, !library.isLiked(track) {
            Task { await library.toggleLike(track) }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeOut(duration: 0.25)) { burst = false }
        }
    }
}

/// Pick a song to share into this chat: what's playing now, your
/// liked songs, or search. Tap sends the card straight into the
/// thread -- no extra confirm step.
struct ChatSongPicker: View {
    let handle: String
    var name: String = ""
    var onSent: (Track) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var player = Player.shared
    @State private var query = ""
    @State private var results: [Track] = []
    @State private var liked: [Track] = []
    @State private var searching = false
    @State private var sendingId: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    TextField("Search songs", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Theme.surface,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityIdentifier("share_song_search")
                        .onChange(of: query) { _, q in search(q) }
                        .padding(.bottom, 10)
                    if let error {
                        Text(error).font(.system(size: 13))
                            .foregroundStyle(Theme.dim)
                            .padding(.bottom, 8)
                    }
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        if let current = player.current {
                            sectionTitle("Now playing")
                            row(current)
                        }
                        if !liked.isEmpty {
                            sectionTitle("Liked songs")
                            ForEach(liked) { row($0) }
                        }
                        if player.current == nil && liked.isEmpty {
                            Text("Search for a song to share.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.dim)
                                .padding(.top, 12)
                        }
                    } else if searching {
                        WavyLoader().padding(.top, 24).centeredLoader()
                    } else if results.isEmpty {
                        Text("No songs found.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.dim)
                            .padding(.top, 12)
                    } else {
                        ForEach(results) { row($0) }
                    }
                }
                .padding(16)
            }
            .screenBackground()
            .navigationTitle(name.isEmpty ? "Share a song"
                                          : "Share with \(name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            // /likes returns oldest liked first (same server order
            // as the Liked Songs page); share picker shows the most
            // recently liked first, like the page (build 165).
            .task { liked = PlaylistView.displayOrder(
                (try? await API.shared.likedTracks()) ?? [],
                isLiked: true) }
        }
        .preferredColorScheme(.dark)
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t.uppercased())
            .font(.system(size: 11, weight: .semibold)).tracking(0.8)
            .foregroundStyle(Theme.dim)
            .padding(.top, 10).padding(.bottom, 4)
    }

    private func row(_ track: Track) -> some View {
        Button { send(track) } label: {
            HStack(spacing: 12) {
                Artwork(url: track.artURL(size: 160))
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 10,
                                                style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text).lineLimit(1)
                    Text(track.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                if sendingId == track.id {
                    WavyLoader()
                } else {
                    WebIcon(name: .musical_notes, size: 18)
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainHit())
        .disabled(sendingId != nil)
        .accessibilityIdentifier("share_song_row_\(track.videoId ?? track.id)")
    }

    private func search(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { results = []; searching = false; return }
        searching = true
        Task {
            let payload = try? await API.shared.search(trimmed, similar: false)
            // A slower earlier query must not overwrite a newer one.
            guard query.trimmingCharacters(in: .whitespaces) == trimmed
            else { return }
            results = (payload?.results ?? []).filter { $0.isPlayable }
            searching = false
        }
    }

    private func send(_ track: Track) {
        sendingId = track.id
        error = nil
        Task {
            do {
                try await API.shared.sendChatSong(track, to: handle)
                ToastCenter.shared.show("Song shared")
                onSent(track)
                dismiss()
            } catch {
                // Same gate, same honesty: show the server reason
                // for a permanent rejection, generic only otherwise.
                if let apiError = error as? APIError, !apiError.isRetryable {
                    self.error = apiError.localizedDescription
                } else {
                    self.error = "Could not share that song. Try again."
                }
                sendingId = nil
            }
        }
    }
}

/// Tapping an inbox note (yours or a friend's) opens this small
/// popup: cover with the lyric line across its bottom when the
/// track has lyrics, title/artist, like button, double-tap the
/// art to like (heart burst), and a way through to their profile
/// -- or, on your own note, Change song (the composer). The song
/// PREVIEWS from its best part on Player's separate preview
/// player while the popup is up; the listener's current song is
/// paused, never replaced, their queue is untouched, and closing
/// the popup stops the preview and resumes their song.
struct SongNoteSheet: View {
    let note: FriendNote
    var onChangeSong: (() -> Void)? = nil
    @State private var library = LibraryState.shared
    @State private var player = Player.shared
    @State private var burst = false
    @State private var previewPaused = false
    @State private var lyricLines: [(start: Double, text: String)] = []
    @State private var noteLiked: Bool? = nil
    @State private var noteLikeCount: Int? = nil
    @State private var plainLyrics: String?
    @Environment(\.dismiss) private var dismiss

    private var track: Track? { note.track }
    // Heart = like the NOTE (bundle190), not the library song.
    private var liked: Bool { noteLiked ?? note.likedByMe }
    private var likeCount: Int { noteLikeCount ?? note.likeCount }
    private var isOwn: Bool { note.isSelf == true }
    private var isCurrent: Bool {
        guard let track, let current = player.current else { return false }
        return current.id == track.id
            || (track.videoId != nil && current.videoId == track.videoId)
    }
    private var isPlayingThis: Bool {
        track?.isPlayable == true && !previewPaused
    }

    /// The line across the bottom of the art: the synced line being
    /// sung while this song plays (Player already tracks it for the
    /// lock screen), else the timed line at the playhead, else the
    /// first lyric line. Nil when the track has no lyrics -- then
    /// the art stays clean, no placeholder text.
    private var lyricOverlay: String? {
        // Beneath the clip (bundle190): line being sung in the
        // chosen part, from the preview clock.
        if !lyricLines.isEmpty, player.previewTrackId != nil {
            let pos = player.previewPositionSeconds
            if let line = lyricLines.last(where: { pos >= $0.start })?.text,
               !line.isEmpty { return line }
        }
        if isCurrent, let line = player.currentLyricLine,
           !line.trimmingCharacters(in: .whitespaces).isEmpty {
            return line
        }
        if let first = lyricLines.first(where: {
            !$0.text.trimmingCharacters(in: .whitespaces).isEmpty
        }) { return first.text }
        let plain = (plainLyrics ?? "")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return plain.isEmpty ? nil : plain.prefix(2).joined(separator: "\n")
    }

    /// Play/pause here is the PREVIEW's, never the queue's:
    /// holding the preview leaves the paused current song and
    /// its queue exactly where they were.
    private func togglePlay() {
        guard let track, track.isPlayable else { return }
        previewPaused.toggle()
        player.setSongPreviewHeld(previewPaused)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    ChatAvatar(name: note.displayName, picture: note.picture, size: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.displayName)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.text).lineLimit(1)
                        Text("@\(note.handle)")
                            .font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 0)
                }
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Theme.surfaceHi)
                    if let url = note.songArtwork {
                        Artwork(url: url)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        WebIcon(name: .musical_notes, size: 64)
                            .foregroundStyle(Theme.dim)
                    }
                    if burst {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 84, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.5), radius: 14, y: 4)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 264)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
                .gesture(
                    TapGesture(count: 2).exclusively(before: TapGesture())
                        .onEnded { value in
                            switch value {
                            case .first: doubleTapLike()
                            case .second: togglePlay()
                            }
                        }
                )
                .accessibilityIdentifier("note_card_artwork")
                VStack(spacing: 4) {
                    Text(note.hasSong
                         ? (note.title.isEmpty ? "Song" : note.title)
                         : note.text)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center).lineLimit(2)
                    if note.hasSong, !note.artist.isEmpty {
                        Text(note.artist)
                            .font(.system(size: 16)).foregroundStyle(Theme.dim)
                            .lineLimit(1)
                    }
                    if let lyricOverlay {
                        Text(lyricOverlay)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.center).lineLimit(3)
                            .padding(.top, 8)
                            .accessibilityIdentifier("note_lyrics_beneath")
                    }
                    if let cs = note.clipStartMs, let cd = note.clipDurationMs {
                        Text("Clip \(cs / 60000):\(String(format: "%02d", (cs / 1000) % 60)) · \(cd / 1000)s")
                            .font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                }
                Spacer(minLength: 8)
                if note.hasSong {
                HStack(spacing: 20) {
                    Button { togglePlay() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                            Text(isPlayingThis ? "Pause preview" : "Play preview")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 26).padding(.vertical, 13)
                        .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("note_card_play")
                    Button { toggleNoteLike() } label: {
                        HStack(spacing: 6) {
                            WebIcon(name: liked ? .heart : .heart_outline, size: 26)
                                .foregroundStyle(Theme.text)
                            if likeCount > 0 {
                                Text("\(likeCount)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                            }
                        }
                        .frame(minWidth: 50, minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainHit())
                    .disabled(isOwn)
                    .accessibilityIdentifier("note_card_like")
                    .accessibilityLabel(isOwn ? "\(likeCount) likes on your note"
                                              : (liked ? "Unlike note" : "Like note"))
                }
                }
                if let onChangeSong {
                    Button { onChangeSong() } label: {
                        Text("Change song")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(PlainHit())
                    .accessibilityIdentifier("note_change_song")
                } else {
                    NavigationLink { OtherProfileView(handle: note.handle) } label: {
                        Text("View profile")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }
                    .accessibilityIdentifier("note_card_profile")
                }
            }
            .padding(.horizontal, 20).padding(.top, 16)
            .padding(.bottom, 24)
            .screenBackground()
            .navigationTitle(note.hasSong ? "Shared song" : "Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await library.refresh()
                // Lyrics for the art overlay, through the shared
                // availability cache (the player warms it too).
                guard let track, let vid = track.videoId else { return }
                await LyricsAvailability.shared.check(track: track)
                var payload = LyricsAvailability.shared.payload(
                    for: vid, translate: nil, meanings: false)
                if payload == nil {
                    payload = try? await API.shared.lyrics(
                        videoId: vid, title: track.title,
                        artist: track.artist,
                        durationMs: track.durationMs ?? 0)
                }
                guard let payload, payload.available else { return }
                lyricLines = payload.lines
                    .map { (start: $0.startMs / 1000.0, text: $0.text) }
                    .sorted { $0.start < $1.start }
                plainLyrics = payload.plain
            }
        }
        // A small popup, not a full-screen takeover.
        .presentationDetents([.large]) // dock stationed needs full height
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("note_card_sheet")
        .onAppear {
            previewPaused = false
            if let track, track.isPlayable {
                player.startSongPreview(
                    track: track,
                    clipStart: note.clipStartMs.map { Double($0) / 1000 },
                    clipDuration: note.clipDurationMs.map { Double($0) / 1000 })
            }
        }
        .onDisappear {
            // Close, swipe-down, Change song, or pushing their
            // profile: stop the preview and resume the song that
            // was playing before the popup opened.
            player.stopSongPreview()
        }
    }

    private func toggleNoteLike() {
        guard !isOwn else { return }
        let want = !liked
        noteLiked = want
        noteLikeCount = max(0, likeCount + (want ? 1 : -1))
        Task {
            if let r = try? await API.shared.likeNote(handle: note.handle, like: want) {
                noteLiked = r.liked; noteLikeCount = r.count
            } else {
                noteLiked = !want
                noteLikeCount = max(0, likeCount + (want ? -1 : 1))
            }
        }
    }

    private func doubleTapLike() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) {
            burst = true
        }
        Haptics.light()
        if !isOwn, !liked { toggleNoteLike() }
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeOut(duration: 0.25)) { burst = false }
        }
    }
}

// MARK: - Bundle190: choose the part of the song (max 30s)

/// Clip picker for a song note: drag the window on the timeline
/// to choose the part, duration slider 5-30s, tap a lyric line
/// to start there, preview plays exactly the clip. Lyrics in
/// the window show beneath, synced while previewing.
struct NoteClipPicker: View {
    let track: Track
    @Binding var start: Double
    @Binding var duration: Double
    @State private var player = Player.shared
    @State private var lyricLines: [(start: Double, text: String)] = []
    @State private var previewing = false

    private var total: Double {
        max(30, Double(track.durationMs ?? 180_000) / 1000)
    }
    private var maxStart: Double { max(0, total - duration) }
    private func fmt(_ s: Double) -> String {
        String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
    }
    private var windowLyrics: [(start: Double, text: String)] {
        lyricLines.filter { $0.start >= start - 0.5 && $0.start < start + duration }
    }
    private var activeLine: String? {
        guard previewing else { return nil }
        let pos = player.previewPositionSeconds
        return lyricLines.last { pos >= $0.start }?.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Choose the part").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text("\(fmt(start)) – \(fmt(start + duration)) · \(Int(duration))s")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.dim)
                    .accessibilityIdentifier("note_clip_range")
            }
            // Timeline with draggable clip window + lyric ticks.
            GeometryReader { geo in
                let w = geo.size.width
                let x = w * CGFloat(start / total)
                let winW = max(28, w * CGFloat(duration / total))
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 10).fill(Theme.surface)
                    // Bundle195 waveform bars (deterministic per
                    // song, lyric-density shaped); selection in
                    // THEMIS accent, not IG gradient.
                    ForEach(0..<72, id: \.self) { i in
                        let frac = Double(i) / 72
                        let seed = abs(sin(Double(track.id.hashValue % 997) + Double(i) * 1.7))
                        let density = lyricLines.contains { abs($0.start / total - frac) < 0.03 } ? 1.0 : 0.55
                        let inWindow = frac * total >= start && frac * total < start + duration
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(inWindow ? Theme.accent : Color.white.opacity(0.35))
                            .frame(width: 3, height: 8 + 34 * seed * density)
                            .offset(x: w * CGFloat(frac))
                    }
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Theme.accent, lineWidth: 2)
                        .frame(width: winW)
                        .offset(x: min(x, w - winW))
                    if previewing {
                        Rectangle().fill(Color.white)
                            .frame(width: 2)
                            .offset(x: w * CGFloat(min(player.previewPositionSeconds, total) / total))
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let frac = Double(v.location.x / w)
                    start = min(max(0, frac * total - duration / 2), maxStart)
                })
            }
            .frame(height: 52)
            .accessibilityIdentifier("note_clip_timeline")
            HStack(spacing: 12) {
                Text("Length").font(.system(size: 13)).foregroundStyle(Theme.dim)
                    .frame(width: 52, alignment: .leading)
                Slider(value: $duration, in: 5...30, step: 1)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("note_clip_duration")
                Text("\(Int(duration))s").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 36, alignment: .trailing)
                    .monospacedDigit()
            }
            .onChange(of: duration) { _, _ in start = min(start, maxStart) }
            Button {
                if previewing {
                    player.stopSongPreview(owner: .note); previewing = false
                } else {
                    previewing = true
                    player.startSongPreview(track: track, owner: .note,
                                            clipStart: start, clipDuration: duration)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: previewing ? "stop.fill" : "play.fill")
                    Text(previewing ? "Stop" : "Preview clip")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Theme.text)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainHit())
            .accessibilityIdentifier("note_clip_preview")
            // Lyrics beneath the clip, synced in preview; tap a
            // line to start the clip there.
            if !windowLyrics.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(windowLyrics.prefix(6).enumerated()), id: \.offset) { _, line in
                        Button { start = min(line.start, maxStart) } label: {
                            Text(line.text)
                                .font(.system(size: 15,
                                              weight: line.text == activeLine ? .bold : .regular))
                                .foregroundStyle(line.text == activeLine ? Theme.text : Theme.dim)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 34,
                                       alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainHit())
                    }
                }
                .accessibilityIdentifier("note_clip_lyrics")
            }
        }
        .task(id: track.id) {
            lyricLines = []
            guard let vid = track.videoId else { return }
            if let payload = try? await API.shared.lyrics(
                videoId: vid, title: track.title, artist: track.artist,
                durationMs: track.durationMs ?? 0), payload.available {
                lyricLines = payload.lines
                    .map { (start: $0.startMs / 1000.0, text: $0.text) }
                    .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
                    .sorted { $0.start < $1.start }
            }
        }
        .onDisappear {
            if previewing { player.stopSongPreview(owner: .note) }
        }
    }
}
