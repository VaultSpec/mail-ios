import CryptoKit
import Foundation

/// VaultSpec Mail format, version 1: a port of vaultspec-mail web/src/crypto/vsm.ts (and Android crypto/VSM.kt),
/// built only from `VSP`.
///
/// Every message gets a fresh 32-byte message key, wrapped to each recipient address's X-Wing public key. With it the
/// full message (RFC 5322 bytes) is sealed into the body blob, and a summary is sealed into a JSON envelope so the
/// inbox can be listed without downloading bodies. spec/vsm-vectors.json (made by web/scripts/vectors.ts) checks it.
nonisolated enum VSM {
    static let version = VSP.version

    enum AAD {
        static func messageKey(_ messageId: String, _ keyId: String) -> String { "vsm:v1:message-key:\(messageId):\(keyId)" }
        static func body(_ messageId: String) -> String { "vsm:v1:message:\(messageId)" }
        static func summary(_ messageId: String) -> String { "vsm:v1:summary:\(messageId)" }
        static func state(_ messageId: String) -> String { "vsm:v1:state:\(messageId)" }
        static func addressPrivateKeys(_ address: String) -> String { "vsm:v1:address-private-keys:\(address)" }
        static func settings(_ userId: String) -> String { "vsm:v1:settings:\(userId)" }
    }

    /// Signed with an address's own keys when they're registered: proves the device holds the private keys.
    static func addressKeyMessage(_ address: String, _ keys: VSP.PublicKeys) -> Data {
        Data("vsm:v1:address-key:\(address.lowercased()):".utf8) + keys.encoded
    }

    // MARK: Message keys

    struct WrappedMessageKey: Codable, Equatable, Sendable {
        var v: Int
        var keyId: String
        var kem: String
        var n: String
        var c: String
    }

    static func wrapMessageKey(xwingPublic: Data, messageKey: Data, messageId: String, keyId: String) throws -> WrappedMessageKey {
        let result = try XWingMLKEM768X25519.PublicKey(rawRepresentation: xwingPublic).encapsulate()
        let aad = AAD.messageKey(messageId, keyId)
        let env = try VSP.seal(VSP.hkdf(result.sharedSecret.withUnsafeBytes { Data($0) }, info: aad), messageKey, aad: aad)
        return WrappedMessageKey(v: version, keyId: keyId, kem: result.encapsulated.base64URL, n: env.n, c: env.c)
    }

    static func unwrapMessageKey(xwingSeed: Data, _ wrapped: WrappedMessageKey, messageId: String) throws -> Data {
        guard wrapped.v == version else { throw VSP.Failure.unsupported }
        guard let kem = Data(base64URL: wrapped.kem) else { throw VSP.Failure.decryption }
        let secret: SymmetricKey
        do {
            secret = try XWingMLKEM768X25519.PrivateKey(seedRepresentation: xwingSeed, publicKey: nil).decapsulate(kem)
        } catch {
            throw VSP.Failure.decryption
        }
        let aad = AAD.messageKey(messageId, wrapped.keyId)
        return try VSP.open(VSP.hkdf(secret.withUnsafeBytes { Data($0) }, info: aad),
                            VSP.Envelope(v: version, n: wrapped.n, c: wrapped.c), aad: aad)
    }

    // MARK: Body blob: 0x01 | 12-byte nonce | AES-256-GCM ciphertext and tag (the same layout as Pass attachments)

    static func encryptBody(_ messageKey: Data, _ raw: Data, messageId: String, nonce: Data? = nil) throws -> Data {
        let nonce = try AES.GCM.Nonce(data: nonce ?? Data.random(12))
        let box = try AES.GCM.seal(raw, using: SymmetricKey(data: messageKey), nonce: nonce, authenticating: Data(AAD.body(messageId).utf8))
        return Data([1]) + Data(nonce) + box.ciphertext + box.tag
    }

    static func decryptBody(_ messageKey: Data, _ blob: Data, messageId: String) throws -> Data {
        let bytes = Data(blob)
        guard bytes.count >= 29, bytes.first == 1 else { throw VSP.Failure.unsupported }
        guard let nonce = try? AES.GCM.Nonce(data: bytes.subdata(in: 1..<13)),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: bytes.subdata(in: 13..<(bytes.count - 16)), tag: bytes.suffix(16)),
              let plain = try? AES.GCM.open(box, using: SymmetricKey(data: messageKey), authenticating: Data(AAD.body(messageId).utf8))
        else { throw VSP.Failure.decryption }
        return plain
    }

    // MARK: Summaries

    struct Person: Codable, Equatable, Sendable {
        var name: String = ""
        var address: String

        init(name: String = "", address: String) {
            self.name = name
            self.address = address
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            address = try c.decode(String.self, forKey: .address)
        }
    }

    struct Spam: Codable, Equatable, Sendable {
        var score: Double?
        var action: String?
    }

    struct Auth: Codable, Equatable, Sendable {
        var spf: String?
        var dkim: String?
        var dmarc: String?
        var spoofedVaultSpec = false

        init(spf: String? = nil, dkim: String? = nil, dmarc: String? = nil, spoofedVaultSpec: Bool = false) {
            self.spf = spf; self.dkim = dkim; self.dmarc = dmarc; self.spoofedVaultSpec = spoofedVaultSpec
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            spf = try c.decodeIfPresent(String.self, forKey: .spf)
            dkim = try c.decodeIfPresent(String.self, forKey: .dkim)
            dmarc = try c.decodeIfPresent(String.self, forKey: .dmarc)
            spoofedVaultSpec = try c.decodeIfPresent(Bool.self, forKey: .spoofedVaultSpec) ?? false
        }
    }

    struct Bounce: Codable, Equatable, Sendable {
        var recipients: [String] = []
        var status: String?
        var permanent = false

        init(recipients: [String] = [], status: String? = nil, permanent: Bool = false) {
            self.recipients = recipients; self.status = status; self.permanent = permanent
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            recipients = try c.decodeIfPresent([String].self, forKey: .recipients) ?? []
            status = try c.decodeIfPresent(String.self, forKey: .status)
            permanent = try c.decodeIfPresent(Bool.self, forKey: .permanent) ?? false
        }
    }

    /// What the inbox shows of a message, sealed apart from the body so the list never downloads bodies.
    struct Summary: Codable, Equatable, Sendable {
        var from: Person?
        var to: [Person] = []
        var cc: [Person] = []
        var replyTo: [Person] = []
        var subject = ""
        /// ISO 8601, from the Date header.
        var date: String?
        /// The first ~200 characters of the text.
        var preview = ""
        var size: Double = 0
        var attachments = 0
        var messageId: String?
        var inReplyTo: String?
        var references: [String] = []
        var spam = Spam()
        /// Which of your addresses it came in on.
        var deliveredTo: [String] = []
        var listUnsubscribe: String?
        /// Sender checks made when it arrived (outside mail only).
        var auth: Auth?
        /// A delivery-failure report for something you sent.
        var bounce: Bounce?

        init(from: Person? = nil, subject: String = "", preview: String = "") {
            self.from = from; self.subject = subject; self.preview = preview
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            from = try c.decodeIfPresent(Person.self, forKey: .from)
            to = try c.decodeIfPresent([Person].self, forKey: .to) ?? []
            cc = try c.decodeIfPresent([Person].self, forKey: .cc) ?? []
            replyTo = try c.decodeIfPresent([Person].self, forKey: .replyTo) ?? []
            subject = try c.decodeIfPresent(String.self, forKey: .subject) ?? ""
            date = try c.decodeIfPresent(String.self, forKey: .date)
            preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
            size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 0
            attachments = try c.decodeIfPresent(Int.self, forKey: .attachments) ?? 0
            messageId = try c.decodeIfPresent(String.self, forKey: .messageId)
            inReplyTo = try c.decodeIfPresent(String.self, forKey: .inReplyTo)
            references = try c.decodeIfPresent([String].self, forKey: .references) ?? []
            spam = try c.decodeIfPresent(Spam.self, forKey: .spam) ?? Spam()
            deliveredTo = try c.decodeIfPresent([String].self, forKey: .deliveredTo) ?? []
            listUnsubscribe = try c.decodeIfPresent(String.self, forKey: .listUnsubscribe)
            auth = try c.decodeIfPresent(Auth.self, forKey: .auth)
            bounce = try c.decodeIfPresent(Bounce.self, forKey: .bounce)
        }
    }

    static func encryptSummary(_ messageKey: Data, _ summary: Summary, messageId: String) throws -> VSP.Envelope {
        try VSP.seal(messageKey, JSONEncoder().encode(summary), aad: AAD.summary(messageId))
    }

    static func decryptSummary(_ messageKey: Data, _ envelope: VSP.Envelope, messageId: String) throws -> Summary {
        try JSONDecoder().decode(Summary.self, from: VSP.open(messageKey, envelope, aad: AAD.summary(messageId)))
    }

    // MARK: State and settings

    /// A message's own state, sealed with its message key: the web's { read, starred, folder, section }.
    struct State: Codable, Equatable, Sendable {
        var read: Bool
        var starred: Bool
        var folder: String
        var section: String?

        private enum CodingKeys: String, CodingKey { case read, starred, folder, section }

        init(read: Bool, starred: Bool, folder: String, section: String?) {
            self.read = read; self.starred = starred; self.folder = folder; self.section = section
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            read = try c.decodeIfPresent(Bool.self, forKey: .read) ?? false
            starred = try c.decodeIfPresent(Bool.self, forKey: .starred) ?? false
            folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? "inbox"
            section = try c.decodeIfPresent(String.self, forKey: .section)
        }

        /// `section` is written as null when there is none, as the web does.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(read, forKey: .read)
            try c.encode(starred, forKey: .starred)
            try c.encode(folder, forKey: .folder)
            try c.encode(section, forKey: .section)
        }
    }

    static func encryptState(_ messageKey: Data, _ state: State, messageId: String) throws -> VSP.Envelope {
        try VSP.seal(messageKey, JSONEncoder().encode(state), aad: AAD.state(messageId))
    }

    /// Other devices may write fields this version doesn't know: only the four are read.
    static func decryptState(_ messageKey: Data, _ envelope: VSP.Envelope, messageId: String) throws -> State {
        try JSONDecoder().decode(State.self, from: VSP.open(messageKey, envelope, aad: AAD.state(messageId)))
    }

    /// The account's Mail settings (sections and rules), shared by every device.
    struct Settings: Codable, Equatable, Sendable {
        var sections: [MailSection]
        var rules: [Rule]
    }

    static func encryptSettings(_ key: Data, _ settings: Settings, userId: String) throws -> VSP.Envelope {
        try VSP.seal(key, JSONEncoder().encode(settings), aad: AAD.settings(userId))
    }

    static func decryptSettings(_ key: Data, _ envelope: VSP.Envelope, userId: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: VSP.open(key, envelope, aad: AAD.settings(userId)))
    }
}
