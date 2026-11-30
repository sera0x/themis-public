import SwiftUI
import AuthenticationServices

/// Same three doors as the web sign-in page: a one-time code by email (the
/// default), Google, and the older username/password form tucked away for
/// accounts that still have one.
struct LoginView: View {
    @State private var session = Session.shared
    @State private var config: AuthConfig?
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var googleBusy = false
    @State private var sendingCode = false
    @State private var usePassword = false
    @State private var username = ""
    @State private var password = ""
    @State private var notice: String?
    @FocusState private var focus: Field?

    private enum Field { case email, code, user, pass }

    private var busy: Bool { session.signingIn || googleBusy || sendingCode }

    private var emailLooksValid: Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = trimmed.firstIndex(of: "@"), at != trimmed.startIndex else { return false }
        let host = trimmed[trimmed.index(after: at)...]
        return host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 60)

                Text("THEMIS")
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.text)
                    .padding(.bottom, 6)
                Text("Your own listening, ranked.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.dim)
                    .padding(.bottom, 28)

                if let notice, !notice.isEmpty {
                    Text(notice)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                        .padding(.bottom, 16)
                }

                if config?.google == true {
                    googleButton
                        .padding(.bottom, 18)
                }

                if usePassword {
                    passwordForm
                } else {
                    emailForm
                }

                if let error = session.error, !error.isEmpty {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.39))
                        .padding(.top, 14)
                }

                Button(action: toggleMode) {
                    Text(usePassword ? "Use an email code instead" : "Use username & password")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.dim)
                }
                .buttonStyle(PlainHit())
                .padding(.top, 22)
                .disabled(busy)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .task {
            if config == nil { config = try? await API.shared.authConfig() }
        }
    }

    // MARK: - Email code

    @ViewBuilder
    private var emailForm: some View {
        if codeSent {
            Text("We sent a 6-digit code to \(email.trimmingCharacters(in: .whitespaces)).")
                .font(.system(size: 13))
                .foregroundStyle(Theme.dim)
                .padding(.bottom, 16)
                .fixedSize(horizontal: false, vertical: true)

            field("Code", text: $code, secure: false, keyboard: .numberPad, contentType: .oneTimeCode)
                .focused($focus, equals: .code)
                .submitLabel(.go)
                .onSubmit(verify)

            primaryButton("Verify", enabled: code.trimmingCharacters(in: .whitespaces).count >= 4, action: verify)

            HStack(spacing: 18) {
                Button("Send a new code", action: sendCode)
                    .disabled(busy)
                Button("Back", action: resetCode)
                    .disabled(busy)
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.dim)
            .buttonStyle(PlainHit())
            .padding(.top, 18)
        } else {
            field("Email", text: $email, secure: false, keyboard: .emailAddress, contentType: .emailAddress)
                .focused($focus, equals: .email)
                .submitLabel(.send)
                .onSubmit(sendCode)

            primaryButton("Email me a code", enabled: emailLooksValid, action: sendCode)
        }
    }

    private func sendCode() {
        guard emailLooksValid, !busy else { return }
        focus = nil
        notice = nil
        session.error = nil
        sendingCode = true
        Task {
            defer { sendingCode = false }
            do {
                try await API.shared.startEmailCode(email: email.trimmingCharacters(in: .whitespacesAndNewlines))
                codeSent = true
                code = ""
                focus = .code
            } catch {
                session.error = error.localizedDescription
            }
        }
    }

    private func verify() {
        guard !busy, !code.isEmpty else { return }
        focus = nil
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let entered = code.trimmingCharacters(in: .whitespaces)
        Task { await session.signIn(email: address, code: entered) }
    }

    private func resetCode() {
        session.error = nil
        notice = nil
        codeSent = false
        code = ""
        focus = .email
    }

    // MARK: - Password fallback

    @ViewBuilder
    private var passwordForm: some View {
        field("Username", text: $username, secure: false, keyboard: .default, contentType: .username)
            .focused($focus, equals: .user)
            .submitLabel(.next)
            .onSubmit { focus = .pass }
        field("Password", text: $password, secure: true, keyboard: .default, contentType: .password)
            .focused($focus, equals: .pass)
            .submitLabel(.go)
            .onSubmit(submitPassword)

        primaryButton("Sign in",
                     enabled: !username.isEmpty && !password.isEmpty,
                     action: submitPassword)
    }

    private func submitPassword() {
        guard !username.isEmpty, !password.isEmpty, !busy else { return }
        focus = nil
        Task { await session.signIn(username: username, password: password) }
    }

    private func toggleMode() {
        session.error = nil
        notice = nil
        usePassword.toggle()
        focus = usePassword ? .user : (codeSent ? .code : .email)
    }

    // MARK: - Google

    private var googleButton: some View {
        Button(action: startGoogle) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(Theme.surfaceHi)
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
                if googleBusy {
                    HStack(spacing: 9) {
                        EqBars(color: Theme.text, height: 12)
                        Text("Opening Google")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }
                } else {
                    Text("Continue with Google")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
            }
            .frame(height: 50)
        }
        .buttonStyle(PlainHit())
        .disabled(busy)
    }

    private func startGoogle() {
        guard !busy else { return }
        session.error = nil
        notice = nil
        googleBusy = true
        GoogleSignIn.shared.start { result in
            Task { @MainActor in
                googleBusy = false
                switch result {
                case .success(let token):
                    await session.completeGoogle(token: token)
                case .failure(let failure):
                    if !failure.message.isEmpty { notice = failure.message }
                }
            }
        }
    }

    // MARK: - Bits

    private func primaryButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(Theme.accent)
                if busy {
                    EqBars(color: Theme.bg, height: 12)
                } else {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.bg)
                }
            }
            .frame(height: 50)
        }
        .disabled(!enabled || busy)
        .opacity(enabled ? 1 : 0.5)
        .padding(.top, 20)
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, secure: Bool,
                       keyboard: UIKeyboardType, contentType: UITextContentType) -> some View {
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
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(keyboard == .emailAddress ? .never : .sentences)
                }
            }
            .textContentType(contentType)
            .autocorrectionDisabled()
            .font(.system(size: 16))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .stroke(Theme.hairline, lineWidth: 1)
            )
        }
        .padding(.bottom, 14)
    }
}

