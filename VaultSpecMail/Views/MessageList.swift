import SwiftUI

private enum Filter: String, CaseIterable {
    case all = "All", unread = "Unread", files = "Has attachment"
}

/// One section, folder or starred mail: a title that says what it is, search, filters and the rows.
struct MessageList: View {
    let box: Mailbox
    let ui: MailUI
    let live: LiveMail?
    let onMenu: (() -> Void)?
    let showCompose: Bool
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var filter = Filter.all

    private var section: MailSection? {
        if case .section(let id) = ui.place { return box.section(id) }
        return nil
    }

    private var title: String {
        switch ui.place {
        case .section: section?.name ?? ""
        case .folder(let f): f.label
        case .starred: "Starred"
        case .settings, .sorting: ""
        }
    }

    private var description: String? {
        switch ui.place {
        case .section: "\(section?.description ?? "") Sorted on this device."
        case .folder(.spam): "Mail that looked like spam when it arrived. Nothing here is opened for you."
        case .folder(.trash): "Deleted mail."
        default: nil
        }
    }

    var body: some View {
        let all = box.messages(in: ui.place)
        let q = query.trimmingCharacters(in: .whitespaces)
        let shown = all.filter { m in
            (filter != .unread || m.unread) && (filter != .files || !m.attachments.isEmpty)
                && (q.isEmpty || [m.from.name, m.from.email, m.subject, m.preview].contains { $0.localizedCaseInsensitiveContains(q) })
        }
        let firstUnread = shown.first { $0.unread }?.id

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                Hairline()
                if shown.isEmpty {
                    EmptyList(nothingHere: all.isEmpty, title: title, emptyMailbox: box.live && box.messages.isEmpty, syncing: live?.status == .syncing)
                }
                ForEach(shown) { m in
                    MessageRow(message: m, selected: m.id == ui.openId) { open(m) }
                        .modifier(MaybeTourTarget(key: m.id == firstUnread ? "row.unread" : nil))
                }
            }
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable(enabled: live != nil) { await live?.refresh() }
        .overlay(alignment: .bottomTrailing) {
            if showCompose {
                PrimaryButton(title: "New message", icon: .penLine, tall: true) { ui.compose() }
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .tourTarget("compose.list")
                    .padding(Space.lg)
            }
        }
        .onChange(of: ui.place) { query = ""; filter = .all }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if let onMenu {
                    Button(action: onMenu) {
                        PhIcon(.list, size: 22, color: p.text).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Sections and folders")
                    .padding(.leading, -10)
                    .padding(.trailing, Space.xs)
                }
                if let section { SectionMark(section: section, size: 24).padding(.trailing, Space.md) }
                Text(title).font(Fonts.headline).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            }
            .frame(minHeight: 56)
            if let description {
                Text(description).font(Fonts.bodyMedium).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
            }
            if live?.status == .offline {
                HStack(spacing: Space.sm) {
                    PhIcon(.cloudSlash, size: 16, color: p.muted)
                    Text("Offline. Showing the mail kept on this \(deviceWord).").font(Fonts.bodySmall).foregroundStyle(p.muted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.md).padding(.vertical, Space.sm)
                .background(p.raised, in: .rect(cornerRadius: Radius.small))
                .padding(.top, Space.md)
                .accessibilityElement(children: .combine)
            }
            SearchField(text: $query, placeholder: "Search \(title.isEmpty ? "mail" : title)").padding(.top, Space.lg)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.sm) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        Chip(title: f.rawValue, on: filter == f) { filter = f }
                    }
                }
            }
            .padding(.vertical, Space.md)
        }
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.sm)
    }

    private func open(_ m: Message) {
        ui.openId = m.id
        box.update(m.id) { $0.unread = false }
    }
}

private struct MaybeTourTarget: ViewModifier {
    let key: String?
    func body(content: Content) -> some View {
        if let key { content.tourTarget(key) } else { content }
    }
}

private struct EmptyList: View {
    let nothingHere: Bool
    let title: String
    var emptyMailbox = false
    var syncing = false
    @Environment(\.palette) private var p

