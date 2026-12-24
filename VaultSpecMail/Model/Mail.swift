import Foundation

/// Where a message lives. Sections only apply in the inbox.
nonisolated enum Folder: String, CaseIterable, Sendable {
    case inbox, drafts, sent, archive, spam, trash

    var label: String {
        switch self {
        case .inbox: "Inbox"
        case .drafts: "Drafts"
        case .sent: "Sent"
        case .archive: "Archive"
        case .spam: "Spam"
        case .trash: "Trash"
        }
    }

    var icon: Ph {
        switch self {
        case .inbox: .tray
        case .drafts: .fileText
        case .sent: .send
        case .archive: .archive
        case .spam: .spam
        case .trash: .trash
        }
    }
}

nonisolated struct Attachment: Codable, Equatable, Hashable, Sendable {
    var name: String
    var size: String
    var type: String = ""
    /// Finds the decrypted bytes of a signed-in message's file (held in memory only, see MailSession.file).
    var index = -1
}

/// A decrypted message as the app shows it. The same shape as the web's Message and Android's data/Mail.kt.
nonisolated struct Message: Equatable, Identifiable, Sendable {
    var id: String
    var from: Person
    var to: [Person] = []
    var cc: [Person] = []
    var subject: String
    var body: [String] = []
    /// Label and value rows of a receipt.
    var receipt: [[String]] = []
    var attachments: [Attachment] = []
    var date: Date
    var unread = false
    var starred = false
    var folder: Folder = .inbox
    /// Sent between VaultSpec addresses: end-to-end encrypted. Otherwise encrypted on arrival.
    var e2e = false
    var listUnsubscribe = false
    /// Set when you move one message without making a rule.
    var sectionOverride: String? = nil
    /// inbox, sent or draft: how the Mail server stored it.
    var kind = "inbox"
    /// Sender checks made when it arrived, and delivery-failure details.
    var auth: VSM.Auth? = nil
    var bounce: VSM.Bounce? = nil
    /// Threading headers, for replies (phase 4).
    var messageId: String? = nil
    var inReplyTo: String? = nil
    var references: [String] = []
    /// Came from the Mail server (not sample data); `bodyLoaded` once the whole message was decrypted here.
    var remote = false
    var bodyLoaded = false
    /// The message's HTML, cleaned, in memory only while Mail is open (shown in the locked-down viewer).
    var html: String? = nil

    var sortable: Sortable { Sortable(from: from, subject: subject, listUnsubscribe: listUnsubscribe, sectionOverride: sectionOverride) }

    var preview: String {
        body.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Your own mail is listed by who it's to.
    var outgoing: Bool { folder == .sent || folder == .drafts }
}

/// The sample inbox: the same people and messages as the web's "look around" mode and Mail for Android
/// (sample-mail.json). Every name, address and amount is made up.
struct SampleMail: Sendable {
    let me: Person
    let contacts: [String]
    let rules: [Rule]
    let messages: [Message]

    private struct File: Decodable {
        let me: Person
        let contacts: [String]
        let rules: [Rule]
        let messages: [Raw]
    }

    private struct Raw: Decodable {
        let id: String
        let from: Person
        var to: [Person]?
        let subject: String
        var body: [String]?
        var receipt: [[String]]?
        var attachments: [RawAttachment]?
        let minutesAgo: Double
        var unread: Bool?
        var starred: Bool?
        var folder: String?
        var e2e: Bool?
        var listUnsubscribe: Bool?
    }

    private struct RawAttachment: Decodable {
        let name: String
        let size: String
        var type: String?
    }

    static func load(from data: Data, now: Date = .now) throws -> SampleMail {
        let f = try JSONDecoder().decode(File.self, from: data)
        let messages = f.messages.map { r in
            Message(id: r.id, from: r.from, to: r.to ?? [], subject: r.subject, body: r.body ?? [], receipt: r.receipt ?? [],
                    attachments: (r.attachments ?? []).map { Attachment(name: $0.name, size: $0.size, type: $0.type ?? "") },
                    date: now.addingTimeInterval(-r.minutesAgo * 60), unread: r.unread ?? false, starred: r.starred ?? false,
                    folder: Folder(rawValue: r.folder ?? "inbox") ?? .inbox, e2e: r.e2e ?? false, listUnsubscribe: r.listUnsubscribe ?? false)
        }
        return SampleMail(me: f.me, contacts: f.contacts, rules: f.rules, messages: messages)
    }

    /// The copy bundled with the app.
    static func bundled(now: Date = .now) -> SampleMail {
        guard let url = Bundle.main.url(forResource: "sample-mail", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sample = try? load(from: data, now: now) else {
            return SampleMail(me: Person(name: "Asha Verma", email: "asha@vaultspecmail.com"), contacts: [], rules: [], messages: [])
        }
        return sample
    }
}

// MARK: Dates (the web's when(), web/src/ui/bits.tsx)

enum MailDates {
    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = zone
        f.dateFormat = format
        return f
    }

    /// 14:05 today, Yesterday, Tue within a week, else 3 Dec.
    static func short(_ date: Date, now: Date = .now, zone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 0 { return formatter("HH:mm", zone).string(from: date) }
        if days == 1 { return "Yesterday" }
        if days < 7 { return formatter("EEE", zone).string(from: date) }
        return formatter("d MMM", zone).string(from: date)
    }

    /// Tue 3 Dec, 14:05
    static func long(_ date: Date, zone: TimeZone = .current) -> String {
        formatter("EEE d MMM, HH:mm", zone).string(from: date)
    }
}
