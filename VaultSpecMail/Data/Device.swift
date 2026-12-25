import Foundation
import LocalAuthentication
import Security

/// Who is signed in, as Cloud described the account. Not secret: names and addresses.
nonisolated struct StoredAccount: Codable, Equatable, Sendable {
    var id: String
    var username: String?
    var addresses: [StoredAddress]

    /// Active addresses, the main one first: the same order as the web.
    var active: [String] {
        addresses.filter(\.active).sorted { $0.main && !$1.main }.map(\.address)
    }
}

nonisolated struct StoredAddress: Codable, Equatable, Sendable {
    var id: String
    var address: String
    var active: Bool
    var main: Bool
}

/// What this device keeps between launches, the way Pass does. Nothing here opens mail on its own: the refresh token
/// is in the Keychain (this device only), and the Mail key only behind Face ID or Touch ID. Without biometrics, opening
/// the app again asks for the password. Files live in Application Support, out of backups, with complete protection.
nonisolated final class Device: Sendable {
    private let service: String
    private let root: URL

    /// `name` keeps tests apart from the app's own data.
    init(name: String = "vaultspec-mail") {
        service = "com.vaultspec.mail.\(name)"
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent(name, isDirectory: true)
    }

    var directory: URL {
        var dir = root
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                     attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir
    }

    /// The encrypted copy of an account's mailbox (erased with everything else by `eraseAll`).
    func mailStore(_ accountId: String) -> MailStore { MailStore(root: directory, accountId: accountId) }

    func loadAccount() -> StoredAccount? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("account.json")) else { return nil }
        return try? JSONDecoder().decode(StoredAccount.self, from: data)
    }

    func saveAccount(_ account: StoredAccount) {
        guard let data = try? JSONEncoder().encode(account) else { return }
        try? data.write(to: directory.appendingPathComponent("account.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Refresh token: in the Keychain, this device only, readable after the first unlock

    func saveRefreshToken(_ token: String?) {
        delete("refresh-token")
        guard let token else { return }
        var query = base("refresh-token")
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }

    func loadRefreshToken() -> String? {
        var query = base("refresh-token")
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Biometric unlock: the Mail key behind Face ID or Touch ID

    enum Biometry: Sendable { case none, faceID, touchID, opticID }

    /// What this device can unlock with, if anything is enrolled.
    var biometry: Biometry {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .none
        }
    }

    var biometricsEnabled: Bool { UserDefaults.standard.bool(forKey: "\(service).biometrics") }

    /// Set when the person said "Not now", so the offer isn't repeated on every sign-in.
    var biometricsDeclined: Bool {
        get { UserDefaults.standard.bool(forKey: "\(service).biometricsDeclined") }
        set { UserDefaults.standard.set(newValue, forKey: "\(service).biometricsDeclined") }
    }

    enum BiometricError: Error { case unavailable, cancelled, changed, failed }

    /// Stores the Mail key so only the enrolled face or finger can read it. A new enrolment makes it unreadable.
    func storeBiometricKey(_ mailKey: Data) throws {
        delete("mail-key")
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil)
        else { throw BiometricError.unavailable }
        var query = base("mail-key")
        query[kSecValueData as String] = mailKey
        query[kSecAttrAccessControl as String] = access
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw BiometricError.unavailable }
        UserDefaults.standard.set(true, forKey: "\(service).biometrics")
    }

    /// Asks for Face ID or Touch ID and reads the Mail key. Blocks while the system sheet is up: call off the main actor.
    func readBiometricKey(reason: String) throws -> Data {
        let context = LAContext()
        context.localizedReason = reason
        context.localizedCancelTitle = "Use password"
        var query = base("mail-key")
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var out: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &out) {
        case errSecSuccess:
            guard let data = out as? Data else { throw BiometricError.failed }
            return data
        case errSecUserCanceled: throw BiometricError.cancelled
        case errSecItemNotFound:
            // Faces or fingers changed (or the passcode was turned off): the key is gone; the password still works
            disableBiometrics()
            throw BiometricError.changed
        default: throw BiometricError.failed
        }
    }

    func disableBiometrics() {
        delete("mail-key")
        UserDefaults.standard.removeObject(forKey: "\(service).biometrics")
    }

    /// Signing out removes everything this device stored for the account.
    func eraseAll() {
        try? FileManager.default.removeItem(at: root)
        NotifyGrant.delete()
        delete("refresh-token")
        disableBiometrics()
        biometricsDeclined = false
    }

    // MARK: Keychain

    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecUseDataProtectionKeychain as String: true]
    }

    private func delete(_ account: String) { SecItemDelete(base(account) as CFDictionary) }
}
