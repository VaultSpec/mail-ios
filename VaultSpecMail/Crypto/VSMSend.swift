import Foundation

// Sending, on the device: a port of web/src/crypto/vsm.ts (and Android crypto/VSM.kt). The same bytes for the same
// message, so copies made by any of the apps read the same; spec/mime-vector.json checks it.
nonisolated extension VSM {
    struct OutFile: Equatable, Sendable {
        var name: String
        var type: String
        var data: Data
    }

    struct Outgoing: Sendable {
        var from: Person
        var to: [Person]
        var cc: [Person]
        var subject: String
        var text: String
        var date: Date
        var messageId: String
        var inReplyTo: String? = nil
        var references: [String] = []
        var attachments: [OutFile] = []
        /// Fixed only in tests; a fresh one otherwise.
        var boundary = "vsm-\(UUID().uuidString.lowercased())"
    }

    private static func isASCII(_ s: String) -> Bool { s.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7e } }

    /// RFC 2047 for a header value that isn't plain ASCII.
    private static func word(_ s: String) -> String { isASCII(s) ? s : "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?=" }

    private static func mailbox(_ p: Person) -> String {
        guard !p.name.isEmpty, p.name != p.address else { return p.address }
        return "\(word(p.name.replacingOccurrences(of: "[\"\\\\]", with: "", options: .regularExpression))) <\(p.address)>"
    }

    private static func wrap76(_ s: String) -> String {
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 76, limitedBy: s.endIndex) ?? s.endIndex
            out += s[i..<j] + "\r\n"
            i = j
        }
        return out
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss '+0000'"
        return f
    }()

    /// The message as sent: what outside recipients receive, and what every encrypted copy contains. No Bcc header.
    static func buildMime(_ m: Outgoing) -> Data {
        var headers = ["From: \(mailbox(m.from))", "To: \(m.to.map(mailbox).joined(separator: ", "))"]
        if !m.cc.isEmpty { headers.append("Cc: \(m.cc.map(mailbox).joined(separator: ", "))") }
        headers.append("Subject: \(word(m.subject))")
        headers.append("Date: \(dateFormat.string(from: m.date))")
        headers.append("Message-ID: \(m.messageId)")
        if let r = m.inReplyTo { headers.append("In-Reply-To: \(r)") }
        if !m.references.isEmpty { headers.append("References: \(m.references.joined(separator: " "))") }
        headers.append("MIME-Version: 1.0")

        let crlf = m.text.replacingOccurrences(of: "\r?\n", with: "\r\n", options: .regularExpression)
        let text = wrap76(Data(crlf.utf8).base64EncodedString())
        let textPart = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64"
        if m.attachments.isEmpty { return Data(((headers + [textPart]).joined(separator: "\r\n") + "\r\n\r\n" + text).utf8) }

        var parts = ["\(textPart)\r\n\r\n\(text)"]
        for a in m.attachments {
            let name = word(a.name.replacingOccurrences(of: "[\"\\\\\r\n]", with: "_", options: .regularExpression))
            let type = a.type.range(of: "^[A-Za-z0-9_.+-]+/[A-Za-z0-9_.+-]+$", options: .regularExpression) != nil ? a.type : "application/octet-stream"
            parts.append("Content-Type: \(type); name=\"\(name)\"\r\nContent-Disposition: attachment; filename=\"\(name)\"\r\nContent-Transfer-Encoding: base64\r\n\r\n\(wrap76(a.data.base64EncodedString()))")
        }
        let body = parts.map { "--\(m.boundary)\r\n\($0)" }.joined(separator: "\r\n") + "\r\n--\(m.boundary)--\r\n"
        return Data(((headers + ["Content-Type: multipart/mixed; boundary=\"\(m.boundary)\""]).joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }

    static func newMessageId(_ from: String) -> String {
        "<\(UUID().uuidString.lowercased())@\(from.split(separator: "@").last.map(String.init) ?? "vaultspecmail.com")>"
    }

    /// As the web's toISOString: 2026-12-23T08:09:10.000Z.
    private static let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func outgoingSummary(_ m: Outgoing, raw: Data, deliveredTo: [String]) -> Summary {
        var s = Summary(from: m.from, subject: m.subject,
                        preview: String(m.text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200)))
        s.to = m.to
        s.cc = m.cc
        s.date = iso.format(m.date)
        s.size = Double(raw.count)
        s.attachments = m.attachments.count
        s.messageId = m.messageId
        s.inReplyTo = m.inReplyTo
        s.references = m.references
        s.deliveredTo = deliveredTo
        return s
    }

    /// One encrypted copy of a message for one mailbox, as `/v1/send` and `/v1/drafts` take it.
    struct SealedCopy: Codable, Sendable {
        var id: String
        var kind: String
        var wrappedKeys: [WrappedMessageKey]
        var summary: VSP.Envelope
        var body: String
        var state: VSP.Envelope?

        /// `state` is always sent, as null when there is none: the Mail API wants the key.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(kind, forKey: .kind)
            try c.encode(wrappedKeys, forKey: .wrappedKeys)
            try c.encode(summary, forKey: .summary)
            try c.encode(body, forKey: .body)
            try c.encode(state, forKey: .state)
        }
    }

    /// Wrapped to the mailbox's address keys (id and X-Wing public key), with a fresh message key of its own.
    static func sealCopy(_ raw: Data, summary: Summary, keys: [(id: String, xwing: Data)], kind: String, state: State? = nil,
                         id: String = UUID().uuidString.lowercased()) throws -> SealedCopy {
        var messageKey = Data.random(32)
        defer { messageKey.resetBytes(in: 0..<messageKey.count) }
        return SealedCopy(
            id: id, kind: kind,
            wrappedKeys: try keys.map { try wrapMessageKey(xwingPublic: $0.xwing, messageKey: messageKey, messageId: id, keyId: $0.id) },
            summary: try encryptSummary(messageKey, summary, messageId: id),
            body: try encryptBody(messageKey, raw, messageId: id).base64URL,
            state: try state.map { try encryptState(messageKey, $0, messageId: id) })
    }
}
