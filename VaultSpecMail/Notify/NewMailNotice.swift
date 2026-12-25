import Foundation

/// A new message's sealed row (from a push, or a background check) opened on the phone with the grant: who it's
/// from, its subject, and whether its section alerts. The server only ever handles the sealed row.
nonisolated enum NewMailNotice {
    struct Shown: Equatable, Sendable {
        var id: String
        var title: String
        var body: String
        /// Not in a section that alerts (or spam): delivered quietly to Notification Center.
        var quiet: Bool
        var sectionId: String
    }

    private static let spamActions: Set<String> = ["reject", "add header", "rewrite subject"]

    static func open(_ row: JSON, grant: NotifyGrant) -> Shown? {
        guard let id = row["id"]?.string, row["deleted"]?.bool != true, (row["kind"]?.string ?? "inbox") == "inbox",
              let wraps: [VSM.WrappedMessageKey] = try? (row["wrappedKeys"] ?? .null).decode(),
              let wrap = wraps.first(where: { grant.keys[$0.keyId] != nil }), let seed = grant.keys[wrap.keyId],
              let key = try? VSM.unwrapMessageKey(xwingSeed: seed, wrap, messageId: id),
              let envelope: VSP.Envelope = try? (row["summary"] ?? .null).decode(),
              let s = try? VSM.decryptSummary(key, envelope, messageId: id)
        else { return nil }
        var from = s.from.map { Person(name: $0.name.isEmpty ? $0.address : $0.name, email: $0.address) } ?? Person(name: "Unknown sender", email: "")
        // From another VaultSpec account: the server vouches for the sending address, whatever the message claims
        if let sentFrom = row["sentFrom"]?.string, from.email.lowercased() != sentFrom.lowercased() { from = Person(name: sentFrom, email: sentFrom) }
        let subject = s.subject.isEmpty ? "(No subject)" : s.subject
        let spam = s.spam.action.map(spamActions.contains) ?? false
        let placed = Sorter.classify(Sortable(from: from, subject: subject, listUnsubscribe: s.listUnsubscribe != nil),
                                     rules: grant.rules, sections: grant.sections, contacts: [])
        return Shown(id: id, title: from.name, body: subject, quiet: spam || !grant.notify.contains(placed.sectionId), sectionId: placed.sectionId)
    }
}
