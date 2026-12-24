import SwiftUI

/// One message, opened: the folder's choices, the subject, who it's from, the body, and why it's in its section.
struct ReaderView: View {
    let box: Mailbox
    let ui: MailUI
    let message: Message
    /// Set on a phone, where the reader is its own screen.
    let onBack: (() -> Void)?
    @Environment(\.palette) private var p

    var body: some View {
        let m = message
        let placed = box.placement(m)
        let section = box.section(placed.sectionId)
        VStack(spacing: 0) {
            toolbar(m)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.subject).font(Fonts.headline).foregroundStyle(p.text).padding(.top, Space.sm)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if m.folder == .inbox, let section {
                        Button { ui.moving = m } label: {
                            HStack(spacing: Space.sm) {
                                SectionMark(section: section)
                                Text(section.name).font(Fonts.bodySmall.weight(.medium)).foregroundStyle(p.text)
                                PhIcon(.caretDown, size: 16, color: p.muted)
                            }
                            .padding(.leading, 14).padding(.trailing, 10)
                            .frame(minHeight: 40)
                            .background(p.raised, in: .rect(cornerRadius: Radius.small))
                            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Section, \(section.name)")
                        .accessibilityHint("Move to another section")
                        .padding(.top, Space.md)
                    }
                    sender(m).padding(.top, Space.xl)
                    VStack(alignment: .leading, spacing: Space.lg) {
                        ForEach(Array(m.body.enumerated()), id: \.offset) { _, para in
                            Text(para).font(Fonts.bodyLarge).foregroundStyle(p.body).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.top, Space.xl)
                    if !m.receipt.isEmpty { Receipt(rows: m.receipt).padding(.top, Space.xl) }
                    if !m.attachments.isEmpty { attachments(m).padding(.top, Space.xl) }
                    if m.folder == .inbox, let section {
                        WhyHere(section: section, placed: placed) { ui.moving = m }
                            .tourTarget("why")
                            .padding(.top, Space.xl)
                    }
                    if [.inbox, .archive, .sent].contains(m.folder) { replies(m).padding(.top, Space.xl) }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, Space.xl)
                .padding(.bottom, 120)
            }
        }
    }

    // MARK: Parts

    private func toolbar(_ m: Message) -> some View {
        HStack(spacing: 0) {
            if let onBack {
                ToolButton(icon: .arrowLeft, label: "Back to the list", color: p.text, action: onBack).padding(.trailing, Space.xs)
            }
            // The same choices per folder as the web's reader
            switch m.folder {
            case .spam: ToolPill(icon: .tray, title: "Not spam") { toFolder(m, .inbox) }
            case .archive: ToolPill(icon: .tray, title: "Move to inbox") { toFolder(m, .inbox) }
            case .trash:
                HStack(spacing: Space.sm) {
                    ToolPill(icon: .restore, title: "Restore") { toFolder(m, .inbox) }
                    ToolPill(icon: .trash, title: "Delete forever", danger: true) { ui.confirmDelete = m }
                }
            case .drafts: ToolPill(icon: .penLine, title: "Edit draft") { ui.later("Editing drafts") }
            default: EmptyView()
            }
            Spacer(minLength: 0)
            if m.folder == .inbox {
                ToolButton(icon: .archive, label: "Archive") { toFolder(m, .archive) }
                ToolButton(icon: .spam, label: "Spam") { toFolder(m, .spam) }
            }
            if m.folder != .trash { ToolButton(icon: .trash, label: "Delete") { toFolder(m, .trash) } }
            if m.folder != .drafts && m.folder != .trash {
                ToolButton(icon: .envelopeOpen, label: "Mark as unread") {
                    box.update(m.id) { $0.unread = true }
                    ui.openId = nil
                }
            }
            ToolButton(icon: m.starred ? .starFill : .star, label: m.starred ? "Remove star" : "Star", color: m.starred ? p.favorite : nil) {
                box.update(m.id) { $0.starred.toggle() }
            }
        }
        .padding(.horizontal, Space.sm)
        .frame(minHeight: 60)
    }

    private func sender(_ m: Message) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            Avatar(name: m.from.name, email: m.from.email, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(m.from.shown).fontWeight(.semibold).foregroundStyle(p.text))\(Text(m.from.name.isEmpty ? "" : "  \(m.from.email)").foregroundStyle(p.muted))")
                    .font(Fonts.bodyMedium)
                Text(recipients(m)).font(Fonts.bodySmall).foregroundStyle(p.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func recipients(_ m: Message) -> String {
        var s = "To " + m.to.map(\.shown).joined(separator: ", ")
        if !m.cc.isEmpty { s += " · Cc " + m.cc.map(\.shown).joined(separator: ", ") }
        return s + " · " + MailDates.long(m.date)
    }

    private func attachments(_ m: Message) -> some View {
        VStack(spacing: Space.sm) {
            ForEach(m.attachments, id: \.self) { a in
                HStack(spacing: Space.md) {
                    PhIcon(.fileText, size: 18, color: p.muted)
                        .frame(width: 36, height: 36)
                        .background(p.raised, in: .rect(cornerRadius: Radius.small))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(a.name).font(Fonts.bodyMedium).foregroundStyle(p.text).lineLimit(1)
                        Text("\(a.size) · encrypted").font(Fonts.bodySmall).foregroundStyle(p.muted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Space.md)
                .background(p.surface, in: .rect(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func replies(_ m: Message) -> some View {
        let others = (m.to + m.cc).count { $0.email.caseInsensitiveCompare(box.me.email) != .orderedSame }
        return FlowLayout(spacing: Space.sm) {
            PrimaryButton(title: m.folder == .sent ? "Write again" : "Reply", icon: .reply) { ui.later("Replying") }
            if m.folder != .sent && others > 0 { SecondaryButton(title: "Reply all", icon: .replyAll) { ui.later("Replying") } }
            SecondaryButton(title: "Forward", icon: .forward) { ui.later("Forwarding") }
        }
    }

    private func toFolder(_ m: Message, _ folder: Folder) {
        let before = m.folder
        box.update(m.id) { $0.folder = folder }
        ui.openId = nil
        let said = switch folder {
        case .inbox: before == .spam ? "Moved to your inbox. Not spam." : "Moved to your inbox"
        case .archive: "Archived"
        case .spam: "Moved to Spam"
        case .trash: "Moved to Trash"
        default: "Moved to \(folder.label)"
        }
        ui.say(said) { box.update(m.id) { $0.folder = before } }
    }
}

/// Label and value rows of a receipt.
private struct Receipt: View {
    let rows: [[String]]
    @Environment(\.palette) private var p

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Hairline() }
                HStack {
                    Text(r.first ?? "").font(Fonts.bodyMedium).foregroundStyle(p.muted)
                    Spacer()
                    Text(r.count > 1 ? r[1] : "").font(Fonts.labelMedium.weight(.semibold)).foregroundStyle(p.text)
                }
                .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                .accessibilityElement(children: .combine)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
    }
}

/// "In Transactional because…", with the way to fix it. The web's dashed card.
private struct WhyHere: View {
    let section: MailSection
    let placed: Placement
    let onFix: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: Space.md) {
            SectionMark(section: section)
            Text("In \(Text(section.name).fontWeight(.semibold).foregroundStyle(p.text)) because \(placed.reason).")
                .font(Fonts.bodySmall).foregroundStyle(p.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, Space.sm)
            Spacer(minLength: 0)
            Button(action: onFix) {
                Text("Not right?").font(Fonts.bodySmall.weight(.semibold)).foregroundStyle(p.accentText)
                    .padding(.horizontal, Space.md).frame(minHeight: 48).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
        }
        .padding(.leading, Space.lg).padding(.trailing, Space.xs).padding(.vertical, Space.xs)
        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.strong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}

/// Pick a section for this message, once or always for its sender.
struct MoveSheet: View {
    let box: Mailbox
    let message: Message
    let onPick: (String, Bool) -> Void
    @Environment(\.palette) private var p
    @State private var always = false

    var body: some View {
        let current = box.placement(message).sectionId
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Move to section").font(Fonts.headlineSmall).foregroundStyle(p.text)
                    .padding(.leading, Space.sm).padding(.bottom, Space.sm)
                    .accessibilityAddTraits(.isHeader)
                ForEach(box.visibleSections) { s in
                    let on = s.id == current
                    Button { onPick(s.id, always) } label: {
                        HStack(spacing: Space.md) {
                            SectionMark(section: s, size: 20)
                            Text(s.name).font(Fonts.bodyLarge.weight(on ? .semibold : .regular)).foregroundStyle(p.text)
                            Spacer()
                            if on { PhIcon(.check, size: 18, color: p.text) }
                        }
                        .padding(.horizontal, Space.md)
                        .frame(minHeight: 52)
                        .background(on ? p.pressed : .clear, in: .rect(cornerRadius: Radius.small))
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(on ? [.isSelected] : [])
                }
                Hairline().padding(.vertical, Space.sm)
                Button { always.toggle() } label: {
                    HStack(spacing: Space.md) {
                        CheckMark(on: always)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Always for this sender").font(Fonts.bodyLarge).foregroundStyle(p.text)
                            Text("Makes a rule for \(message.from.email). You can change it in Sorting rules.")
                                .font(Fonts.bodySmall).foregroundStyle(p.muted).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.sm).padding(.vertical, Space.sm)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(always ? [.isSelected] : [])
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.xl)
        }
        .background(p.surface)
    }
}

/// Nothing open, on a wide screen.
struct ReaderEmpty: View {
    @Environment(\.palette) private var p
    var body: some View {
        VStack(spacing: 0) {
            PhIcon(.envelopeOpen, size: 28, color: p.muted)
            Text("Pick a message to read").font(Fonts.titleMedium).foregroundStyle(p.text).padding(.top, Space.md)
            Text("Your mail is sorted into sections on this device after it's decrypted, so the server never learns what's in Work or Transactional.")
                .font(Fonts.bodyMedium).foregroundStyle(p.muted).multilineTextAlignment(.center)
                .frame(maxWidth: 360).padding(.top, Space.sm)
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Lays its children out in rows, wrapping when one doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
