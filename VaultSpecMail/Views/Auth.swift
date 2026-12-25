import SwiftUI
import VaultSpecAccount

// Welcome, sign-in, two-step, sign-up and the recovery key: the same screens and words as Mail for Android (Auth.kt).

// MARK: Welcome

/// The first screen: what Mail is in a sentence, three plain promises, and the way in.
struct WelcomeView: View {
    let model: AccountModel
    @Environment(\.palette) private var p

    var body: some View {
        ZStack(alignment: .top) {
            // The envelope's security tint along the top, fading into the paper
            SecurityTint(color: p.tint)
                .frame(height: 200)
                .mask(LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom))
                .ignoresSafeArea(edges: .top)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer().frame(height: 40)
                    MailLogo(size: 64)
                    Text("VaultSpec Mail").font(Fonts.label).foregroundStyle(p.muted).padding(.top, Space.xl)
                    Text("Your inbox. Sealed for you alone.")
                        .font(Fonts.display).foregroundStyle(p.text)
                        .padding(.top, Space.sm)
                        .accessibilityAddTraits(.isHeader)
                    Text("Email encrypted with post-quantum keys that only your devices hold, in an inbox that sorts itself on your device, the way you want it.")
                        .font(Fonts.bodyLarge).foregroundStyle(p.muted).padding(.top, Space.md)
                    VStack(spacing: 0) {
                        Promise(title: "Post-quantum keys", detail: "Every message key is protected with X-Wing (ML-KEM-768 and X25519). Someone would have to break both.")
                        Promise(title: "Sorted on this \(deviceWord)", detail: "Sections are decided here, and every message shows why it landed where it did.")
                        Promise(title: "Two addresses, one username", detail: "Pick a username and it's yours at both vaultspecmail.com and vaultspec.me.")
                        Hairline()
                    }
                    .padding(.top, Space.xl)
                    PrimaryButton(title: "Create your address", tall: true, fill: true) { model.go(.signUp) }.padding(.top, 40)
                    SecondaryButton(title: "Sign in", tall: true, fill: true) { model.go(.signIn) }.padding(.top, Space.md)
                    LinkButton(title: "Look around with sample mail") { model.go(.sample) }
                        .frame(maxWidth: .infinity).padding(.top, Space.lg)
                    Text("One VaultSpec account signs you in to Mail, Pass and Authenticator.")
                        .font(Fonts.bodySmall).foregroundStyle(p.muted).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.top, Space.lg)
                }
                .frame(maxWidth: 460)
                .padding(.horizontal, Space.xl)
                .padding(.bottom, Space.xl)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// One plain promise on the welcome screen, between hairlines.
private struct Promise: View {
    let title: String
    let detail: String
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Fonts.titleSmall).foregroundStyle(p.text)
                Text(detail).font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, Space.md)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Sign in

struct SignInView: View {
    let model: AccountModel
    @State private var name = ""
    @State private var password = ""
    @State private var work = Work()
    @FocusState private var focus: Field?
    private enum Field { case name, password }

    var body: some View {
        AuthPage(onBack: { model.go(.welcome) }) {
            AuthTitle(title: "Sign in", lede: "Your mail is encrypted for keys only your devices hold. Signing in opens them here.")
            FieldLabel("Username or address")
            InputField(text: $name, placeholder: "you@vaultspecmail.com", label: "Username or address", content: .username, keyboard: .emailAddress)
                .focused($focus, equals: .name)
                .submitLabel(.next)
                .onSubmit { focus = .password }
            FieldLabel("Password")
            InputField(text: $password, label: "Password", secret: true, content: .password)
                .focused($focus, equals: .password)
                .submitLabel(.go)
                .onSubmit(submit)
            ErrorText(text: work.error)
            PrimaryButton(title: work.busy ? "Opening your mailbox…" : "Sign in", tall: true, fill: true, action: submit)
            SwitchLine(lead: "New to VaultSpec?", action: "Create your address") { model.go(.signUp) }.padding(.top, Space.lg)
        }
        .onAppear {
            name = model.lastName
            focus = name.isEmpty ? .name : .password
        }
    }

    private func submit() {
        guard !work.busy, !name.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else { return }
        work.run { try await model.signIn(name: name, password: password) }
    }
}

