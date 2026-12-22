import SwiftUI

struct PrivacySettingsView: View {
    @State private var showRecent = true
    @State private var showFollows = true
    @State private var showActivity = true
    @State private var privateAccount = false
    @State private var ghost = false
    @State private var hideLists = false
    @State private var blocked: [String] = []
    @State private var messagesEveryone = false
    @State private var messagesLoaded = false

    var body: some View {
        List {
            Section("Account") {
                Toggle("Private account", isOn: $privateAccount).toggleStyle(BWToggleStyle())
                Toggle("Ghost listening", isOn: $ghost).toggleStyle(BWToggleStyle())
                Text("Ghost stays on until you turn it off. Friends see no activity.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Section("Profile visibility") {
                Toggle("Show recent songs", isOn: $showRecent).toggleStyle(BWToggleStyle())
                Toggle("Show artists & people I follow", isOn: $showFollows).toggleStyle(BWToggleStyle())
                Toggle("Show my activity to friends", isOn: $showActivity).toggleStyle(BWToggleStyle())
                Toggle("Hide follower lists", isOn: $hideLists).toggleStyle(BWToggleStyle())
            }
            Section("Messages") {
                Toggle("Accept messages from everyone", isOn: $messagesEveryone)
                    .toggleStyle(BWToggleStyle())
                    .accessibilityIdentifier("privacy_messages_everyone")
                Text(messagesEveryone
                     ? "Anyone on THEMIS can message you."
                     : "Only people you follow can message you.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            Section("Blocked") {
                if blocked.isEmpty {
                    Text("Nobody blocked. Block from a chat or profile.")
                        .foregroundStyle(Theme.dim)
                }
                ForEach(blocked, id: \.self) { name in
                    HStack { Text("@\(name)"); Spacer()
                        Button("Unblock") { Task { await unblock(name) } } }
                }
            }
        }
        .navigationTitle("Privacy")
        .task { await load() }
        .onChange(of: showRecent) { _, v in save("show_recent", v) }
        .onChange(of: showFollows) { _, v in save("show_follows", v) }
        .onChange(of: showActivity) { _, v in save("show_activity", v) }
        .onChange(of: privateAccount) { _, v in save("private_account", v) }
        .onChange(of: ghost) { _, v in save("ghost", v) }
        .onChange(of: hideLists) { _, v in save("hide_lists", v) }
        .onChange(of: messagesEveryone) { _, v in
            // Guard the load() assignment: only user flips save.
            guard messagesLoaded else { return }
            Task { try? await API.shared.setPrivacy(
                ["messages": v ? "everyone" : "followers"]) }
        }
    }
    private func save(_ k: String, _ v: Bool) { Task { try? await API.shared.setPrivacy([k: v]) } }
    private func load() async {
        if let p = try? await API.shared.privacy() {
            showRecent = p.privacy.showRecent; showFollows = p.privacy.showFollows
            showActivity = p.privacy.showActivity; privateAccount = p.privacy.privateAccount
            ghost = p.privacy.ghost; hideLists = p.privacy.hideLists; blocked = p.blocked
            messagesEveryone = p.privacy.messages == "everyone"
            messagesLoaded = true
        }
    }
    private func unblock(_ name: String) async {
        blocked = (try? await API.shared.block(user: name, unblock: true)) ?? blocked
    }
}
