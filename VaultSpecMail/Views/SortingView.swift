import SwiftUI

/// Sorting: your rules and sections, the same screen as the web's and Android's. Edits are saved to the account's
/// settings, sealed on this device, so every device sorts the same way and the server never learns them.
struct SortingView: View {
    let box: Mailbox
    let ui: MailUI
    let menu: (() -> Void)?
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    if let menu {
                        Button(action: menu) {
                            PhIcon(.list, size: 22, color: p.text).frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Sections and folders")
                        .padding(.leading, -10).padding(.trailing, Space.xs)
                    }
                    Text("Sorting").font(Fonts.headline).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
                }
                .frame(minHeight: 56)
                Text(box.live
                     ? "VaultSpec Mail sorts your inbox on this \(deviceWord), after each message is decrypted. Your sections and rules are encrypted and synced to your other devices, so the server never learns them."
                     : "VaultSpec Mail sorts your inbox on the device, after each message is decrypted. In the sample, changes last until Mail closes.")
                    .font(Fonts.bodyMedium).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
                tabs.padding(.vertical, Space.lg)
                if ui.sortingTab == 0 { RulesTab(box: box) } else { SectionsTab(box: box) }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.sm)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Rules", "Sections"].enumerated()), id: \.offset) { i, label in
                let on = ui.sortingTab == i
                Button { ui.sortingTab = i } label: {
                    Text(label).font(Fonts.label).foregroundStyle(on ? p.text : p.muted)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? p.raised : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(4)
        .background(p.surface, in: .capsule)
        .overlay(Capsule().stroke(p.outline, lineWidth: 1))
    }
}

// MARK: Rules

/// After your rules, the built-in checks, in the web's words.
private let alwaysOn: [(String, String)] = [
    ("Receipts from payment services, like Razorpay and Stripe", "transactional"),
    ("Social networks, like LinkedIn and Instagram", "social"),
    ("Orders, payments, bookings and statements", "transactional"),
    ("Mailing lists you can unsubscribe from", "newsletters"),
    ("Automatic notifications (no-reply, alerts)", "updates"),
    ("Everything else from a person", "primary"),
]

private let ruleKinds: [(String, String)] = [("sender", "Mail from address"), ("domain", "Mail from domain"), ("subject", "Subject contains")]

private struct RulesTab: View {
    let box: Mailbox
    @Environment(\.palette) private var p

    var body: some View {
        let mine = box.rules.filter { $0.source == "you" }
        let builtIn = box.rules.filter { $0.source == "default" }
        VStack(alignment: .leading, spacing: Space.sm) {
            GroupHeading(title: "Your rules", detail: "Checked first, top to bottom")
            if mine.isEmpty {
                Text("No rules yet. Move a message to another section and tick \u{201C}Always for this sender\u{201D}, or add one below.")
                    .font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, Space.xs)
            }
            ForEach(mine) { r in RuleCard(box: box, rule: r, first: r.id == mine.first?.id, last: r.id == mine.last?.id) }
            AddRule(box: box)
            if !builtIn.isEmpty {
                GroupHeading(title: "Built in", detail: "Starter rules you can change or turn off")
                ForEach(builtIn) { r in RuleCard(box: box, rule: r, first: r.id == builtIn.first?.id, last: r.id == builtIn.last?.id) }
            }
            GroupHeading(title: "Then by what the message is", detail: "After your rules, VaultSpec Mail sorts with these checks")
            Card {
                ForEach(Array(alwaysOn.enumerated()), id: \.offset) { i, line in
                    if i > 0 { Hairline() }
                    HStack(spacing: Space.sm) {
                        Text(line.0).font(Fonts.bodySmall).foregroundStyle(p.body).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Space.sm)
                        if let s = box.section(line.1) { SectionChip(section: s) }
                    }
                    .padding(.vertical, Space.sm)
                    .accessibilityElement(children: .combine)
                }
            }
            Note(text: "Spam is checked by the server when mail arrives, before it's encrypted, using the sender's SPF, DKIM and DMARC results and a spam score. Sections never leave your devices.")
        }
    }
}

private struct RuleCard: View {
    let box: Mailbox
    let rule: Rule
    let first: Bool
    let last: Bool
    @Environment(\.palette) private var p

