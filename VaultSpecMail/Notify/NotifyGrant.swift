import Foundation
import Security

/// What the notification extension (and a background check) may use while the phone is locked, kept only while
/// notifications are on: each address's X-Wing key, which opens a new message's key and so its summary, and the
/// sections and rules to sort it with. It can't sign, send, open settings or reach the account; turning notifications
/// off or signing out deletes it. Kept in the keychain, readable after the first unlock since the phone started, and
/// shared with the extension through the app's keychain group.
nonisolated struct NotifyGrant: Codable, Equatable, Sendable {
    var accountId: String
    /// Address key id to its X-Wing seed.
    var keys: [String: Data]
    var sections: [MailSection]
    var rules: [Rule]
    /// The sections whose new mail alerts; the rest arrive quietly in Notification Center.
    var notify: [String]

    private static let service = "com.vaultspec.mail.notify"
    /// The team prefix and the group both targets list in keychain-access-groups.
    static let accessGroup = "K5KR26N33M.com.vaultspec.mail.shared"

    private static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "grant",
         kSecAttrAccessGroup as String: accessGroup, kSecUseDataProtectionKeychain as String: true]
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.delete()
        var q = Self.query()
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load() -> NotifyGrant? {
        var q = query()
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(NotifyGrant.self, from: data)
    }

    static func delete() { SecItemDelete(query() as CFDictionary) }
}
