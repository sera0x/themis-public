import SwiftUI

struct ChatMessage: Codable, Identifiable {
    var id: String { ts + from + text }
    let from: String
    let text: String
    let ts: String
}

/// Inbox. Top is the Instagram-style notes tray: your bubble first
/// (tap to set your song/line), then mutuals' bubbles over their
/// avatars. Notes live here, not on the profile -- the profile bubble
/// is Now Playing only.
struct ChatView: View {
    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var loading = true
    @State private var notes: [FriendNote] = []
    @State private var me: SocialProfile?
    @State private var session = Session.shared
    @State private var player = Player.shared
    @State private var showComposer = false
    @State private var noteDraft = ""

    private var myNote: FriendNote? { notes.first { $0.isSelf == true } }
    private var others: [FriendNote] { notes.filter { $0.isSelf != true } }
    private var myName: String {
        session.me?.displayName ?? me?.displayName ?? session.me?.username ?? "You"
    }
    private var myPicture: String { session.me?.picture ?? me?.picture ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            notesTray
            Divider().overlay(Theme.hairline)
            if loading {
                Spacer(); WavyLoader(); Spacer()
            } else if messages.isEmpty {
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
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(messages) { m in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.from).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.dim)
                                    Text(m.text).font(.system(size: 15)).foregroundStyle(Theme.text)
                                        .padding(10)
                                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                                }.id(m.id)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        Task { _ = try? await API.shared.block(user: m.from, unblock: false); await load() }
                                    } label: { Text("Block \(m.from)") }
                                }
                            }
                        }.padding(16)
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
            }
            HStack(spacing: 10) {
                TextField("Message", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button("Send") { Task { await send() } }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(12)
        }
        .navigationTitle("Messages")
        .task { await load() }
        .sheet(isPresented: $showComposer) { composer }
    }

    private var notesTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 6) {
                // Yours first, always -- empty bubble invites a tap.
                Button {
                    noteDraft = myNote?.text ?? ""
                    showComposer = true
                } label: {
                    AvatarBubble(
                        bubble: bubbleText(myNote) ?? "Share a song…",
                        bubbleSub: bubbleSub(myNote),
                        name: "Your note",
                        picture: myPicture,
                        dimBubble: myNote == nil)
                }
                .buttonStyle(PlainHit())
                ForEach(others) { n in
                    NavigationLink { OtherProfileView(handle: n.handle) } label: {
                        AvatarBubble(
                            bubble: bubbleText(n) ?? n.displayName,
                            bubbleSub: bubbleSub(n),
                            name: n.displayName,
                            picture: n.picture)
                    }
                    .buttonStyle(PlainHit())
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }

    /// Bubble carries the line if there is one, else the song.
    private func bubbleText(_ n: FriendNote?) -> String? {
        guard let n else { return nil }
        if !n.text.isEmpty { return n.text }
        if !n.title.isEmpty { return "♪ \(n.title)" }
        return nil
    }
    private func bubbleSub(_ n: FriendNote?) -> String {
        guard let n, !n.text.isEmpty, !n.title.isEmpty else { return "" }
        return "♪ \(n.title)"
    }

    private var composer: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                AvatarBubble(
                    bubble: noteDraft.isEmpty
                        ? (player.current.map { "♪ \($0.displayTitle)" } ?? "Share a song…")
                        : noteDraft,
                    name: myName,
                    picture: myPicture,
                    dimBubble: noteDraft.isEmpty && player.current == nil)
                    .frame(maxWidth: .infinity)
                TextField("Say it in a line…", text: $noteDraft, axis: .vertical)
                    .lineLimit(1...3)
                    .foregroundStyle(Theme.text)
                    .padding(12)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                if let track = player.current {
                    Text("♪ \(track.displayTitle) — \(track.displayArtist)")
                        .font(.system(size: 13)).foregroundStyle(Theme.dim)
                }
                Text("Mutuals see it in their inbox for 24 hours.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
                Spacer()
            }
            .padding(20)
            .screenBackground()
            .navigationTitle("Your note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showComposer = false }
                }
                if myNote != nil {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("Clear", role: .destructive) {
                            Task {
                                try? await API.shared.clearNote()
                                showComposer = false
                                await load()
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") {
                        Task {
                            try? await API.shared.setNote(
                                text: noteDraft.trimmingCharacters(in: .whitespaces),
                                track: player.current)
                            showComposer = false
                            await load()
                        }
                    }
                    .disabled(noteDraft.trimmingCharacters(in: .whitespaces).isEmpty
                              && player.current == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func load() async {
        messages = (try? await API.shared.chatMessages()) ?? []
        notes = (try? await API.shared.friendNotes()) ?? []
        me = try? await API.shared.socialMe()
        loading = false
    }
    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        draft = ""
        try? await API.shared.sendChat(text)
        await load()
    }
}