    var body: some View {
        let text = Sorter.ruleText(rule)
        Card(bottom: Space.xs) {
            Toggle(isOn: Binding(get: { rule.enabled }, set: { on in box.updateRule(rule.id) { $0.enabled = on } })) {
                Text(text).font(Fonts.bodyMedium.weight(.medium)).foregroundStyle(p.text)
                    .opacity(rule.enabled ? 1 : 0.55)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .tint(p.accent)
            .accessibilityLabel("Rule on: \(text)")
            HStack(spacing: 0) {
                PhIcon(.arrowRight, size: 15, color: p.faint).padding(.trailing, Space.sm)
                SectionPicker(box: box, value: rule.sectionId, label: "Goes to section") { id in box.updateRule(rule.id) { $0.sectionId = id } }
                Spacer(minLength: 0)
                SmallIcon(icon: .arrowUp, label: "Move up: \(text)", enabled: !first) { box.reorderRule(rule.id, by: -1) }
                SmallIcon(icon: .arrowDown, label: "Move down: \(text)", enabled: !last) { box.reorderRule(rule.id, by: 1) }
                SmallIcon(icon: .trash, label: "Delete rule: \(text)") { box.deleteRule(rule.id) }.padding(.trailing, -12)
            }
            .padding(.top, Space.xs)
        }
    }
}

private struct AddRule: View {
    let box: Mailbox
    @Environment(\.palette) private var p
    @State private var kind = "sender"
    @State private var value = ""
    @State private var sectionId: String?

    private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        let v = trimmed
        guard !v.isEmpty, !v.contains(" ") else { return v.isEmpty ? false : kind == "subject" }
        switch kind {
        case "sender": return v.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil
        case "domain": return v.wholeMatch(of: /[^\s@]+\.[^\s@]+/) != nil
        default: return true
        }
    }

    var body: some View {
        let target = sectionId ?? (box.sections.count > 1 ? box.sections[1].id : box.sections.first?.id ?? "primary")
        Card {
            Text("Add a rule").font(Fonts.titleSmall).foregroundStyle(p.text).padding(.bottom, Space.sm)
            Menu {
                ForEach(ruleKinds, id: \.0) { k in
                    Button { kind = k.0 } label: { if k.0 == kind { Label(k.1, systemImage: "checkmark") } else { Text(k.1) } }
                }
            } label: {
                HStack {
                    Text(ruleKinds.first { $0.0 == kind }?.1 ?? "").font(Fonts.bodyLarge).foregroundStyle(p.text)
                    Spacer()
                    PhIcon(.caretDown, size: 16, color: p.muted)
                }
                .padding(.horizontal, Space.lg)
                .frame(minHeight: 52)
                .background(p.surface, in: .rect(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.strong, lineWidth: 1))
                .contentShape(.rect)
            }
            .accessibilityLabel("When, \(ruleKinds.first { $0.0 == kind }?.1 ?? "")")
            InputField(text: $value, placeholder: kind == "sender" ? "ravi@acme.in" : kind == "domain" ? "acme.in" : "invoice",
                       label: "Value", keyboard: kind == "subject" ? .default : .emailAddress)
                .padding(.top, Space.sm)
                .onSubmit(add)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.sm) { putIn(target); Spacer(minLength: 0); addButton(target) }
                VStack(alignment: .leading, spacing: Space.md) { putIn(target); addButton(target) }
            }
            .padding(.top, Space.md)
        }
    }

    private func putIn(_ target: String) -> some View {
        HStack(spacing: Space.sm) {
            Text("Put it in").font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize()
            SectionPicker(box: box, value: target, label: "Put it in") { sectionId = $0 }
        }
    }

    private func addButton(_ target: String) -> some View {
        PrimaryButton(title: "Add rule", icon: .plus) { add(target) }.disabled(!valid)
    }

    private func add() {
        add(sectionId ?? (box.sections.count > 1 ? box.sections[1].id : box.sections.first?.id ?? "primary"))
    }

    private func add(_ target: String) {
        guard valid else { return }
        box.addRule(Rule(id: UUID().uuidString.lowercased(), kind: kind, value: trimmed.lowercased(), sectionId: target, source: "you", enabled: true))
        value = ""
    }
}

// MARK: Sections

private struct SectionsTab: View {
    let box: Mailbox
    @Environment(\.palette) private var p
    @State private var formKey = 0

