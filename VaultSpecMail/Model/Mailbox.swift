import Foundation
import Observation

/// What the list shows: one inbox section, a folder, starred mail, or the settings screen.
enum Place: Hashable, Sendable {
    case section(String)
    case folder(Folder)
    case starred
    case settings
    /// Your sorting rules and sections.
    case sorting

    /// A full-width page in place of the list and reader.
    var isPage: Bool { self == .settings || self == .sorting }
}

/// The mailbox the screens show. The sample inbox is held in memory: moves, rules and stars last until the app
/// closes, as on the web and Android. A signed-in one hands each change to `onState` and `onSettings`, which seal and
/// save it (see LiveMail).
@Observable
final class Mailbox {
    let me: Person
    let contacts: [String]
    /// Signed in, not the sample.
    let live: Bool
    var messages: [Message]
    var sections: [MailSection] = Sorter.defaultSections
    var rules: [Rule]
    @ObservationIgnored var onState: ((Message) -> Void)?
    @ObservationIgnored var onSettings: (() -> Void)?

    init(_ sample: SampleMail) {
        me = sample.me
        contacts = sample.contacts
        live = false
        messages = sample.messages.sorted { $0.date > $1.date }
        rules = sample.rules
    }

    /// A signed-in mailbox, empty until the copy on the device and the server fill it. No rules until settings load,
    /// as on the web.
    init(me: Person) {
        self.me = me
        contacts = []
        live = true
        messages = []
        rules = []
    }

    /// Your own addresses, for leaving yourself out of reply all.
    var mine: [String] = []

    func placement(_ m: Message) -> Placement {
        Sorter.classify(m.sortable, rules: rules, sections: sections, contacts: contacts)
    }

    func section(_ id: String) -> MailSection? { sections.first { $0.id == id } }

    var visibleSections: [MailSection] { sections.filter { !$0.hidden } }

    func messages(in place: Place) -> [Message] {
        switch place {
        case .section(let id): messages.filter { $0.folder == .inbox && placement($0).sectionId == id }
        case .folder(let f): messages.filter { $0.folder == f }
        case .starred: messages.filter { $0.starred && $0.folder != .trash }
        case .settings, .sorting: []
        }
    }

    func unread(_ place: Place) -> Int { messages(in: place).count { $0.unread } }

    func message(_ id: String?) -> Message? {
        guard let id else { return nil }
        return messages.first { $0.id == id }
    }

    func update(_ id: String, _ change: (inout Message) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        let before = messages[i]
        change(&messages[i])
        let after = messages[i]
        if before.unread != after.unread || before.starred != after.starred || before.folder != after.folder
            || before.sectionOverride != after.sectionOverride { onState?(after) }
    }

