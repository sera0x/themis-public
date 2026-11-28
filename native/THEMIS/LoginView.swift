import SwiftUI

struct LoginView: View {
    @State private var session = Session.shared
    @State private var username = ""
    @State private var password = ""
    @FocusState private var focus: Field?

    private enum Field { case user, pass }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)

            Text("THEMIS")
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.text)
                .padding(.bottom, 6)
            Text("Your own listening, ranked.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.dim)
                .padding(.bottom, 36)

            field("Username", text: $username, secure: false)
                .focused($focus, equals: .user)
                .submitLabel(.next)
                .onSubmit { focus = .pass }
            field("Password", text: $password, secure: true)
                .focused($focus, equals: .pass)
                .submitLabel(.go)
                .onSubmit { submit() }

            if let error = session.error {
                Text(error)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.39))
                    .padding(.top, 12)
            }

            Button(action: submit) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.accent)
                    if session.signingIn {
                        ProgressView().tint(Theme.bg)
                    } else {
                        Text("Sign in")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.bg)
                    }
                }
                .frame(height: 50)
            }
            .disabled(username.isEmpty || password.isEmpty || session.signingIn)
            .opacity(username.isEmpty || password.isEmpty ? 0.5 : 1)
            .padding(.top, 24)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .screenBackground()
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, secure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.dim)
            Group {
                if secure {
                    SecureField("", text: text)
                } else {
                    TextField("", text: text)
                        .textInputAutocapitalization(.never)
                }
            }
            .textContentType(secure ? .password : .username)
            .autocorrectionDisabled()
            .font(.system(size: 16))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
            )
        }
        .padding(.bottom, 14)
    }

    private func submit() {
        guard !username.isEmpty, !password.isEmpty else { return }
        focus = nil
        Task { await session.signIn(username: username, password: password) }
    }
}