    var body: some View {
        let counts = box.counts()
        VStack(alignment: .leading, spacing: Space.sm) {
            GroupHeading(title: "Your sections", detail: "In the order the menu shows them")
            ForEach(Array(box.sections.enumerated()), id: \.element.id) { i, s in
                SectionCard(box: box, section: s, count: counts[s.id] ?? 0, first: i == 0, last: i == box.sections.count - 1)
            }
            GroupHeading(title: "New section", detail: nil)
            Card {
                SectionForm(initial: MailSection(id: "", name: "", color: Sorter.palette.first { c in !box.sections.contains { $0.color == c } } ?? Sorter.palette[6],
                                                 icon: "tag", description: "", builtin: false, hidden: false),
                            submit: "Add section", onCancel: nil) { look in
                    var s = look
                    s.id = "s" + UUID().uuidString.lowercased().prefix(8)
                    box.addSection(s)
                    formKey += 1
                }
                .id(formKey)
            }
            Note(text: "Hidden sections still sort mail; you can show them again here. Deleting a section you made sends its mail back through the rules, and removes rules that pointed at it.")
        }
    }
}

private struct SectionCard: View {
    let box: Mailbox
    let section: MailSection
    let count: Int
    let first: Bool
    let last: Bool
    @Environment(\.palette) private var p
    @State private var editing = false
    @State private var confirming = false

    var body: some View {
        let s = section
        Card(bottom: editing ? Space.lg : Space.xs) {
            HStack(spacing: Space.md) {
                SectionMark(section: s, size: 20)
                    .frame(width: 40, height: 40)
                    .background(p.raised, in: .rect(cornerRadius: Radius.small))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.sm) {
                        Text(s.name).font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                        if !s.builtin {
                            Text("Yours").font(Fonts.labelSmall).foregroundStyle(p.muted)
                                .padding(.horizontal, 8).padding(.vertical, 2).background(p.raised, in: .capsule)
                        }
                        if s.hidden { Text("Hidden").font(Fonts.labelSmall).foregroundStyle(p.muted) }
                    }
                    Text("\(s.description.isEmpty ? "No description" : s.description) · \(count) in inbox")
                        .font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .opacity(s.hidden ? 0.55 : 1)
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                SmallIcon(icon: .pencil, label: "Edit \(s.name)") { editing.toggle() }
                SmallIcon(icon: s.hidden ? .eyeSlash : .eye, label: s.hidden ? "Show \(s.name)" : "Hide \(s.name)", enabled: s.id != "primary") {
                    box.updateSection(s.id) { $0.hidden.toggle() }
                }
                SmallIcon(icon: .arrowUp, label: "Move \(s.name) up", enabled: !first) { box.reorderSection(s.id, by: -1) }
                SmallIcon(icon: .arrowDown, label: "Move \(s.name) down", enabled: !last) { box.reorderSection(s.id, by: 1) }
                Spacer(minLength: 0)
                if !s.builtin { SmallIcon(icon: .trash, label: "Delete \(s.name)") { confirming = true }.padding(.trailing, -12) }
            }
            .padding(.leading, -12)
            if editing {
                Hairline().padding(.vertical, Space.md)
                SectionForm(initial: s, submit: "Save", onCancel: { editing = false }) { look in
                    box.updateSection(s.id) { $0.name = look.name; $0.description = look.description; $0.color = look.color; $0.icon = look.icon }
                    editing = false
                }
            }
        }
        .confirmationDialog("Delete \(s.name)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete section", role: .destructive) { box.deleteSection(s.id) }
        } message: {
            Text("Its mail is sorted again by your other rules, and rules that send mail to \(s.name) are removed. No mail is deleted.")
        }
    }
}

private let iconLabels = [
    "user": "Person", "briefcase": "Briefcase", "receipt": "Receipt", "bell": "Bell", "newspaper": "Newspaper", "users": "People",
    "tag": "Tag", "plane": "Plane", "house": "House", "landmark": "Bank", "shopping-bag": "Shopping bag",
    "graduation-cap": "Graduation cap", "heart-pulse": "Health", "code": "Code", "car": "Car", "gamepad-2": "Games",
    "utensils": "Food", "star": "Star",
]

private struct SectionForm: View {
    let initial: MailSection
    let submit: String
    let onCancel: (() -> Void)?
    let onSave: (MailSection) -> Void
    @Environment(\.palette) private var p
    @State private var name = ""
    @State private var description = ""
    @State private var color = ""
    @State private var icon = ""
    @State private var loaded = false