    var body: some View {
        VStack(spacing: Space.xs) {
            PhIcon(.tray, size: 28, color: p.faint).padding(.bottom, Space.sm)
            if emptyMailbox && nothingHere {
                Text(syncing ? "Getting your mail" : "No mail yet").font(Fonts.titleSmall).foregroundStyle(p.text)
                Text(syncing ? "Each message is decrypted on this \(deviceWord) as it arrives."
                             : "Mail sent to your addresses lands here, sorted on this \(deviceWord). Pull down to check again.")
                    .font(Fonts.bodySmall).foregroundStyle(p.muted).multilineTextAlignment(.center)
            } else {
                Text(nothingHere ? "Nothing in \(title)" : "No mail matches").font(Fonts.titleSmall).foregroundStyle(p.text)
                Text(nothingHere ? "Mail you move here, or that a rule sends here, shows up in this list." : "Try another word, or clear the filter.")
                    .font(Fonts.bodySmall).foregroundStyle(p.muted).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.xl)
        .padding(.vertical, 56)
    }
}

/// One message in the list. Unopened mail keeps a band of tint at its edge; it lifts when the message is opened.
struct MessageRow: View {
    let message: Message
    let selected: Bool
    let action: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// At the accessibility text sizes a row wraps rather than cutting its words off.
    @Environment(\.dynamicTypeSize) private var typeSize
    private var lines: Int? { typeSize.isAccessibilitySize ? nil : 1 }

    var body: some View {
        let m = message
        let person = m.outgoing ? (m.to.first ?? m.from) : m.from
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ZStack {
                        p.tint.opacity(0.08 * (m.unread ? 1 : 0))
                        SecurityTint(color: p.tint, strength: m.unread ? 1 : 0)
                    }
                    .frame(width: 10)
                    .animation(.easeOut(duration: reduced ? 0.15 : 0.5), value: m.unread)
                    VStack(alignment: .leading, spacing: 2) {
                        AnyLayout(typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: Space.sm))) {
                            HStack(spacing: Space.xs) {
                                name(person).font(Fonts.bodyMedium.weight(m.unread ? .bold : .medium))
                                    .foregroundStyle(m.unread ? p.text : p.body)
                                    .lineLimit(lines)
                                if m.starred { PhIcon(.starFill, size: 13, color: p.favorite) }
                            }
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                            if m.unread && !typeSize.isAccessibilitySize { Circle().fill(p.seal).frame(width: 7, height: 7) }
                            Text(MailDates.short(m.date)).font(Fonts.labelSmall.weight(m.unread ? .semibold : .medium))
                                .foregroundStyle(m.unread ? p.text : p.muted)
                        }
                        Text("\(Text(m.subject).foregroundStyle(m.unread ? p.text : p.body).fontWeight(m.unread ? .semibold : .regular))\(Text(m.preview.isEmpty ? "" : " — \(m.preview)").foregroundStyle(p.muted))")
                            .font(Fonts.bodySmall)
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        if !m.attachments.isEmpty && (!m.remote || m.bodyLoaded) {
                            HStack(spacing: Space.xs) {
                                PhIcon(.paperclip, size: 13, color: p.muted)
                                Text(m.attachments.count == 1 ? m.attachments[0].name : "\(m.attachments.count) files")
                                    .font(Fonts.bodySmall).foregroundStyle(p.muted).lineLimit(lines)
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, Space.lg)
                    .padding(.vertical, 11)
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(selected ? p.raised : .clear)
                Hairline()
            }
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(m.unread ? "Unread" : "")
    }

    private func name(_ person: Person) -> Text {
        switch message.folder {
        case .sent: Text("To \(person.shown)")
        case .drafts: Text("\(Text("Draft").fontWeight(.bold).foregroundStyle(p.text)) · \(person.shown)")
        default: Text(person.shown)
        }
    }
}

private struct RowPressStyle: ButtonStyle {
    @Environment(\.palette) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? p.pressed : .clear)
    }
}

private extension View {
    /// Pull to refresh only where there's something to refresh.
    @ViewBuilder func refreshable(enabled: Bool, action: @escaping @Sendable () async -> Void) -> some View {
        if enabled { refreshable(action: action) } else { self }
    }
}