struct TwoFactorView: View {
    let model: AccountModel
    let pending: TwoFactorPending
    @State private var code = ""
    @State private var work = Work()
    @FocusState private var focused: Bool

    var body: some View {
        AuthPage(onBack: { model.go(.signIn) }) {
            AuthTitle(title: "Two-step sign-in", lede: "Enter the code from your authenticator app, or one of your recovery codes.")
            FieldLabel("Code")
            InputField(text: $code, label: "Code", content: .oneTimeCode, keyboard: .asciiCapable, monospaced: true)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(submit)
            ErrorText(text: work.error)
            PrimaryButton(title: work.busy ? "Checking…" : "Continue", tall: true, fill: true, action: submit)
        }
        .onAppear { focused = true }
    }

    private func submit() {
        guard !work.busy, !code.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        work.run { try await model.completeTwoFactor(pending, code: code) }
    }
}

// MARK: Sign up

private enum NameCheck: Equatable {
    case idle, checking
    case ok(String)
    case bad(String)
}

struct SignUpView: View {
    let model: AccountModel
    @Environment(\.palette) private var p
    @State private var name = ""
    @State private var domain = AccountModel.domains[0]
    @State private var password = ""
    @State private var confirm = ""
    @State private var check = NameCheck.idle
    @State private var work = Work()
    @FocusState private var focus: Field?
    private enum Field { case name, password, confirm }

    var body: some View {
        AuthPage(onBack: { model.go(.welcome) }) {
            AuthTitle(title: "Create your address", lede: "One VaultSpec account for Mail, Pass and Authenticator. Your keys are made on this \(deviceWord).")
            FieldLabel("Username")
            HStack(spacing: Space.sm) {
                InputField(text: $name, placeholder: "yourname", label: "Username", content: .username, keyboard: .asciiCapable)
                    .focused($focus, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focus = .password }
                    .onChange(of: name) { _, new in
                        let cleaned = String(new.filter { !$0.isWhitespace }.prefix(32))
                        if cleaned != new { name = cleaned }
                    }
                Text("@").font(Fonts.bodyLarge).foregroundStyle(p.muted)
                DomainPicker(domain: $domain)
            }
            Hint(text: hint, color: hintColor).accessibilityAddTraits(.updatesFrequently)
            FieldLabel("Password")
            InputField(text: $password, label: "Password", secret: true, content: .newPassword)
                .focused($focus, equals: .password)
                .submitLabel(.next)
                .onSubmit { focus = .confirm }
            Hint(text: "At least \(AccountModel.minPassword) characters. It never reaches VaultSpec, so we can't reset it.")
            FieldLabel("Type it again")
            InputField(text: $confirm, label: "Type it again", secret: true, content: .newPassword)
                .focused($focus, equals: .confirm)
                .submitLabel(.go)
                .onSubmit { if ready { submit() } }
            ErrorText(text: work.error)
            PrimaryButton(title: work.busyText ?? "Create account", tall: true, fill: true, action: submit)
                .disabled(!ready && !work.busy)
            Terms().padding(.top, Space.md)
            SwitchLine(lead: "Already have an account?", action: "Sign in") { model.go(.signIn) }.padding(.top, Space.sm)
        }
        .onAppear { focus = .name }
        .task(id: name) { await checkName() }
    }

    private var ready: Bool {
        if case .ok = check { return !password.isEmpty && !confirm.isEmpty }
        return false
    }

    private var hint: String {
        let other = AccountModel.domains.first { $0 != domain } ?? ""
        switch check {
        case .ok(let n): return "\(n)@\(domain) is yours to take. \(n.lowercased())@\(other) comes with it."
        case .bad(let text): return text
        case .checking: return "Checking…"
        case .idle: return "Letters, digits and . - _ · 3 to 32 characters."
        }
    }

    private var hintColor: Color {
        switch check {
        case .ok: p.success
        case .bad: p.danger
        default: p.muted
        }
    }

    private func checkName() async {
        let typed = name.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty { check = .idle; return }
        check = .checking
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        do {
            let status = try await model.checkName(typed)
            // A newer keystroke started its own check: this answer is for an older name
            guard !Task.isCancelled, typed == name.trimmingCharacters(in: .whitespaces) else { return }
            switch status {
            case .available(let n): check = .ok(n)
            case .taken: check = .bad("That name is taken. Try another.")
            case .unavailable(let problem): check = .bad(AccountModel.nameProblem[problem] ?? "That name can't be used.")
            }
        } catch {
            if !Task.isCancelled { check = .idle }
        }
    }