    var body: some View {
        let ink = p.ink({ var s = initial; s.color = color; return s }())
        VStack(alignment: .leading, spacing: 0) {
            InputField(text: Binding(get: { name }, set: { name = String($0.prefix(40)) }), placeholder: "Name, like Travel",
                       label: "Section name", capitalization: .words)
                .onSubmit(save)
            InputField(text: Binding(get: { description }, set: { description = String($0.prefix(120)) }), placeholder: "What goes here (optional)",
                       label: "Description", capitalization: .sentences)
                .padding(.top, Space.sm)
                .onSubmit(save)
            Text("Icon").font(Fonts.labelMedium).foregroundStyle(p.muted).padding(.top, Space.md).padding(.bottom, Space.xs)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(Sorter.sectionIcons, id: \.self) { i in
                    let on = icon == i
                    Button { icon = i } label: {
                        PhIcon(Ph.section(i), size: 19, color: on ? ink : p.muted)
                            .frame(width: 44, height: 44)
                            .background(on ? p.raised : .clear, in: .rect(cornerRadius: Radius.small))
                            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(on ? p.strong : p.outline, lineWidth: 1))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(iconLabels[i] ?? i)
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            Text("Colour").font(Fonts.labelMedium).foregroundStyle(p.muted).padding(.top, Space.md).padding(.bottom, Space.xs)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(Sorter.palette, id: \.self) { c in
                    let on = color == c
                    Button { color = c } label: {
                        Circle().fill(p.ink({ var s = initial; s.color = c; return s }()))
                            .padding(6)
                            .frame(width: 44, height: 44)
                            .overlay(Circle().stroke(on ? p.text : .clear, lineWidth: 2))
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c == Sorter.textColor ? "Colour: text" : "Colour \(c)")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                if let onCancel { SecondaryButton(title: "Cancel", action: onCancel) }
                PrimaryButton(title: submit, icon: onCancel == nil ? .plus : nil, action: save)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, Space.lg)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = initial.name; description = initial.description; color = initial.color; icon = Sorter.iconOf(initial)
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        var s = initial
        s.name = n; s.description = description.trimmingCharacters(in: .whitespacesAndNewlines); s.color = color; s.icon = icon
        onSave(s)
    }
}

// MARK: Parts

private struct GroupHeading: View {
    let title: String
    let detail: String?
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Fonts.titleSmall).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(Fonts.bodySmall).foregroundStyle(p.muted) }
        }
        .padding(.top, Space.lg)
        .padding(.bottom, Space.xs)
    }
}

private struct Card<Content: View>: View {
    var bottom: CGFloat = Space.lg
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            .padding(.bottom, bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.surface, in: .rect(cornerRadius: Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
    }
}

private struct SectionChip: View {
    let section: MailSection
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 6) {
            SectionMark(section: section, size: 15)
            Text(section.name).font(Fonts.labelMedium).foregroundStyle(p.text)
        }
        .padding(.horizontal, Space.md).padding(.vertical, 6)
        .background(p.raised, in: .capsule)
    }
}

/// A section chooser: the chip shows the current section; tapping lists them all (hidden ones too, as on the web).
private struct SectionPicker: View {
    let box: Mailbox
    let value: String
    let label: String
    let onPick: (String) -> Void
    @Environment(\.palette) private var p

    var body: some View {
        let current = box.section(value)
        Menu {
            ForEach(box.sections) { s in
                Button { onPick(s.id) } label: {
                    if s.id == value { Label(s.name, systemImage: "checkmark") } else { Text(s.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                if let current { SectionMark(section: current, size: 15) }
                Text(current?.name ?? "Pick a section").font(Fonts.labelMedium).foregroundStyle(p.text).lineLimit(1)
                PhIcon(.caretDown, size: 15, color: p.muted)
            }
            .fixedSize()
            .padding(.leading, Space.md).padding(.trailing, 10)
            .frame(minHeight: 40)
            .background(p.raised, in: .capsule)
            .contentShape(.capsule)
        }
        .accessibilityLabel("\(label), \(current?.name ?? "none")")
    }
}

private struct SmallIcon: View {
    let icon: Ph
    let label: String
    var enabled = true
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            PhIcon(icon, size: 18, color: enabled ? p.muted : p.faint.opacity(0.5)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

private struct Note: View {
    let text: String
    @Environment(\.palette) private var p

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            PhIcon(.info, size: 15, color: p.muted).padding(.top, 2)
            Text(text).font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Space.lg)
    }
}