/// Opens the server's Google flow in the system auth browser. The server sends
/// the finished session back as `themis://auth?t=…`, which this catches before
/// the app's own URL handling ever sees it.
final class GoogleSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleSignIn()

    struct Failure: Error {
        let message: String
    }

    private var session: ASWebAuthenticationSession?

    func start(completion: @escaping (Result<String, Failure>) -> Void) {
        guard let url = API.googleAuthURL() else {
            completion(.failure(Failure(message: "Google sign-in is not available.")))
            return
        }
        let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: "themis") { callback, error in
            GoogleSignIn.shared.session = nil

            if let error = error as NSError?,
               error.domain == ASWebAuthenticationSessionError.errorDomain,
               error.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                completion(.failure(Failure(message: "")))
                return
            }
            guard let callback,
                  let components = URLComponents(url: callback, resolvingAgainstBaseURL: false) else {
                completion(.failure(Failure(message: "Google sign-in did not finish. Try again.")))
                return
            }
            let items = components.queryItems ?? []
            if let token = items.first(where: { $0.name == "t" })?.value, !token.isEmpty {
                completion(.success(token))
            } else {
                let reason = items.first(where: { $0.name == "error" })?.value ?? ""
                completion(.failure(Failure(message: Self.message(for: reason))))
            }
        }
        auth.presentationContextProvider = self
        auth.prefersEphemeralWebBrowserSession = false
        session = auth
        if !auth.start() {
            completion(.failure(Failure(message: "Could not open Google sign-in.")))
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }
            .first ?? ASPresentationAnchor()
    }

    private static func message(for code: String) -> String {
        switch code {
        case "google_denied":
            return "Google sign-in was cancelled."
        case "google_unconfigured":
            return "Google sign-in is not set up on this server."
        case "google_state", "google_code":
            return "Google sign-in expired. Try again."
        case "google_email":
            return "That Google account did not share an email address."
        default:
            return "Google sign-in did not finish. Try again."
        }
    }
}
