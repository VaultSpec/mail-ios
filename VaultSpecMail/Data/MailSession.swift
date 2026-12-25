import Foundation
import VaultSpecAccount

/// The stored session no longer works (signed out elsewhere, or the password changed): sign in again.
struct SignedOut: Error, LocalizedError {
    var errorDescription: String? { "You were signed out. Sign in again to open your mail." }
}

/// A signed-in mailbox on this device: the account's Mail key and the address keys it opens. The same steps as the
/// web's live/session.ts and Android's MailSession, so any of them can be first on a new account and the others pick
/// up its keys. The server only ever sees the private keys sealed under the Mail key, which itself is sealed under the
/// account key.
final class MailSession {
    struct AddressKey {
        let id: String
        let address: String
        let keys: VSP.PrivateKeys
        var active: Bool
    }

    struct Changes {
        var upserts: [Message]
        var deletes: [String]
    }

    private(set) var session: AccountSession
    private(set) var account: StoredAccount
    /// The account's "mail" product key. In memory while unlocked; on the device only behind Face ID or Touch ID.
    private(set) var mailKey: Data
    private let accounts: AccountClient
    let device: Device
    private var keys: [String: AddressKey] = [:]

    /// The encrypted copy on this device, and what's open of it in memory while unlocked.
    private let store: MailStore
    private var snap: MailStore.Snapshot
    private var messageKeys: [String: Data] = [:]
    private var remoteState: [String: VSM.State] = [:]
    private var files: [String: [MimeReader.File]] = [:]
    private var remoteSettings: VSM.Settings?
    /// Stored rows that couldn't be opened yet: tried again on every pull, so one bad moment doesn't hide them.
    private var unopened: Set<String> = []

    /// Opened from what's stored because the servers couldn't be reached. The next request that works ends it.
    private(set) var offline = false

    private(set) var api: MailApi!
    /// Cloud's account routes the library doesn't wrap (addresses, recovery email), with the same session.
    private var cloud: MailApi!

    private init(session: AccountSession, account: StoredAccount, mailKey: Data, accounts: AccountClient, device: Device, mailBase: URL) {
        self.session = session
        self.account = account
        self.mailKey = mailKey
        self.accounts = accounts
        self.device = device
        store = device.mailStore(account.id)
        snap = store.load()
        api = MailApi(baseURL: mailBase, session: { [unowned self] in self.session }, renew: { [unowned self] old in try await self.renew(old) })
        cloud = MailApi(baseURL: AccountModel.cloudBase, session: { [unowned self] in self.session }, renew: { [unowned self] old in try await self.renew(old) })
    }

    /// Active addresses, the main one first.
    var addresses: [String] { account.active }

    /// The name to show for the account.
    var name: String { account.username ?? addresses.first ?? "" }

    private func renew(_ old: AccountSession) async throws -> AccountSession {
        let fresh = try await accounts.refresh(old)
        session = fresh
        device.saveRefreshToken(fresh.refreshToken)
        return fresh
    }

    private func persist() {
        device.saveAccount(account)
        device.saveRefreshToken(session.refreshToken)
    }

    // MARK: Keys

    private func loadKeys() async throws {
        let res = try await api.json("GET", "/v1/keys")
        snap.keys = res
        store.save(snap)
        try openKeys(res)
    }

    /// Opens the sealed address keys with the Mail key (from the server, or the copy kept here when offline).
    private func openKeys(_ res: JSON) throws {
        for k in res["keys"]?.array ?? [] {
            guard let id = k["id"]?.string, let address = k["address"]?.string, let sealedJSON = k["privateKeys"] else { continue }
            let sealed: VSP.Envelope = try sealedJSON.decode()
            let opened = try VSP.open(mailKey, sealed, aad: VSM.AAD.addressPrivateKeys(address))
            let priv = try JSONDecoder().decode(VSP.PrivateKeys.self, from: opened)
            keys[id] = AddressKey(id: id, address: address, keys: priv, active: k["active"]?.bool ?? true)
        }
    }

