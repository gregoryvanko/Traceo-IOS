import SwiftUI
import TraceoKit

/// Premier écran sans connexion : serveur, puis connexion ou création de compte.
struct AuthScreen: View {
    private enum Mode { case logIn, signUp }
    private enum Field { case server, login, email, password }

    @Environment(Session.self) private var session
    @State private var mode = Mode.logIn
    @State private var server = ""
    @State private var login = ""
    @State private var email = ""
    @State private var password = ""
    @State private var acceptsTerms = false
    @State private var isSending = false
    @State private var problem: String?
    @State private var passwordReset: PasswordReset?
    @FocusState private var focus: Field?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image(.logo)
                        .resizable()
                        .frame(width: 88, height: 88)
                        .clipShape(.rect(cornerRadius: 20))
                        .accessibilityHidden(true)
                    Text(verbatim: "Traceo").font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity)
                Picker("Accès", selection: $mode) {
                    Text("Se connecter").tag(Mode.logIn)
                    Text("Créer un compte").tag(Mode.signUp)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())

            if let notice = session.notice {
                Section { Label(notice, systemImage: "info.circle") }
            }

            Section {
                TextField("Serveur", text: $server, prompt: Text(verbatim: ServerAddress.standard.display))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                    .submitLabel(.next)
                    .onSubmit { focus = .login }
                    .accessibilityIdentifier("server")
            } header: {
                Text("Serveur")
            }

            Section {
                TextField("Pseudo", text: $login)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .login)
                    .submitLabel(.next)
                    .onSubmit { focus = mode == .signUp ? .email : .password }
                    .accessibilityIdentifier("login")
                if mode == .signUp {
                    TextField("Adresse e-mail", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("email")
                }
                SecureField("Mot de passe", text: $password)
                    .textContentType(mode == .signUp ? .newPassword : .password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("password")
            } footer: {
                if mode == .signUp {
                    Text("Pseudo : 3 à 30 caractères (lettres, chiffres, _ et -), affiché publiquement. E-mail : jamais affiché, sert à réinitialiser le mot de passe. Mot de passe : au moins 8 caractères.")
                }
            }

            if mode == .signUp {
                Section {
                    Toggle("J'accepte les conditions générales d'utilisation et j'ai lu la politique de confidentialité.", isOn: $acceptsTerms)
                        .accessibilityIdentifier("terms")
                    LegalLinks(server: (try? ServerAddress(typedServer)) ?? session.server)
                }
            }

            Section {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("problem")
                }
                Button(action: submit) {
                    Group {
                        if isSending { ProgressView() } else { Text(mode == .logIn ? "Se connecter" : "Créer mon compte") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(uiColor: .traceoBlue))
                .controlSize(.large)
                .disabled(!canSubmit)
                .accessibilityIdentifier("submit")
                if mode == .logIn {
                    Button("Mot de passe oublié ?") { passwordReset = PasswordReset(server: typedServer, login: login) }
                        .buttonStyle(.borderless)
                        .frame(maxWidth: .infinity)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        }
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .disabled(isSending)
        .onAppear { if server.isEmpty { server = session.server.display } }
        .onChange(of: mode) { problem = nil }
        .sheet(item: $passwordReset) { ForgotPasswordScreen(server: $0.server, login: $0.login) }
    }

    /// Un champ vidé vaut le serveur proposé en grisé.
    private var typedServer: String { server.isEmpty ? ServerAddress.standard.display : server }

    private var canSubmit: Bool {
        !login.isEmpty && !password.isEmpty && (mode == .logIn || (!email.isEmpty && acceptsTerms))
    }

    private func submit() {
        guard canSubmit, !isSending else { return }
        problem = nil
        let email = email.trimmingCharacters(in: .whitespaces)
        if mode == .signUp {
            let code: String? = !AccountRules.isValidLogin(login) ? "INVALID_LOGIN"
                : !AccountRules.isValidEmail(email) ? "INVALID_EMAIL"
                : !AccountRules.isValidPassword(password) ? "INVALID_PASSWORD" : nil
            if let code {
                problem = message(for: APIError.server(status: 400, code: code, retryAfter: nil))
                return
            }
        }
        focus = nil
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await session.use(ServerAddress(typedServer))
                server = session.server.display
                switch mode {
                case .logIn: try await session.logIn(login: login, password: password)
                case .signUp: try await session.signUp(login: login, email: email, password: password, acceptTerms: acceptsTerms)
                }
            } catch {
                problem = message(for: error)
                if (error as? APIError)?.code == "INVALID_CREDENTIALS" { password = "" }
            }
        }
    }
}

/// Textes juridiques du serveur choisi, ouverts dans le navigateur.
struct LegalLinks: View {
    let server: ServerAddress

    var body: some View {
        Link("Conditions d'utilisation", destination: server.page(.terms, language: Language.current))
        Link("Politique de confidentialité", destination: server.page(.privacy, language: Language.current))
    }
}

/// Serveur et pseudo figés au moment de l'appui : lus dans la feuille, ils pouvaient dater du premier affichage,
/// et la demande partait vers un autre serveur que celui affiché.
private struct PasswordReset: Identifiable {
    let id = UUID()
    let server: String
    let login: String
}

/// Le lien reçu par e-mail s'ouvre dans le navigateur, sur le site du serveur.
private struct ForgotPasswordScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let server: String
    @State var login: String
    @State private var isSending = false
    @State private var isSent = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if isSent {
                    Label("Si ce compte existe et que son adresse e-mail est vérifiée, un lien vient d'être envoyé. Il est valable 1 heure.", systemImage: "envelope")
                } else {
                    Section {
                        TextField("Pseudo", text: $login)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(send)
                    } header: {
                        Text(verbatim: server)
                    } footer: {
                        Text("Si votre adresse e-mail a été vérifiée, vous recevrez un lien pour choisir un nouveau mot de passe, valable 1 heure.")
                    }
                    Section {
                        if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                        Button("Envoyer le lien", action: send).disabled(login.isEmpty || isSending)
                    }
                }
            }
            .navigationTitle("Mot de passe oublié")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func send() {
        guard !login.isEmpty, !isSending else { return }
        isSending = true
        problem = nil
        Task {
            defer { isSending = false }
            do {
                try await session.use(ServerAddress(server))
                try await session.api.requestPasswordReset(login: login, language: Language.current)
                isSent = true
            } catch {
                problem = message(for: error)
            }
        }
    }
}