    /// New and changed mail from a sync. A message already open keeps its decrypted body; its state comes from the server.
    func synced(_ upserts: [Message], deletes: [String]) {
        let gone = Set(deletes)
        var byId = Dictionary(upserts.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let kept: [Message] = messages.filter { !gone.contains($0.id) }.map { m in
            guard var u = byId.removeValue(forKey: m.id) else { return m }
            if m.bodyLoaded { u.body = m.body; u.html = m.html; u.attachments = m.attachments; u.bodyLoaded = true }
            return u
        }
        messages = (Array(byId.values) + kept).sorted { $0.date > $1.date }
    }

    /// Replaces a message with its whole decrypted self, keeping state changed while it was opening.
    func loaded(_ full: Message) {
        guard let i = messages.firstIndex(where: { $0.id == full.id }) else { return }
        let now = messages[i]
        var m = full
        m.unread = now.unread; m.starred = now.starred; m.folder = now.folder; m.sectionOverride = now.sectionOverride
        messages[i] = m
    }

    /// Sections and rules from the account's shared settings.
    func apply(_ settings: VSM.Settings) {
        sections = settings.sections
        rules = settings.rules
    }

    var settings: VSM.Settings { VSM.Settings(sections: sections, rules: rules) }

    func remove(_ id: String) { messages.removeAll { $0.id == id } }

    // The sample inbox: what's written stays on this screen only, as on the web and Android

    private static func paragraphs(_ text: String) -> [String] {
        text.split(separator: /\n{2,}/).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    func sampleSend(_ d: Draft) {
        if let id = d.id { messages.removeAll { $0.id == id && $0.folder == .drafts } }
        let m = Message(id: UUID().uuidString, from: Person(name: me.name, email: d.from.isEmpty ? me.email : d.from), to: d.to, cc: d.cc,
                        subject: d.subject.trimmingCharacters(in: .whitespaces).isEmpty ? "(No subject)" : d.subject,
                        body: Self.paragraphs(d.text), date: .now, folder: .sent, e2e: (d.to + d.cc).allSatisfy { isVaultSpecAddress($0.email) })
        messages.insert(m, at: 0)
    }

    func sampleDraft(_ d: Draft) {
        let id = d.id ?? UUID().uuidString
        messages.removeAll { $0.id == id }
        messages.insert(Message(id: id, from: me, to: d.to, cc: d.cc,
                                subject: d.subject.trimmingCharacters(in: .whitespaces).isEmpty ? "(No subject)" : d.subject,
                                body: Self.paragraphs(d.text), date: .now, folder: .drafts), at: 0)
    }

    /// Move one message, or with `always` every message from its sender (a rule). Out of Spam too, as on the web.
    func move(_ m: Message, to sectionId: String, always: Bool) {
        if always {
            addRule(Rule(id: UUID().uuidString, kind: "sender", value: m.from.email.lowercased(), sectionId: sectionId, source: "you", enabled: true))
        } else {
            update(m.id) {
                $0.sectionOverride = sectionId
                if $0.folder == .spam { $0.folder = .inbox }
            }
        }
    }

    /// A new rule goes first. It now decides for that sender, so hand moves that would hide it are cleared.
    func addRule(_ rule: Rule) {
        let v = rule.value.lowercased()
        if rule.kind == "sender" || rule.kind == "domain" {
            for m in messages {
                let e = m.from.email.lowercased()
                guard rule.kind == "sender" ? e == v : e.hasSuffix("@\(v)") else { continue }
                update(m.id) {
                    $0.sectionOverride = nil
                    if $0.folder == .spam { $0.folder = .inbox }
                }
            }
        }
        setRules(Sorter.addRule(rules, rule))
    }

    // Sections and rules: the same edits as the web's store, saved to the account's shared settings

    private func setRules(_ list: [Rule]) { rules = list; onSettings?() }
    private func setSections(_ list: [MailSection]) { sections = list; onSettings?() }

    private static func swapped<T>(_ list: [T], _ i: Int, by: Int) -> [T] {
        let j = i + by
        guard list.indices.contains(i), list.indices.contains(j) else { return list }
        var l = list
        l.swapAt(i, j)
        return l
    }

    func updateRule(_ id: String, _ change: (inout Rule) -> Void) {
        setRules(rules.map { r in var r = r; if r.id == id { change(&r) }; return r })
    }

    func deleteRule(_ id: String) { setRules(rules.filter { $0.id != id }) }

    /// Moves a rule within its own group (yours, or built in).
    func reorderRule(_ id: String, by: Int) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        let group = rules.indices.filter { rules[$0].source == rules[i].source }
        guard let at = group.firstIndex(of: i), group.indices.contains(at + by) else { return }
        setRules(Self.swapped(rules, i, by: group[at + by] - i))
    }

    func addSection(_ section: MailSection) { setSections(sections + [section]) }

    func updateSection(_ id: String, _ change: (inout MailSection) -> Void) {
        setSections(sections.map { s in var s = s; if s.id == id { change(&s) }; return s })
    }

    func reorderSection(_ id: String, by: Int) {
        guard let i = sections.firstIndex(where: { $0.id == id }) else { return }
        setSections(Self.swapped(sections, i, by: by))
    }

    /// Only sections you made. Its mail goes back through the rules, and rules that pointed at it go.
    func deleteSection(_ id: String) {
        guard let s = section(id), !s.builtin else { return }
        for m in messages where m.sectionOverride == id { update(m.id) { $0.sectionOverride = nil } }
        rules.removeAll { $0.sectionId == id }
        setSections(sections.filter { $0.id != id })
    }

    /// How many inbox messages each section holds now.
    func counts() -> [String: Int] {
        Dictionary(grouping: messages.filter { $0.folder == .inbox }) { placement($0).sectionId }.mapValues(\.count)
    }
}
