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
    @State private var session = Session.shared

    var body: some View {
        VStack(spacing: 0) {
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
                        }
                    }.padding(16)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            HStack(spacing: 10) {
                TextField("Message", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button("Send") { Task { await send() } }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(12)
        }
        .navigationTitle("Chat")
        .task { await load() }
    }

    private func load() async {
        messages = (try? await API.shared.chatMessages()) ?? []
    }
    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        draft = ""
        try? await API.shared.sendChat(text)
        await load()
    }
}
