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
    /// Signed in. Reading real mail comes in the next phase, so this is a holding screen for now.
    case signedIn(SignedIn)
    case sample

    var key: String {
        switch self {
        case .welcome: "welcome"
        case .signIn: "signIn"
        case .twoFactor: "twoFactor"
        case .signUp: "signUp"
        case .recoveryKey: "recoveryKey"
        case .signedIn: "signedIn"
        case .sample: "sample"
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
/// and client as Pass), as Mail for Android's AccountModel. Nothing is stored on the device yet; the Mail key, address
/// keys and the encrypted store come with reading real mail.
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

    private(set) var screen: Screen
    let accounts = AccountClient(baseURL: AccountModel.cloudBase, app: "mail", device: "ios")

    /// The name the last sign-in used, for the forms.
    var lastName: String {
        get { UserDefaults.standard.string(forKey: "account.lastName") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "account.lastName") }
    }

    init(start: Screen = .welcome) {
        screen = start
    }

    func go(_ to: Screen) { screen = to }

    // MARK: Sign in

    /// A username or address and the password. The password never leaves the device (OPAQUE).
    func signIn(name: String, password: String) async throws {
        let name = name.trimmingCharacters(in: .whitespaces)
        let r = try await friendly { try await accounts.signIn(name: name, password: password) }
        switch r {
        case .signedIn(let signedIn):
            lastName = name
            screen = .signedIn(signedIn)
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
        screen = .signedIn(signedIn)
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
    func finishSignUp(_ signedIn: SignedIn) { screen = .signedIn(signedIn) }

    func signOut(_ signedIn: SignedIn) async {
        await accounts.signOut(signedIn.session)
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
        } catch let e as UserError {
            throw e
        } catch {
            throw UserError("Something went wrong. Try again.")
        }
    }
}
