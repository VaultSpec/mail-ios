import Foundation
import Observation

/// What the list shows: one inbox section, a folder, starred mail, or the settings screen.
enum Place: Hashable, Sendable {
    case section(String)
    case folder(Folder)
    case starred
    case settings
}

/// The mailbox the screens show. The sample inbox is held in memory: moves, rules and stars last until the app
/// closes, as on the web and Android.
@Observable
final class Mailbox {
    let me: Person
    let contacts: [String]
    var messages: [Message]
    var sections: [MailSection] = Sorter.defaultSections
    var rules: [Rule]

    init(_ sample: SampleMail) {
        me = sample.me
        contacts = sample.contacts
        messages = sample.messages.sorted { $0.date > $1.date }
        rules = sample.rules
    }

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
        case .settings: []
        }
    }

    func unread(_ place: Place) -> Int { messages(in: place).count { $0.unread } }

    func message(_ id: String?) -> Message? {
        guard let id else { return nil }
        return messages.first { $0.id == id }
    }

    func update(_ id: String, _ change: (inout Message) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[i])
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
        rules = Sorter.addRule(rules, rule)
    }

    /// How many inbox messages each section holds now.
    func counts() -> [String: Int] {
        Dictionary(grouping: messages.filter { $0.folder == .inbox }) { placement($0).sectionId }.mapValues(\.count)
    }
}