    private func submit() {
        guard ready, !work.busy else { return }
        work.run(busyText: "Making your keys…") { try await model.signUp(name: name, domain: domain, password: password, confirmation: confirm) }
    }
}

/// Shown once: the only way back in without the password. Nothing continues until it's saved.
struct RecoveryKeyView: View {
    let model: AccountModel
    let signedIn: SignedIn
    let recoveryKey: String
    @Environment(\.palette) private var p
    @State private var saved = false
    @State private var copied = false
    @State private var work = Work()

    private var address: String { signedIn.account.mainAddress ?? signedIn.account.username ?? "" }

    var body: some View {
        AuthPage(onBack: nil) {
            AuthTitle(title: "Save your recovery key", lede: nil)
            Text("If you forget your password, this key gets you back into \(Text(address).fontWeight(.semibold).foregroundStyle(p.text)). We can't reset it for you.")
                .font(Fonts.bodyMedium).foregroundStyle(p.muted)
            // Four groups to a line, so a line never breaks inside a group
            Text(Self.lines(recoveryKey))
                .font(.system(size: 17, design: .monospaced))
                .lineSpacing(8)
                .multilineTextAlignment(.center)
                .foregroundStyle(p.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(Space.lg)
                .background(p.surface, in: .rect(cornerRadius: Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(p.outline, lineWidth: 1))
                .padding(.top, Space.lg)
                .accessibilityLabel("Recovery key: " + recoveryKey.map(String.init).joined(separator: " "))
            HStack(spacing: Space.sm) {
                SecondaryButton(title: copied ? "Copied" : "Copy", icon: copied ? .check : .copy, fill: true) {
                    // Kept off other devices and cleared after a few minutes
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: recoveryKey]],
                                                  options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(180)])
                    copied = true
                }
                ShareLink(item: Self.kit(address: address, key: recoveryKey), subject: Text("VaultSpec recovery kit")) {
                    HStack(spacing: Space.sm) {
                        PhIcon(.send, size: 16, color: p.text)
                        Text("Share").font(Fonts.label).foregroundStyle(p.text)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(p.raised, in: .rect(cornerRadius: Radius.small))
                    .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
                }
            }
            .padding(.top, Space.md)
            CheckRow(on: $saved, label: "I've saved my recovery key somewhere safe.").padding(.top, Space.lg)
            ErrorText(text: work.error)
            PrimaryButton(title: work.busyText ?? "Open my mailbox", tall: true, fill: true) {
                if saved { work.run(busyText: "Opening your mailbox…") { try await model.finishSignUp(signedIn) } }
            }
            .disabled(!saved)
            .padding(.top, Space.lg)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }

    static func lines(_ key: String) -> String {
        let groups = key.split(separator: "-").map(String.init)
        return stride(from: 0, to: groups.count, by: 4).map { groups[$0..<min($0 + 4, groups.count)].joined(separator: "-") }.joined(separator: "-\n")
    }

    /// The recovery kit as text, to save in a password manager or notes app the person chooses.
    static func kit(address: String, key: String) -> String {
        "VaultSpec recovery kit\n\nAccount: \(address)\nRecovery key: \(key)\n\nKeep this somewhere safe and offline. If you forget your password, it gets you back into your VaultSpec account and every VaultSpec app, your mailbox included.\n"
    }
}

/// After the first sign-in on a device that has Face ID or Touch ID: keep the Mail key behind it, or ask for the
/// password each time.
struct OfferBiometricsView: View {
    let model: AccountModel
    let live: MailSession
    @Environment(\.palette) private var p
    @State private var error: String?

    private var word: String { model.device.biometry.word }

    var body: some View {
        AuthPage(onBack: nil) {
            BiometryMark(biometry: model.device.biometry).padding(.top, Space.xl)
            AuthTitle(title: "Open Mail with \(word)?",
                      lede: "Your Mail key is locked on this \(deviceWord) with a key kept in its secure hardware, which only \(word) can use. Without it, Mail asks for your password each time it opens.")
                .padding(.top, Space.xl)
            ErrorText(text: error)
            PrimaryButton(title: "Use \(word)", tall: true, fill: true) {
                error = nil
                do { try model.enableBiometrics(live) } catch { self.error = "This \(deviceWord) couldn't set that up. You can keep using your password." }
            }
            .padding(.top, Space.md)
            SecondaryButton(title: "Not now", tall: true, fill: true) { model.declineBiometrics(live) }.padding(.top, Space.md)
        }
    }
}

