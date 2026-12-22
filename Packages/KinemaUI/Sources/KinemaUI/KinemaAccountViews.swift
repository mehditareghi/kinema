import SwiftUI
import KinemaPlaybill

/// Sign-in / create-account for Kinema (email + password).
/// Tokens live in Application Support — not iCloud Keychain.
struct KinemaSignInForm: View {
    var onChanged: (() -> Void)?

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var signedIn = KinemaAuthStore.isSignedIn
    @State private var signedInEmail = KinemaAuthStore.email
    @FocusState private var focusedField: Field?

    private enum Mode {
        case signIn
        case register
    }

    private enum Field {
        case email, password
    }

    private var accent: Color { KinemaTheme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if signedIn {
                signedInContent
            } else {
                signInContent
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(KinemaType.metadata)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        #if os(iOS)
        .kinemaKeyboardDone(focused: $focusedField)
        #endif
        .onAppear(perform: refreshState)
    }

    @ViewBuilder
    private var signedInContent: some View {
        Label(
            "\(KinemaCopy.playbillKinemaSignedInAs) \(signedInEmail)",
            systemImage: "checkmark.circle.fill"
        )
        .font(KinemaType.label)
        .foregroundStyle(accent)

        Text(KinemaCopy.playbillTMDBHint)
            .font(KinemaType.metadata)
            .foregroundStyle(KinemaTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

        Button(role: .destructive, action: signOut) {
            KinemaComposerButtonLabel(KinemaCopy.playbillKinemaSignOut, systemImage: "rectangle.portrait.and.arrow.right")
        }
        .buttonStyle(.bordered)
        .kinemaComposerButtonStyle()
    }

    @ViewBuilder
    private var signInContent: some View {
        Text(KinemaCopy.playbillKinemaHint)
            .font(KinemaType.metadata)
            .foregroundStyle(KinemaTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)

        Picker("Mode", selection: $mode) {
            Text(KinemaCopy.playbillKinemaSignIn).tag(Mode.signIn)
            Text(KinemaCopy.playbillKinemaCreateAccount).tag(Mode.register)
        }
        .pickerStyle(.segmented)

        field(title: KinemaCopy.playbillKinemaEmail, text: $email, field: .email, isSecure: false)
        field(title: KinemaCopy.playbillKinemaPassword, text: $password, field: .password, isSecure: true)

        Button(action: submit) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                KinemaComposerButtonLabel(
                    mode == .signIn ? KinemaCopy.playbillKinemaSignIn : KinemaCopy.playbillKinemaCreateAccount,
                    systemImage: mode == .signIn ? "person.crop.circle.badge.checkmark" : "person.badge.plus"
                )
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .kinemaComposerButtonStyle()
        .disabled(isBusy || !canSubmit)
    }

    private var canSubmit: Bool {
        email.contains("@") && password.count >= (mode == .register ? 8 : 1)
    }

    @ViewBuilder
    private func field(
        title: String,
        text: Binding<String>,
        field: Field,
        isSecure: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(KinemaType.metadata)
                .foregroundStyle(KinemaTheme.secondaryText)
            Group {
                if isSecure {
                    SecureField(title, text: text)
                } else {
                    TextField(title, text: text)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        #endif
                        .autocorrectionDisabled()
                }
            }
            .focused($focusedField, equals: field)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                KinemaTheme.raisedBackground.opacity(0.7),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
    }

    private func refreshState() {
        signedIn = KinemaAuthStore.isSignedIn
        signedInEmail = KinemaAuthStore.email
        if email.isEmpty {
            email = signedInEmail
        }
    }

    private func submit() {
        errorMessage = nil
        isBusy = true
        Task {
            do {
                switch mode {
                case .signIn:
                    try await KinemaAuthStore.signIn(email: email, password: password)
                case .register:
                    try await KinemaAuthStore.register(email: email, password: password)
                }
                password = ""
                refreshState()
                onChanged?()
                isBusy = false
                // Hydrate Playbill in the background — never block sign-in on full sync.
                KinemaPlaybillSync.syncInBackground()
            } catch {
                errorMessage = error.localizedDescription
                isBusy = false
            }
        }
    }

    private func signOut() {
        KinemaAuthStore.signOut()
        password = ""
        refreshState()
        onChanged?()
    }
}

struct KinemaAccountCard: View {
    var showsPreferencesLink: Bool = true
    var onChanged: (() -> Void)?
    var onOpenPreferences: (() -> Void)?

    var body: some View {
        KinemaCard(title: KinemaCopy.playbillSetupTitle, icon: "person.crop.circle") {
            Text(KinemaCopy.playbillSetupMessage)
                .font(KinemaType.label)
                .foregroundStyle(KinemaTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            KinemaSignInForm(onChanged: onChanged)

            if showsPreferencesLink, let onOpenPreferences {
                Button(action: onOpenPreferences) {
                    KinemaComposerButtonLabel(KinemaCopy.playbillMoreSettings, systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .tint(KinemaTheme.accent)
                .kinemaComposerButtonStyle()
            }
        }
    }
}
