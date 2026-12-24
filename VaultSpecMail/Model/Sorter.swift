import Foundation

/// A section of the inbox. The same JSON as the web app's shared settings.
nonisolated struct MailSection: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    /// "var(--text)" for Primary (the text colour), otherwise #rrggbb.
    var color: String
    /// One of `Sorter.sectionIcons`. Missing on sections saved before icons existed: use `Sorter.iconOf`.
    var icon: String?
    var description: String
    var builtin: Bool
    var hidden: Bool

    init(id: String, name: String, color: String, icon: String?, description: String, builtin: Bool, hidden: Bool) {
        self.id = id; self.name = name; self.color = color; self.icon = icon
        self.description = description; self.builtin = builtin; self.hidden = hidden
    }

    /// Settings saved by older versions may lack the later fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? Sorter.textColor
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        builtin = try c.decodeIfPresent(Bool.self, forKey: .builtin) ?? false
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    }
}

nonisolated struct Rule: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    /// sender, domain or subject
    var kind: String
    var value: String
    var sectionId: String
    /// you or default
    var source: String
    var enabled: Bool

    init(id: String, kind: String, value: String, sectionId: String, source: String, enabled: Bool) {
        self.id = id; self.kind = kind; self.value = value; self.sectionId = sectionId; self.source = source; self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        value = try c.decode(String.self, forKey: .value)
        sectionId = try c.decode(String.self, forKey: .sectionId)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "you"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

nonisolated struct Person: Codable, Equatable, Hashable, Sendable {
    var name: String = ""
    var email: String

    init(name: String = "", email: String) {
        self.name = name
        self.email = email
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        email = try c.decode(String.self, forKey: .email)
    }

    /// The name, or the address when there's no name.
    var shown: String { name.isEmpty ? email : name }
}

/// What the sorter reads from a decrypted message.
nonisolated struct Sortable: Equatable, Sendable {
    var from: Person
    var subject: String
    var listUnsubscribe = false
    var sectionOverride: String? = nil
}

nonisolated struct Placement: Equatable, Sendable {
    var sectionId: String
    var reason: String
    var ruleId: String? = nil
}

/// On-device sorting: a port of vaultspec-mail web/src/sorter.ts (and Android sort/Sorter.kt). Runs after a message
/// is decrypted, so the server never learns a message's section. Order: a message you moved by hand, then your rules
/// (top first), then the built-in heuristics. spec/sorter-vectors.json (made from the web code) checks the answers.
nonisolated enum Sorter {
    static let textColor = "var(--text)"

    /// Colours offered for new sections, in the web app's order.
    static let palette = [textColor, "#4f7bff", "#34d399", "#22d3ee", "#ffb020", "#ff3d86", "#a3e635", "#ff6a45", "#c084fc", "#ffd23f", "#f472b6"]

    /// Icons a section can have (stored names, kept from the old Lucide set; drawn with Phosphor). The first six are the
    /// built-in sections' own.
    static let sectionIcons = ["user", "briefcase", "receipt", "bell", "newspaper", "users", "tag", "plane", "house", "landmark", "shopping-bag",
                               "graduation-cap", "heart-pulse", "code", "car", "gamepad-2", "utensils", "star"]

    private static let builtinIcons = ["primary": "user", "work": "briefcase", "transactional": "receipt", "updates": "bell",
                                       "newsletters": "newspaper", "social": "users"]

    /// A section's icon, with a fallback for sections saved before icons (or with one this version doesn't know).
    static func iconOf(_ section: MailSection) -> String {
        if let icon = section.icon, sectionIcons.contains(icon) { return icon }
        return builtinIcons[section.id] ?? "tag"
    }

    static let defaultSections = [
        MailSection(id: "primary", name: "Primary", color: textColor, icon: "user", description: "People you know and mail that needs you.", builtin: true, hidden: false),
        MailSection(id: "work", name: "Work", color: "#4f7bff", icon: "briefcase", description: "Colleagues, clients and the tools you work in.", builtin: true, hidden: false),
        MailSection(id: "transactional", name: "Transactional", color: "#34d399", icon: "receipt", description: "Receipts, orders, payments, bookings and sign-in codes.", builtin: true, hidden: false),
        MailSection(id: "updates", name: "Updates", color: "#22d3ee", icon: "bell", description: "Notifications and alerts from services you use.", builtin: true, hidden: false),
        MailSection(id: "newsletters", name: "Newsletters", color: "#ffb020", icon: "newspaper", description: "Mailing lists and newsletters you subscribed to.", builtin: true, hidden: false),
        MailSection(id: "social", name: "Social", color: "#ff3d86", icon: "users", description: "Social networks and community sites.", builtin: true, hidden: false),
    ]

    static func domainOf(_ email: String) -> String {
        guard let at = email.lastIndex(of: "@") else { return email.lowercased() }
        return String(email[email.index(after: at)...]).lowercased()
    }

    private static let vaultSpecDomains = ["vaultspecmail.com", "vaultspec.me"]
    static func isVaultSpec(_ email: String) -> Bool { vaultSpecDomains.contains(domainOf(email.trimmingCharacters(in: .whitespaces))) }

    private static let social = ["linkedin.com", "instagram.com", "facebookmail.com", "x.com", "reddit.com", "discord.com"]
    private static let payment = ["razorpay.com", "stripe.com", "paypal.com", "paytm.com"]
    nonisolated(unsafe) private static let transactionalWords =
        try! Regex(#"\b(receipt|invoice|order|shipped|delivered|payment|paid|booking|confirmed|statement|refund|otp|verification code|sign-in code|ticket)\b"#)
            .ignoresCase().wordBoundaryKind(.simple)
    nonisolated(unsafe) private static let notifyLocal = try! Regex(#"^(no-?reply|notifications?|alerts?|noreply|do-not-reply|updates?)\b"#).ignoresCase().wordBoundaryKind(.simple)

    private static func matches(_ rule: Rule, _ m: Sortable) -> Bool {
        let v = rule.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if v.isEmpty { return false }
        switch rule.kind {
        case "sender": return m.from.email.lowercased() == v
        case "domain":
            let d = domainOf(m.from.email)
            return d == v || d.hasSuffix(".\(v)")
        default: return m.subject.lowercased().contains(v)
        }
    }

    static func ruleText(_ rule: Rule) -> String {
        switch rule.kind {
        case "sender": "Mail from \(rule.value)"
        case "domain": "Mail from anyone at \(rule.value)"
        default: "Subject contains “\(rule.value)”"
        }
    }

    static func classify(_ m: Sortable, rules: [Rule], sections: [MailSection], contacts: [String]) -> Placement {
        func exists(_ id: String) -> Bool { sections.contains { $0.id == id } }
        if let o = m.sectionOverride, exists(o) { return Placement(sectionId: o, reason: "you moved this message here") }

        for r in rules where r.enabled && exists(r.sectionId) && matches(r, m) {
            let why = r.source == "you" ? "of a rule you made" : "of a built-in rule"
            var text = ruleText(r)
            if text.hasPrefix("Mail") { text = "mail" + text.dropFirst(4) }
            return Placement(sectionId: r.sectionId, reason: "\(why): \(text)", ruleId: r.id)
        }

        let d = domainOf(m.from.email)
        let local = m.from.email.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? m.from.email
        if payment.contains(d) { return Placement(sectionId: "transactional", reason: "it’s a receipt from a payment service") }
        if social.contains(where: { d == $0 || d.hasSuffix(".\($0)") }) { return Placement(sectionId: "social", reason: "it’s from a social network") }
        if m.subject.contains(transactionalWords) && !contacts.contains(m.from.email) {
            return Placement(sectionId: "transactional", reason: "it looks like an order, payment or booking")
        }
        if m.listUnsubscribe { return Placement(sectionId: "newsletters", reason: "it’s from a mailing list you can unsubscribe from") }
        if local.contains(notifyLocal) { return Placement(sectionId: "updates", reason: "it’s an automatic notification") }
        if contacts.contains(m.from.email) { return Placement(sectionId: "primary", reason: "the sender is in your contacts") }
        return Placement(sectionId: "primary", reason: "it’s from a person, not a service")
    }

    /// A sender rule beats an older rule for the same sender; a new rule goes to the top so it wins.
    static func addRule(_ rules: [Rule], _ rule: Rule) -> [Rule] {
        [rule] + rules.filter { !($0.kind == rule.kind && $0.value.lowercased() == rule.value.lowercased()) }
    }
}
