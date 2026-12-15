import SwiftUI

struct PrivacySettingsView: View {
    @AppStorage("privacy.showRecent") private var showRecent = true
    @AppStorage("privacy.showFollows") private var showFollows = true
    @AppStorage("privacy.showActivity") private var showActivity = true
    @State private var blocked: [String] = []
    @State private var blockName = ""

    var body: some View {
        List {
            Section("Profile visibility") {
                Toggle("Show recent songs", isOn: $showRecent)
                Toggle("Show artists & people I follow", isOn: $showFollows)
                Toggle("Show my activity to friends", isOn: $showActivity)
            }
            .onChange(of: showRecent) { _, _ in save() }
            .onChange(of: showFollows) { _, _ in save() }
            .onChange(of: showActivity) { _, _ in save() }
            Section("Blocked") {
                ForEach(blocked, id: \.self) { name in
                    HStack { Text(name); Spacer()
                        Button("Unblock") { Task { await block(name, unblock: true) } } }
                }
                HStack {
                    TextField("Username to block", text: $blockName)
                    Button("Block") { Task { await block(blockName, unblock: false); blockName = "" } }
                }
            }
        }
        .navigationTitle("Privacy")
        .task { await load() }
    }

    private func save() {
        Task { try? await API.shared.setPrivacy(showRecent: showRecent, showFollows: showFollows, showActivity: showActivity) }
    }
    private func load() async {
        if let p = try? await API.shared.privacy() {
            showRecent = p.privacy.showRecent; showFollows = p.privacy.showFollows
            showActivity = p.privacy.showActivity; blocked = p.blocked
        }
    }
    private func block(_ name: String, unblock: Bool) async {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        blocked = (try? await API.shared.block(user: n, unblock: unblock)) ?? blocked
    }
}
