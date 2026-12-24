import Foundation
import Observation
import VaultSpecAccount

/// Which screen the app is on, from first launch to an open mailbox.
enum Screen {
    case welcome
    case signIn
    case twoFactor(TwoFactorPending)
    case signUp
    case recoveryKey(signedIn: SignedIn, recoveryKey: String)
    case offerBiometrics(MailSession)
    /// Opened before on this device: Face ID, Touch ID or the password opens the Mail key again.
    case locked(name: String, biometrics: Bool, note: String?)
    case sample
    case open(MailSession)

    var key: String {
        switch self {
        case .welcome: "welcome"
        case .signIn: "signIn"
        case .twoFactor: "twoFactor"
        case .signUp: "signUp"
        case .recoveryKey: "recoveryKey"
        case .offerBiometrics: "offerBiometrics"
        case .locked: "locked"
        case .sample: "sample"
        case .open: "open"
        }
    }
}

/// What the person sees when something fails.
struct UserError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The account side of the app: sign-in and sign-up through the shared VaultSpec account library (the same Rust core
/// and client as Pass), then `MailSession` for the Mail keys, as Mail for Android's AccountModel. The keys are dropped
/// on lock.
@Observable
final class AccountModel {
    static let minPassword = 10
    static let domains = accountDomains
    static let nameProblem = [
        "too_short": "Use at least 3 letters or digits.",
        "too_long": "Use 32 characters or fewer.",
        "bad_character": "Use only letters a–z, digits, and . - _",
        "bad_start": "Start with a letter.",
        "bad_end": "End with a letter or digit.",
        "double_separator": "Don't put . - _ next to each other.",
        "reserved": "That name is reserved.",
    ]

    /// Live Cloud by default; `-cloudBaseUrl http://…` at launch points a debug run at a local Cloud.
    static var cloudBase: URL {
        if let s = UserDefaults.standard.string(forKey: "cloudBaseUrl"), let url = URL(string: s) { return url }
        return URL(string: "https://api.vaultspec.in")!
    }

    /// The Mail API; `-mailBaseUrl http://…` points a debug run at a local Mail stack.
    static var mailBase: URL {
        if let s = UserDefaults.standard.string(forKey: "mailBaseUrl"), let url = URL(string: s) { return url }
        return URL(string: "https://mail.vaultspec.me/mail-api")!
    }

    private(set) var screen: Screen
    let accounts = AccountClient(baseURL: AccountModel.cloudBase, app: "mail", device: "ios")
    let device = Device()

    /// The name the last sign-in used, for the forms.
    var lastName: String {
        get { UserDefaults.standard.string(forKey: "account.lastName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "account.lastName") }
    }

    init(start: Screen? = nil) {
        screen = .welcome
        screen = start ?? firstScreen()
    }

    private func firstScreen() -> Screen {
        guard let stored = device.loadAccount() else { return .welcome }
        return .locked(name: stored.username ?? stored.active.first ?? lastName, biometrics: device.biometricsEnabled, note: nil)
    }

    func go(_ to: Screen) { screen = to }

    // MARK: Sign in

    /// A username or address and the password. The password never leaves the device (OPAQUE).
    func signIn(name: String, password: String) async throws {
        let name = name.trimmingCharacters(in: .whitespaces)
        let r = try await friendly { try await accounts.signIn(name: name, password: password) }
        switch r {
        case .signedIn(let signedIn):
            try await open(signedIn, name: name)
        case .twoFactorRequired(let pending):
            lastName = name
            screen = .twoFactor(pending)
        case .failed(let legacy):
            throw UserError(legacy ? "Mail needs a VaultSpec address. Sign in with your username, or move your account over in Pass first."
                                   : "That name or password isn't right.")
        }
    }

    func completeTwoFactor(_ pending: TwoFactorPending, code: String) async throws {
        let signedIn = try await friendly(twoFactor: true) { try await accounts.completeTwoFactor(pending, code: code.trimmingCharacters(in: .whitespaces)) }
        try await open(signedIn, name: lastName)
    }

    // MARK: Sign up

    func checkName(_ name: String) async throws -> NameStatus { try await accounts.checkName(name) }

    func signUp(name: String, domain: String, password: String, confirmation: String) async throws {
        if password.count < Self.minPassword { throw UserError("Use at least \(Self.minPassword) characters.") }
        if password != confirmation { throw UserError("The passwords don't match.") }
        let made = try await friendly(signUp: true) {
            try await accounts.signUp(name: name.trimmingCharacters(in: .whitespaces), domain: domain, password: password)
        }
        lastName = made.signedIn.account.mainAddress ?? name
        screen = .recoveryKey(signedIn: made.signedIn, recoveryKey: made.recoveryKey)
    }

    /// After the recovery key was saved.
    func finishSignUp(_ signedIn: SignedIn) async throws { try await open(signedIn, name: lastName) }

    // MARK: Open, lock, unlock

    private func open(_ signedIn: SignedIn, name: String) async throws {
        let live = try await friendly { try await MailSession.start(signedIn, accounts: accounts, device: device, mailBase: Self.mailBase) }
        if !name.isEmpty { lastName = name }
        let offer = device.biometry != .none && !device.biometricsEnabled && !device.biometricsDeclined
        screen = offer ? .offerBiometrics(live) : .open(live)
    }

    func enableBiometrics(_ live: MailSession) throws {
        try device.storeBiometricKey(live.mailKey)
        device.biometricsDeclined = false
        screen = .open(live)
    }

    func declineBiometrics(_ live: MailSession) {
        device.biometricsDeclined = true
        screen = .open(live)
    }

    /// Face ID or Touch ID reads the Mail key; the stored session opens the mailbox again.
    func unlockWithBiometrics() async throws {
        let device = self.device
        let reason = "Open VaultSpec Mail"
        let key: Data
        do {
            key = try await Task.detached { try device.readBiometricKey(reason: reason) }.value
        } catch Device.BiometricError.cancelled {
            return
        } catch Device.BiometricError.changed {
            screen = .locked(name: lockedName, biometrics: false, note: nil)
            throw UserError("Face ID or Touch ID changed on this \(deviceWord), so it was turned off for Mail. Use your password.")
        } catch {
            throw UserError("That didn't work. Try again, or use your password.")
        }
        do {
            let live = try await friendly { try await MailSession.resume(mailKey: key, accounts: accounts, device: device, mailBase: Self.mailBase) }
            screen = .open(live)
        } catch is SignedOut {
            device.eraseAll()
            screen = .signIn
            throw UserError(SignedOut().errorDescription!)
        }
    }

    /// The password opens the account again (a fresh sign-in, so two-step asks for its code too).
    func unlockWithPassword(_ password: String) async throws {
        let old = device.loadRefreshToken()
        try await signIn(name: lastName.isEmpty ? lockedName : lastName, password: password)
        if let old, old != device.loadRefreshToken() { await accounts.signOut(AccountSession(accessToken: "", refreshToken: old)) }
    }

    private var lockedName: String {
        if case .locked(let name, _, _) = screen { return name }
        return lastName
    }

    /// Keys out of memory; Face ID, Touch ID or the password bring them back.
    func lock() {
        guard case .open(let live) = screen else { return }
        let name = live.name.isEmpty ? lastName : live.name
        live.forget()
        screen = .locked(name: name, biometrics: device.biometricsEnabled, note: nil)
    }

    func signOut() async {
        if case .open(let live) = screen { await live.signOut() } else { device.eraseAll() }
        screen = .signIn
    }

    /// "Use another account" from the lock screen: forget this device's sign-in without unlocking.
    func forgetAccount() async {
        if let token = device.loadRefreshToken() { await accounts.signOut(AccountSession(accessToken: "", refreshToken: token)) }
        device.eraseAll()
        screen = .signIn
    }

    // MARK: Errors

    /// Turns the account library's errors into what the web app and Android say for the same cases.
    private func friendly<T>(twoFactor: Bool = false, signUp: Bool = false, _ block: () async throws -> T) async throws -> T {
        do {
            return try await block()
        } catch let e as AccountClientError {
            switch e {
            case .offline: throw UserError("Can't reach VaultSpec. Check your connection.")
            case .unexpected: throw UserError("Something went wrong. Try again.")
            case .server(let status, let code, let message):
                if status == 429 { throw UserError("Too many tries. Wait a minute and try again.") }
                if twoFactor && (status == 401 || code == "invalid_code") { throw UserError("That code didn't work. Try the newest one.") }
                if signUp && status == 409 { throw UserError("That name was just taken. Try another.") }
                throw UserError(message)
            }
        } catch let e as MailError {
            if e.code == "mail_needs_v2" { throw UserError("Mail needs your account on the new sign-in. Open Pass or the Authenticator app once to move it over, then come back.") }
            if e.status == 429 { throw UserError("Too many tries. Wait a minute and try again.") }
            throw UserError(e.message)
        } catch let e as MailOffline {
            throw UserError(e.errorDescription!)
        } catch let e as UserError {
            throw e
        } catch let e as SignedOut {
            throw e
        } catch {
            throw UserError("Something went wrong. Try again.")
        }
    }
}
