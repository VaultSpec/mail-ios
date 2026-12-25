import Foundation
import VaultSpecAccount

/// What Settings can do: the signed-in account through `MailSession`, or the sample's account in memory. The same as
/// Android's AccountOps.
@MainActor
protocol AccountOps: AnyObject {
    var sample: Bool { get }
    func accountNow() async throws -> MailSession.AccountInfo
    func checkName(_ name: String) async throws -> NameStatus
    func addAddress(name: String, domain: String) async throws -> [StoredAddress]
    func setMainAddress(_ id: String) async throws -> [StoredAddress]
    func turnOffAddress(_ id: String) async throws -> [StoredAddress]
    func changePassword(current: String, new: String) async throws
    func setRecoveryEmail(password: String, email: String) async throws
    func verifyRecoveryEmail(_ code: String) async throws -> MailSession.AccountInfo
}

/// The free plan: the username on both domains, plus this many aliases with another name.
let freeExtraAliases = 1

/// The signed-in account. `onAddresses` keeps the mailbox's own addresses (From, reply all) in step.
final class LiveAccount: AccountOps {
    private let s: MailSession
    private let onAddresses: ([String]) -> Void
    let sample = false

    init(_ s: MailSession, onAddresses: @escaping ([String]) -> Void) {
        self.s = s
        self.onAddresses = onAddresses
    }

    private func after<T>(_ v: T) -> T { onAddresses(s.addresses); return v }

    func accountNow() async throws -> MailSession.AccountInfo { after(try await s.accountNow()) }
    func checkName(_ name: String) async throws -> NameStatus { try await s.checkName(name) }
    func addAddress(name: String, domain: String) async throws -> [StoredAddress] { after(try await s.addAddress(name: name, domain: domain)) }
    func setMainAddress(_ id: String) async throws -> [StoredAddress] { after(try await s.setMainAddress(id)) }
    func turnOffAddress(_ id: String) async throws -> [StoredAddress] { after(try await s.turnOffAddress(id)) }
    func changePassword(current: String, new: String) async throws { try await s.changePassword(current: current, new: new) }
    func setRecoveryEmail(password: String, email: String) async throws { try await s.setRecoveryEmail(password: password, email: email) }
    func verifyRecoveryEmail(_ code: String) async throws -> MailSession.AccountInfo { after(try await s.verifyRecoveryEmail(code)) }
}

struct SampleProblem: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The sample mailbox's account, as on the web and Android: everything stays in memory and nothing reaches VaultSpec.
final class SampleAccount: AccountOps {
    let sample = true
    private var n = 0
    private func id() -> String { n += 1; return "sample-\(n)" }
    private lazy var addresses = [StoredAddress(id: id(), address: "asha@vaultspecmail.com", active: true, main: true),
                                  StoredAddress(id: id(), address: "asha@vaultspec.me", active: true, main: false)]
    private let taken: Set<String> = ["ananya", "karthik", "priya", "papa", "meera", "rohan", "support", "admin"]
    private var info: MailSession.AccountInfo { .init(username: "asha", addresses: addresses, recoveryEmail: nil, twoFactor: false) }
    private func wait() async { try? await Task.sleep(for: .milliseconds(250)) }

    func accountNow() async throws -> MailSession.AccountInfo { await wait(); return info }

    func checkName(_ name: String) async throws -> NameStatus {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard n.wholeMatch(of: /[a-z0-9][a-z0-9._-]{2,29}/) != nil else { return .unavailable(problem: "bad_character") }
        return taken.contains(n) ? .taken : .available(name: n)
    }

    func addAddress(name: String, domain: String) async throws -> [StoredAddress] {
        await wait()
        let address = "\(name.trimmingCharacters(in: .whitespaces).lowercased())@\(domain)"
        if let i = addresses.firstIndex(where: { $0.address == address }) {
            addresses[i].active = true
        } else {
            if !address.hasPrefix("asha@") && addresses.count(where: { $0.active && !$0.address.hasPrefix("asha@") }) >= freeExtraAliases {
                throw SampleProblem(message: "Your plan includes one alias with another name.")
            }
            addresses.append(StoredAddress(id: id(), address: address, active: true, main: false))
        }
        return addresses
    }

    func setMainAddress(_ id: String) async throws -> [StoredAddress] {
        await wait()
        for i in addresses.indices { addresses[i].main = addresses[i].id == id }
        return addresses
    }

    func turnOffAddress(_ id: String) async throws -> [StoredAddress] {
        await wait()
        for i in addresses.indices where addresses[i].id == id { addresses[i].active = false }
        return addresses
    }

    func changePassword(current: String, new: String) async throws {
        await wait()
        throw SampleProblem(message: "The sample account has no password. Sign in to change yours.")
    }

    func setRecoveryEmail(password: String, email: String) async throws {
        await wait()
        throw SampleProblem(message: "The sample account sends no email. Sign in to add a recovery email.")
    }

    func verifyRecoveryEmail(_ code: String) async throws -> MailSession.AccountInfo { await wait(); return info }
}

/// What to say when an account call fails.
func accountProblem(_ error: Error) -> String {
    if case AccountClientError.server(_, let code, let message) = error {
        if code == "login_failed" || code == "wrong_password" { return "Wrong password." }
        return message.isEmpty ? "Something went wrong. Try again." : message
    }
    if case AccountClientError.offline = error { return "You're offline. Try again once you're connected." }
    if error is MailOffline { return "You're offline. Try again once you're connected." }
    if let e = error as? MailError { return e.message }
    let said = error.localizedDescription
    return said.isEmpty ? "Something went wrong. Try again." : said
}