/// Opened before on this device: the keys are out of memory until Face ID, Touch ID or the password.
struct LockedView: View {
    let model: AccountModel
    let name: String
    let biometrics: Bool
    let note: String?
    @Environment(\.palette) private var p
    @State private var password = ""
    @State private var work = Work()
    @State private var leaving = false
    @FocusState private var focused: Bool

    private var word: String { model.device.biometry.word }

    var body: some View {
        AuthPage(onBack: nil) {
            PhIcon(.lockKey, size: 28, color: p.text)
                .frame(width: 64, height: 64)
                .background(p.raised, in: .rect(cornerRadius: Radius.large))
                .padding(.top, Space.lg)
            AuthTitle(title: "Mail is locked", lede: nil).padding(.top, Space.xl)
            Text("Signed in as \(Text(name).fontWeight(.semibold).foregroundStyle(p.text)). Unlock to open your mailbox on this \(deviceWord).")
                .font(Fonts.bodyMedium).foregroundStyle(p.muted)
            if biometrics {
                PrimaryButton(title: work.busy ? "Opening your mailbox…" : "Unlock with \(word)", tall: true, fill: true) { biometric() }
                    .padding(.top, Space.lg)
                Text("Or use your password").font(Fonts.labelMedium).foregroundStyle(p.muted).padding(.top, Space.lg)
            }
            FieldLabel("Password")
            InputField(text: $password, label: "Password", secret: true, content: .password)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(submit)
            ErrorText(text: work.error ?? note)
            Group {
                if biometrics {
                    SecondaryButton(title: work.busy ? "Opening your mailbox…" : "Unlock", tall: true, fill: true, action: submit)
                } else {
                    PrimaryButton(title: work.busy ? "Opening your mailbox…" : "Unlock", tall: true, fill: true, action: submit)
                }
            }
            .padding(.top, Space.sm)
            LinkButton(title: leaving ? "Signing out…" : "Use another account") {
                guard !leaving else { return }
                leaving = true
                Task { await model.forgetAccount() }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Space.lg)
        }
        .task {
            if biometrics { biometric() } else { focused = true }
        }
    }

    private func biometric() { work.run { try await model.unlockWithBiometrics() } }

    private func submit() {
        guard !password.isEmpty else { return }
        work.run { try await model.unlockWithPassword(password) }
    }
}

private struct BiometryMark: View {
    let biometry: Device.Biometry
    @Environment(\.palette) private var p

    var body: some View {
        Group {
            if biometry == .touchID {
                PhIcon(.fingerprint, size: 30, color: p.text)
            } else {
                Image(systemName: biometry == .opticID ? "opticid" : "faceid").font(.system(size: 30, weight: .light)).foregroundStyle(p.text)
            }
        }
        .frame(width: 64, height: 64)
        .background(p.raised, in: .rect(cornerRadius: Radius.large))
        .accessibilityHidden(true)
    }
}

extension Device.Biometry {
    var word: String {
        switch self {
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "Face ID"
        }
    }
}

// MARK: Pieces

/// One async action with its busy state and error, as each web form has.
@Observable
final class Work {
    var busy = false
    var busyText: String?
    var error: String?

    func run(busyText: String? = nil, _ block: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        self.busyText = busyText
        error = nil
        Task {
            do { try await block() } catch { self.error = (error as? UserError)?.message ?? "Something went wrong. Try again." }
            busy = false
            self.busyText = nil
        }
    }
}

/// A centred, scrolling column with the brand at the top: the phone version of the web's auth card.
struct AuthPage<Content: View>: View {
    var onBack: (() -> Void)?
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.xs) {
                    if let onBack {
                        Button(action: onBack) {
                            PhIcon(.arrowLeft, size: 20, color: p.text).frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Back")
                        .padding(.leading, -12)
                    }
                    Brand()
                }
                .frame(minHeight: 48)
                .padding(.bottom, Space.xl)
                content
            }
            .frame(maxWidth: 460, alignment: .leading)
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.lg)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct AuthTitle: View {
    let title: String
    let lede: String?
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title).font(Fonts.headline).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            if let lede { Text(lede).font(Fonts.bodyMedium).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.bottom, Space.lg)
    }
}

