import SwiftUI

struct ChatMessage: Codable, Identifiable {
    var id: String { ts + from + text }
    let from: String
    let text: String
    let ts: String
}

struct ChatView: View {
    @State private var messages: [ChatMessage] = []
    @State private var draft = ""
    @State private var loading = true
    @State private var notes: [FriendNote] = []

    var body: some View {
        VStack(spacing: 0) {
            if !notes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(notes) { n in
                            NavigationLink { OtherProfileView(handle: n.handle) } label: {
                                VStack(spacing: 4) {
                                    Circle().fill(Theme.surfaceHi).frame(width: 48, height: 48)
                                        .overlay(Text(String(n.displayName.prefix(1)).uppercased()).foregroundStyle(Theme.text))
                                    Text(n.title.isEmpty ? n.text : n.title).font(.system(size: 10)).foregroundStyle(Theme.dim).lineLimit(1)
                                }.frame(width: 68)
                            }
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 8)
                }
            }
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
    }

    private func load() async {
        messages = (try? await API.shared.chatMessages()) ?? []
        notes = (try? await API.shared.friendNotes()) ?? []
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
