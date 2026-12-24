import Foundation

/// What the device keeps of a mailbox so it opens offline: the message rows exactly as the Mail API sent them (message
/// keys wrapped to the address keys, summaries and state sealed with those message keys), the sealed address keys,
/// and bodies already fetched, still encrypted. Nothing in here can be read without the Mail key. Decrypted summaries
/// live in memory only; a body is decrypted only while it is open. Out of backups, erased on sign-out.
nonisolated final class MailStore: Sendable {
    private let dir: URL
    private let bodies: URL

    struct Snapshot: Codable, Equatable, Sendable {
        var cursor = 0
        var rows: [String: JSON] = [:]
        /// GET /v1/keys as it came: the private keys sealed under the Mail key.
        var keys: JSON?
        /// The sorting settings sealed under the Mail key, and their version.
        var settings: JSON?
        var settingsVersion = 0
    }

    init(root: URL, accountId: String) {
        dir = root.appendingPathComponent("mail-\(MailStore.safe(accountId))", isDirectory: true)
        bodies = dir.appendingPathComponent("bodies", isDirectory: true)
        try? FileManager.default.createDirectory(at: bodies, withIntermediateDirectories: true)
    }

    func load() -> Snapshot {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("rows.json")),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return Snapshot() }
        return snap
    }

    func save(_ snap: Snapshot) {
        guard let data = try? JSONEncoder().encode(snap) else { return }
        write(data, to: dir.appendingPathComponent("rows.json"))
    }

    func body(_ id: String) -> Data? { try? Data(contentsOf: bodies.appendingPathComponent(MailStore.safe(id))) }
    func saveBody(_ id: String, _ sealed: Data) { write(sealed, to: bodies.appendingPathComponent(MailStore.safe(id))) }
    func dropBody(_ id: String) { try? FileManager.default.removeItem(at: bodies.appendingPathComponent(MailStore.safe(id))) }

    private func write(_ data: Data, to url: URL) {
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Ids are UUIDs; anything else never becomes a path.
    static func safe(_ id: String) -> String {
        let kept = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return kept.isEmpty ? "_" : kept
    }
}