struct FieldLabel: View {
    let text: String
    @Environment(\.palette) private var p
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Fonts.label).foregroundStyle(p.body).padding(.top, Space.md).padding(.bottom, Space.sm).accessibilityHidden(true)
    }
}

struct Hint: View {
    let text: String
    var color: Color? = nil
    @Environment(\.palette) private var p
    var body: some View {
        Text(text).font(Fonts.bodySmall).foregroundStyle(color ?? p.muted).padding(.top, Space.sm).fixedSize(horizontal: false, vertical: true)
    }
}

struct ErrorText: View {
    let text: String?
    @Environment(\.palette) private var p
    var body: some View {
        if let text {
            Text(text).font(Fonts.bodyMedium).foregroundStyle(p.danger).padding(.vertical, Space.md)
                .fixedSize(horizontal: false, vertical: true)
                .onAppear { AccessibilityNotification.Announcement(text).post() }
        } else {
            Spacer().frame(height: Space.lg)
        }
    }
}

/// A text field in the family's style; a password field has a show/hide button.
struct InputField: View {
    @Binding var text: String
    var placeholder = ""
    let label: String
    var secret = false
    var content: UITextContentType? = nil
    var keyboard: UIKeyboardType = .default
    var monospaced = false
    var capitalization: TextInputAutocapitalization = .never
    @State private var shown = false
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if secret && !shown {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(p.faint))
                } else {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(p.faint))
                }
            }
            .font(monospaced ? .system(size: 17, design: .monospaced) : Fonts.bodyLarge)
            .foregroundStyle(p.text)
            .textContentType(content)
            .keyboardType(keyboard)
            .textInputAutocapitalization(capitalization)
            .autocorrectionDisabled()
            .accessibilityLabel(label)
            .padding(.vertical, 14)
            if secret {
                Button { shown.toggle() } label: {
                    PhIcon(shown ? .eyeSlash : .eye, size: 18, color: p.muted).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shown ? "Hide password" : "Show password")
            } else {
                Spacer().frame(width: Space.lg)
            }
        }
        .padding(.leading, Space.lg)
        .frame(minHeight: 52)
        .background(p.surface, in: .rect(cornerRadius: Radius.small))
        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.strong, lineWidth: 1))
    }
}

struct DomainPicker: View {
    @Binding var domain: String
    @Environment(\.palette) private var p

    var body: some View {
        Menu {
            Picker("Domain", selection: $domain) {
                ForEach(AccountModel.domains, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing: Space.xs) {
                Text(domain).font(Fonts.bodyMedium).foregroundStyle(p.text).lineLimit(1).fixedSize()
                PhIcon(.caretDown, size: 16, color: p.muted)
            }
            .padding(.horizontal, Space.md)
            .frame(minHeight: 52)
            .background(p.surface, in: .rect(cornerRadius: Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.strong, lineWidth: 1))
        }
        .accessibilityLabel("Domain, \(domain)")
    }
}

struct CheckRow: View {
    @Binding var on: Bool
    let label: String
    @Environment(\.palette) private var p

    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: Space.md) {
                CheckMark(on: on)
                Text(label).font(Fonts.bodyMedium).foregroundStyle(p.text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Space.sm)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

private struct SwitchLine: View {
    let lead: String
    let action: String
    let onTap: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        ViewThatFits {
            HStack(spacing: 0) {
                Text(lead).font(Fonts.bodyMedium).foregroundStyle(p.muted)
                LinkButton(title: action, action: onTap)
            }
            VStack(spacing: 0) {
                Text(lead).font(Fonts.bodyMedium).foregroundStyle(p.muted)
                LinkButton(title: action, action: onTap)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Terms: View {
    @Environment(\.palette) private var p
    var body: some View {
        Text("By creating an account, you agree to the [terms](https://vaultspec.me/terms/) and [privacy policy](https://vaultspec.me/privacy/).")
            .font(Fonts.bodySmall)
            .foregroundStyle(p.muted)
            .tint(p.accentText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}