    /// Every address gets keys made here the first time: X-Wing to receive, Ed25519 and ML-DSA-65 to sign the proof.
    private func ensureAddressKeys() async throws {
        for address in addresses where !keys.values.contains(where: { $0.address == address && $0.active }) {
            let priv = VSP.PrivateKeys.generate()
            let pub = try priv.publicKeys()
            let sealed = try VSP.encryptJSON(mailKey, priv, aad: VSM.AAD.addressPrivateKeys(address))
            let body: JSON = .object([
                "publicKeys": try JSON(encoding: pub),
                "signature": try JSON(encoding: try VSP.sign(priv, VSM.addressKeyMessage(address, pub))),
                "privateKeys": try JSON(encoding: sealed),
            ])
            let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "@/"))) ?? address
            let res = try await api.json("PUT", "/v1/addresses/\(encoded)/key", body)
            guard let id = res["id"]?.string else { throw MailError(status: 0, code: "unexpected", message: "Mail didn't save the address key.") }
            keys[id] = AddressKey(id: id, address: address, keys: priv, active: true)
        }
    }

    /// Every address key's X-Wing seed (old ones too, for mail already on its way): what the notification grant holds.
    var notifySeeds: [String: Data] { keys.mapValues(\.keys.xwing) }

    /// The last message pulled, for where a background check starts.
    var cursor: Int { snap.cursor }

    /// Who keys are active for, once `start` or `resume` finished.
    var keyedAddresses: Set<String> { Set(keys.values.filter(\.active).map(\.address)) }

    // MARK: Start, resume, lock, sign out

    private static func stored(_ a: VaultSpecAccount) -> StoredAccount {
        StoredAccount(id: a.id, username: a.username,
                      addresses: a.addresses.map { StoredAddress(id: $0.id, address: $0.address.lowercased(), active: $0.active, main: $0.main) })
    }

    /// After sign-in or sign-up: open the account's Mail key (made here, the first time), then each address's keys.
    static func start(_ signedIn: SignedIn, accounts: AccountClient, device: Device, mailBase: URL) async throws -> MailSession {
        var mailKey = try accounts.productKey(signedIn, product: "mail")
        if mailKey == nil {
            let fresh = Data.random(32)
            try await accounts.setProductKey(signedIn, product: "mail", key: fresh)
            mailKey = fresh
        }
        let live = MailSession(session: signedIn.session, account: stored(signedIn.account), mailKey: mailKey!, accounts: accounts,
                               device: device, mailBase: mailBase)
        try await live.loadKeys()
        try await live.ensureAddressKeys()
        live.persist()
        return live
    }

    /// Opening the app again with the Mail key from Face ID or Touch ID: a fresh session from the stored refresh token,
    /// the account's current addresses (one added on the web shows up here), then the keys.
    static func resume(mailKey: Data, accounts: AccountClient, device: Device, mailBase: URL) async throws -> MailSession {
        guard let refresh = device.loadRefreshToken() else { throw SignedOut() }
        let session: AccountSession
        do {
            session = try await accounts.refresh(AccountSession(accessToken: "", refreshToken: refresh))
        } catch AccountClientError.server(let status, _, _) where status == 401 {
            throw SignedOut()
        } catch AccountClientError.offline {
            // No network: open what's stored. The empty access token makes the first request renew the session.
            guard let account = device.loadAccount() else { throw AccountClientError.offline }
            let live = MailSession(session: AccountSession(accessToken: "", refreshToken: refresh), account: account, mailKey: mailKey,
                                   accounts: accounts, device: device, mailBase: mailBase)
            guard let keys = live.snap.keys else { throw AccountClientError.offline }
            try live.openKeys(keys)
            live.offline = true
            return live
        }
        device.saveRefreshToken(session.refreshToken)
        let live = MailSession(session: session, account: stored(try await accounts.account(session: session)), mailKey: mailKey,
                               accounts: accounts, device: device, mailBase: mailBase)
        do {
            try await live.loadKeys()
            try await live.ensureAddressKeys()
        } catch let error where isMailDown(error) {
            // Cloud answered but Mail didn't: open with the keys kept here, and sync once Mail is back
            guard let keys = live.snap.keys else { throw error }
            try live.openKeys(keys)
            live.offline = true
        }
        live.persist()
        return live
    }

    /// Mail can't be reached, or is down for a moment (a gateway error in front of it).
    private static func isMailDown(_ error: Error) -> Bool {
        if error is MailOffline { return true }
        if let e = error as? MailError { return e.status >= 500 }
        return false
    }

    /// Locks: the keys and everything decrypted leave memory; the session, the encrypted copy and the biometric copy stay.
    func forget() {
        mailKey.resetBytes(in: 0..<mailKey.count)
        keys.removeAll()
        for id in messageKeys.keys { messageKeys[id]?.resetBytes(in: 0..<32) }
        messageKeys.removeAll()
        files.removeAll()
    }

    /// Signs this device out: the session ends at Cloud, and the keys and everything stored here are erased.
    func signOut() async {
        await accounts.signOut(session)
        NotifySettings.erase(account.id)
        forget()
        device.eraseAll()
    }

    // MARK: Mail

    private func messageKey(_ id: String, _ row: JSON) throws -> Data {
        if let key = messageKeys[id] { return key }
        let wraps: [VSM.WrappedMessageKey] = try (row["wrappedKeys"] ?? .array([])).decode()
        guard let wrap = wraps.first(where: { keys[$0.keyId] != nil }), let key = keys[wrap.keyId] else {
            throw MailError(status: 0, code: "no_key", message: "No key on this account opens this message.")
        }
        let opened = try VSM.unwrapMessageKey(xwingSeed: key.keys.xwing, wrap, messageId: id)
        messageKeys[id] = opened
        return opened
    }

    private static let spamActions: Set<String> = ["reject", "add header", "rewrite subject"]

    private static func person(_ p: VSM.Person) -> Person { Person(name: p.name.isEmpty ? p.address : p.name, email: p.address) }

    private static func date(_ iso: String?) -> Date? {
        guard let iso else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }

    /// One stored row as the app shows it. The same mapping as the web's toMessage, so both sort it the same way.
    private func open(_ row: JSON) throws -> Message {
        guard let id = row["id"]?.string else { throw MailError(status: 0, code: "bad_row", message: "A message had no id.") }
        let key = try messageKey(id, row)
        let s = try VSM.decryptSummary(key, try (row["summary"] ?? .null).decode(), messageId: id)
        let st = try row["state"].flatMap { $0.isNull ? nil : $0 }.map { try VSM.decryptState(key, try $0.decode(), messageId: id) }
        let kind = row["kind"]?.string ?? "inbox"
        let sentFrom = row["sentFrom"]?.string
        let spam = s.spam.action.map(Self.spamActions.contains) ?? false
        var from = s.from.map(Self.person) ?? Person(name: "Unknown sender", email: "")
        // From another VaultSpec account: the server vouches for the sending address, whatever the message claims
        if let sentFrom, from.email.lowercased() != sentFrom.lowercased() { from = Person(name: sentFrom, email: sentFrom) }
        let folder = st.flatMap { Folder(rawValue: $0.folder) }
            ?? (kind == "sent" ? .sent : kind == "draft" ? .drafts : spam ? .spam : .inbox)
        let m = Message(
            id: id, from: from, to: s.to.map(Self.person), cc: s.cc.map(Self.person), subject: s.subject.isEmpty ? "(No subject)" : s.subject,
            body: s.preview.isEmpty ? [] : [s.preview],
            attachments: (0..<max(0, s.attachments)).map { _ in Attachment(name: "Attachment", size: "") },
            date: Self.date(s.date) ?? Self.date(row["receivedAt"]?.string) ?? .now,
            unread: st.map { !$0.read } ?? true, starred: st?.starred ?? false, folder: folder,
            e2e: sentFrom != nil, listUnsubscribe: s.listUnsubscribe != nil, sectionOverride: st?.section,
            kind: kind, auth: s.auth, bounce: s.bounce, messageId: s.messageId, inReplyTo: s.inReplyTo, references: s.references,
            remote: true)
        remoteState[id] = Self.state(m)
        return m
    }

    private func tryOpen(_ row: JSON) -> Message? {
        guard let id = row["id"]?.string else { return nil }
        do {
            let m = try open(row)
            unopened.remove(id)
            return m
        } catch {
            unopened.insert(id)
            return nil
        }
    }

    /// What's stored on this device, opened: the mailbox shows this straight away, before (or without) the network.
    func cached() -> [Message] { snap.rows.values.compactMap(tryOpen) }

    private func drop(_ id: String) {
        snap.rows[id] = nil
        unopened.remove(id)
        store.dropBody(id)
        remoteState[id] = nil
        messageKeys[id]?.resetBytes(in: 0..<32)
        messageKeys[id] = nil
        files[id] = nil
    }

    /// Everything new or changed since the last pull, saved here (still encrypted) as it comes.
    func pull() async throws -> Changes {
        var changes = Changes(upserts: [], deletes: [])
        while true {
            let page = try await api.json("GET", "/v1/messages?after=\(snap.cursor)&limit=200")
            offline = false
            for row in page["messages"]?.array ?? [] {
                guard let id = row["id"]?.string else { continue }
                if row["deleted"]?.bool == true {
                    drop(id)
                    changes.deletes.append(id)
                    continue
                }
                snap.rows[id] = row
                if let m = tryOpen(row) { changes.upserts.append(m) }
            }
            for id in unopened where !changes.upserts.contains(where: { $0.id == id }) {
                if let row = snap.rows[id], let m = tryOpen(row) { changes.upserts.append(m) }
            }
            snap.cursor = page["cursor"]?.int ?? snap.cursor
            store.save(snap)
            if page["more"]?.bool != true { return changes }
        }
    }

    /// The whole message, decrypted and read here. Fetched once; the copy kept on the device stays encrypted.
    func body(_ id: String) async throws -> Message {
        guard let row = snap.rows[id] else { throw MailError(status: 0, code: "not_stored", message: "This message isn't stored on this device.") }
        let key = try messageKey(id, row)
        let sealed: Data
        if let kept = store.body(id) {
            sealed = kept
        } else {
            sealed = try await api.bytes("/v1/messages/\(id)/body")
            store.saveBody(id, sealed)
        }
        let read = try await Task.detached(priority: .userInitiated) {
            MimeReader.read(try VSM.decryptBody(key, sealed, messageId: id))
        }.value
        files[id] = read.files
        var m = try open(row)
        m.body = read.body
        m.html = read.html
        m.bodyLoaded = true
        m.attachments = read.files.enumerated().map { i, f in Attachment(name: f.name, size: MimeReader.size(f.data.count), type: f.type, index: i) }
        return m
    }

    /// A decrypted file of an open message, from memory.
    func file(_ id: String, _ index: Int) -> MimeReader.File? {
        guard let list = files[id], list.indices.contains(index) else { return nil }
        return list[index]
    }

    /// The message state the web keeps: { read, starred, folder, section }.
    static func state(_ m: Message) -> VSM.State {
        VSM.State(read: !m.unread, starred: m.starred, folder: m.folder.rawValue, section: m.sectionOverride)
    }

    /// A change made here that hasn't reached the server yet (made offline, or its save failed).
    func unsaved(_ m: Message) -> Bool { remoteState[m.id].map { $0 != Self.state(m) } ?? false }

    /// Read, starred, folder and a hand-moved section, sealed with the message's own key before it leaves.
    func saveState(_ m: Message) async throws {
        guard let row = snap.rows[m.id] else { return }
        let key = try messageKey(m.id, row)
        let st = Self.state(m)
        if remoteState[m.id] == st { return }
        let sealed = try JSON(encoding: try VSM.encryptState(key, st, messageId: m.id))
        try await api.json("PUT", "/v1/messages/\(m.id)/state", .object(["state": sealed]))
        remoteState[m.id] = st
        if case .object(var o) = row {
            o["state"] = sealed
            snap.rows[m.id] = .object(o)
            store.save(snap)
        }
    }

    /// Deletes a message for good: the server drops its encrypted body and leaves a tombstone so other devices drop it too.
    func remove(_ id: String) async throws {
        guard snap.rows[id] != nil else { return }
        try await api.json("DELETE", "/v1/messages/\(id)")
        drop(id)
        store.save(snap)
    }

    // MARK: The account, shared with Pass and Drive: the same calls as Android's MailSession

    struct AccountInfo: Equatable {
        var username: String?
        var addresses: [StoredAddress]
        var recoveryEmail: (address: String, verified: Bool)?
        var twoFactor: Bool

        static func == (a: AccountInfo, b: AccountInfo) -> Bool {
            a.username == b.username && a.addresses == b.addresses && a.twoFactor == b.twoFactor
                && a.recoveryEmail?.address == b.recoveryEmail?.address && a.recoveryEmail?.verified == b.recoveryEmail?.verified
        }
    }

    /// A call through the account library, renewed once if the session expired (a wrong password is not that).
    private func withSession<T>(_ block: (AccountSession) async throws -> T) async throws -> T {
        do { return try await block(session) } catch AccountClientError.server(let status, let code, _) where status == 401 && code != "login_failed" {
            return try await block(try await renew(session))
        }
    }

    func accountNow() async throws -> AccountInfo {
        let a = try await withSession { try await accounts.account(session: $0) }
        _ = await setAddresses(Self.stored(a).addresses)
        return AccountInfo(username: a.username, addresses: account.addresses, recoveryEmail: a.recoveryEmail, twoFactor: a.twoFactorOn)
    }

    func checkName(_ name: String) async throws -> NameStatus { try await accounts.checkName(name) }

    private static func addresses(_ res: JSON) -> [StoredAddress] {
        (res["addresses"]?.array ?? []).compactMap { o in
            guard let id = o["id"]?.string, let address = o["address"]?.string else { return nil }
            return StoredAddress(id: id, address: address.lowercased(), active: o["active"]?.bool ?? false, main: o["main"]?.bool ?? false)
        }
    }

    /// Adds an alias, or turns one back on; its keys are made here right away.
    func addAddress(name: String, domain: String) async throws -> [StoredAddress] {
        await setAddresses(Self.addresses(try await cloud.json("POST", "/v2/addresses", .object(["name": .string(name), "domain": .string(domain)]))))
    }

    func setMainAddress(_ id: String) async throws -> [StoredAddress] {
        await setAddresses(Self.addresses(try await cloud.json("POST", "/v2/addresses/\(id)/main")))
    }

    /// Off at Cloud, then the Mail server stops taking mail for it. Its old keys stay, so mail already here still opens.
    func turnOffAddress(_ id: String) async throws -> [StoredAddress] {
        await setAddresses(Self.addresses(try await cloud.json("DELETE", "/v2/addresses/\(id)")))
    }

    private func setAddresses(_ list: [StoredAddress]) async -> [StoredAddress] {
        account.addresses = list
        persist()
        // A new alias the Mail server doesn't know yet gets its keys now (or the next time the account is read)
        try? await ensureAddressKeys()
        await retireOffAddresses()
        return list
    }

    /// Addresses off at Cloud whose keys still take mail (a turn-off that didn't reach the Mail server): stop them.
    private func retireOffAddresses() async {
        let off = Set(account.addresses.filter { !$0.active }.map(\.address))
        for address in Set(keys.values.filter { $0.active && off.contains($0.address) }.map(\.address)) {
            let q = address.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? address
            guard (try? await api.json("POST", "/v1/addresses/\(q)/off")) != nil else { continue }   // tried again next time
            for (id, k) in keys where k.address == address { keys[id]?.active = false }
        }
    }

    /// New password; mail and keys stay. Every other device is signed out; this device gets a new session.
    func changePassword(current: String, new: String) async throws {
        let full = try await withSession { try await accounts.account(session: $0) }
        session = try await accounts.changePassword(session: session, account: full, current: current, new: new)
        persist()
    }

    func setRecoveryEmail(password: String, email: String) async throws {
        let token = try await withSession { try await accounts.reauth(session: $0, password: password) }
        try await cloud.json("POST", "/v2/recovery-email", .object(["reauthToken": .string(token), "email": .string(email)]))
    }

    func verifyRecoveryEmail(_ code: String) async throws -> AccountInfo {
        try await cloud.json("POST", "/v2/recovery-email/verify", .object(["code": .string(code)]))
        return try await accountNow()
    }

    // MARK: Writing: drafts and sending, the same steps as the web's live/session.ts and Android's MailSession

    /// This device holds no key for the address, the recipient doesn't exist, or a published key didn't check out.
    struct SendError: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let draftId = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.ignoresCase()

    private func ownKey(_ address: String) throws -> (id: String, xwing: Data) {
        guard let k = keys.values.first(where: { $0.address.caseInsensitiveCompare(address) == .orderedSame && $0.active }) else {
            throw SendError(message: "This address has no key on this \(deviceWord) yet.")
        }
        return (k.id, try k.keys.publicKeys().xwing)
    }

    private func outgoing(_ d: Draft) -> (VSM.Outgoing, Data) {
        let from = d.from.lowercased()
        func vp(_ p: Person) -> VSM.Person { VSM.Person(name: p.name == p.email ? "" : p.name, address: p.email.trimmingCharacters(in: .whitespaces)) }
        let m = VSM.Outgoing(from: VSM.Person(name: account.username ?? "", address: from), to: d.to.map(vp), cc: d.cc.map(vp),
                             subject: d.subject, text: d.text, date: .now, messageId: VSM.newMessageId(from),
                             inReplyTo: d.inReplyTo, references: d.references, attachments: d.files)
        return (m, VSM.buildMime(m))
    }

    /// A draft already kept on the server: saving replaces it, sending deletes it.
    func isRemoteDraft(_ id: String?) -> Bool { id.flatMap { snap.rows[$0]?["kind"]?.string } == "draft" }

    /// Saves a draft, encrypted to your own key. Returns its id, the same on every save.
    @discardableResult
    func saveDraft(_ d: Draft) async throws -> String {
        let id = d.id.flatMap { $0.wholeMatch(of: Self.draftId) != nil ? $0 : nil } ?? UUID().uuidString.lowercased()
        let own = try ownKey(d.from)
        let (m, raw) = outgoing(d)
        let copy = try await Task.detached(priority: .userInitiated) {
            try VSM.sealCopy(raw, summary: VSM.outgoingSummary(m, raw: raw, deliveredTo: []), keys: [own], kind: "draft",
                             state: VSM.State(read: true, starred: false, folder: "drafts", section: nil), id: id)
        }.value
        try await api.json("PUT", "/v1/drafts/\(id)", .object([
            "wrappedKeys": try JSON(encoding: copy.wrappedKeys), "summary": try JSON(encoding: copy.summary),
            "body": .string(copy.body), "state": try JSON(encoding: copy.state),
        ]))
        return id
    }

    /// Sends from one of this account's addresses. VaultSpec recipients get a copy encrypted here to their published
    /// key, checked against its signature first; outside recipients get the message through the Mail server. Either way
    /// a copy encrypted to your own key goes to Sent. Returns true when every recipient got it end to end.
    func send(_ d: Draft) async throws -> Bool {
        let own = try ownKey(d.from)
        let all = (d.to + d.cc).map { $0.email.trimmingCharacters(in: .whitespaces).lowercased() }
        guard !all.isEmpty else { throw SendError(message: "Add someone to send to.") }
        let (m, raw) = outgoing(d)
        var vaultSpec: [String] = [], outside: [String] = []
        for a in all {
            if isVaultSpecAddress(a) { if !vaultSpec.contains(a) { vaultSpec.append(a) } } else if !outside.contains(a) { outside.append(a) }
        }

        var recipients: [(address: String, id: String, xwing: Data)] = []
        for address in vaultSpec {
            let dir: JSON
            do {
                let q = address.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? address
                dir = try await api.json("GET", "/v1/directory?address=\(q)")
            } catch let e as MailError where e.status == 404 {
                throw SendError(message: "\(address) doesn't exist.")
            }
            let pub: VSP.PublicKeys = try (dir["publicKeys"] ?? .null).decode()
            let sig: VSP.Signature = try (dir["signature"] ?? .null).decode()
            guard VSP.verify(pub, VSM.addressKeyMessage(address, pub), sig), let keyId = dir["id"]?.string else {
                throw SendError(message: "The key published for \(address) isn't valid. Nothing was sent.")
            }
            recipients.append((address, keyId, pub.xwing))
        }
        let copies = try await Task.detached(priority: .userInitiated) {
            var list = try recipients.map { r in
                try VSM.sealCopy(raw, summary: VSM.outgoingSummary(m, raw: raw, deliveredTo: [r.address]), keys: [(r.id, r.xwing)], kind: "inbox")
            }
            list.append(try VSM.sealCopy(raw, summary: VSM.outgoingSummary(m, raw: raw, deliveredTo: []), keys: [own], kind: "sent",
                                         state: VSM.State(read: true, starred: false, folder: "sent", section: nil)))
            return list
        }.value

        try await api.json("POST", "/v1/send", .object([
            "draftId": isRemoteDraft(d.id) ? .string(d.id!) : .null,
            "from": .string(d.from.lowercased()),
            "outside": outside.isEmpty ? .null : .object([
                "recipients": .array(outside.map(JSON.string)),
                "raw": .string(raw.base64EncodedString()),
            ]),
            "copies": try JSON(encoding: copies),
        ]))
        return outside.isEmpty
    }

    /// The decrypted files of an open draft or message, for editing a draft again or forwarding.
    func outFiles(_ id: String) -> [VSM.OutFile] { (files[id] ?? []).map { VSM.OutFile(name: $0.name, type: $0.type, data: $0.data) } }

    // MARK: Sorting settings, shared with the web and Android

    private func openSettings(_ sealed: JSON?) throws -> VSM.Settings? {
        guard let sealed, !sealed.isNull else { return nil }
        let s = try VSM.decryptSettings(mailKey, try sealed.decode(), userId: account.id)
        remoteSettings = s
        return s
    }

    /// The stored copy first (works offline), then the server's.
    func cachedSettings() -> VSM.Settings? { try? openSettings(snap.settings) }

    func loadSettings() async throws -> VSM.Settings? {
        let r = try await api.json("GET", "/v1/settings")
        snap.settings = r["settings"]
        snap.settingsVersion = r["version"]?.int ?? 0
        store.save(snap)
        return try openSettings(r["settings"])
    }

    /// Saves sections and rules. If another device saved first, this device's copy wins (they're whole-list edits), as on the web.
    func saveSettings(_ settings: VSM.Settings) async throws {
        if settings == remoteSettings { return }
        let sealed = try JSON(encoding: try VSM.encryptSettings(mailKey, settings, userId: account.id))
        for _ in 0..<2 {
            do {
                let r = try await api.json("PUT", "/v1/settings", .object(["settings": sealed, "version": .number(Double(snap.settingsVersion))]))
                remoteSettings = settings
                snap.settings = sealed
                snap.settingsVersion = r["version"]?.int ?? snap.settingsVersion + 1
                store.save(snap)
                return
            } catch let e as MailError where e.status == 409 {
                snap.settingsVersion = try await api.json("GET", "/v1/settings")["version"]?.int ?? 0
            }
        }
    }
}
