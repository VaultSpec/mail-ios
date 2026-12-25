import Foundation

/// What's being written: a new message, a reply, a forward or a saved draft opened again. The same as Android's Draft.
nonisolated struct Draft: Equatable, Sendable {
    /// Set once it's a draft kept on the server (or one in the sample inbox): saving replaces it, sending removes it.
    var id: String? = nil
    var from = ""
    var to: [Person] = []
    var cc: [Person] = []
    var subject = ""
    var text = ""
    var inReplyTo: String? = nil
    var references: [String] = []
    var files: [VSM.OutFile] = []

    /// Anything worth keeping as a draft.
    var worthKeeping: Bool {
        !to.isEmpty || !cc.isEmpty || !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty
    }
}

/// Mail between VaultSpec addresses is end-to-end encrypted; anything else goes through the Mail server.
nonisolated func isVaultSpecAddress(_ email: String) -> Bool {
    email.trimmingCharacters(in: .whitespaces).range(of: "@(vaultspecmail\\.com|vaultspec\\.me)$", options: [.regularExpression, .caseInsensitive]) != nil
}

/// Starting points, the same as the web's reply and Android's Drafts.
nonisolated enum Drafts {
    private static func re(_ subject: String) -> String {
        subject.range(of: "^re:", options: [.regularExpression, .caseInsensitive]) != nil ? subject : "Re: \(subject)"
    }

    private static func clean(_ subject: String) -> String { subject == "(No subject)" ? "" : subject }

    private static func has(_ list: [Person], _ email: String) -> Bool { list.contains { $0.email.caseInsensitiveCompare(email) == .orderedSame } }

    /// Which of your addresses it came to, so the answer goes out from the same one.
    private static func ownAddress(_ m: Message, _ mine: [String]) -> String {
        mine.first { has(m.to + m.cc, $0) } ?? ""
    }

    /// Threading: a reply points at the message, so it joins the same conversation in every mail app. From Sent it's
    /// "Write again": the same people, a fresh conversation.
    static func reply(_ m: Message, mine: [String], all: Bool) -> Draft {
        let sent = m.folder == .sent
        let base = sent ? m.to : [m.from]
        let others = all ? (m.to + m.cc).filter { p in !mine.contains { $0.caseInsensitiveCompare(p.email) == .orderedSame } && !has(base, p.email) } : []
        return Draft(
            from: sent ? m.from.email : ownAddress(m, mine),
            to: sent || !all ? base : base + others.filter { has(m.to, $0.email) },
            cc: all ? others.filter { has(m.cc, $0.email) } : [],
            subject: sent ? clean(m.subject) : re(clean(m.subject)),
            inReplyTo: sent ? nil : m.messageId,
            references: sent || m.messageId == nil ? [] : m.references + [m.messageId!])
    }

    static func forward(_ m: Message, files: [VSM.OutFile], mine: [String]) -> Draft {
        let subject = clean(m.subject)
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        let from = !m.from.name.isEmpty && m.from.name != m.from.email ? "\(m.from.name) <\(m.from.email)>" : m.from.email
        var header = "\n\n---------- Forwarded message ----------\nFrom: \(from)\nDate: \(f.string(from: m.date))\nSubject: \(subject)\n"
        if !m.to.isEmpty { header += "To: \(m.to.map(\.email).joined(separator: ", "))\n" }
        header += "\n"
        return Draft(
            from: ownAddress(m, mine),
            subject: subject.range(of: "^fwd?:", options: [.regularExpression, .caseInsensitive]) != nil ? subject : "Fwd: \(subject)",
            text: header + m.body.joined(separator: "\n\n"), files: files)
    }

    /// A saved draft, opened to carry on writing.
    static func edit(_ m: Message, files: [VSM.OutFile]) -> Draft {
        Draft(id: m.id, from: m.from.email, to: m.to, cc: m.cc, subject: clean(m.subject), text: m.body.joined(separator: "\n\n"),
              inReplyTo: m.inReplyTo, references: m.references, files: files)
    }
}
