import SwiftUI

/// Sections, folders, Settings and who you are: the drawer on a phone, the sidebar on a wide iPad.
struct DrawerContent: View {
    let box: Mailbox
    let ui: MailUI
    let inSidebar: Bool
    let onLeave: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.tourTargets) private var targets

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Brand().padding(.leading, Space.sm).padding(.bottom, Space.lg)
                    PrimaryButton(title: "New message", icon: .penLine, fill: true) { compose() }
                        .tourTarget(inSidebar ? "compose.side" : "compose.drawer")

                    HStack {
                        Text("Sections").font(Fonts.labelMedium).foregroundStyle(p.muted).padding(.leading, Space.sm)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { ui.sortingTab = 1; go(.sorting) } label: {
                            Text("Edit").font(Fonts.labelMedium).foregroundStyle(p.accentText).frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Edit sections")
                    }
                    .padding(.top, Space.md)
                    ForEach(box.visibleSections) { s in
                        let place = Place.section(s.id)
                        DrawerItem(label: s.name, selected: ui.place == place, count: box.unread(place)) { go(place) } lead: {
                            SectionMark(section: s)
                        }
                        .tourTarget("section:\(s.id)")
                    }

                    heading("Folders")
                    DrawerItem(label: "Starred", selected: ui.place == .starred, count: 0) { go(.starred) } lead: { icon(.star) }
                    ForEach([Folder.drafts, .sent, .archive, .spam, .trash], id: \.self) { f in
                        let place = Place.folder(f)
                        let count = f == .drafts ? box.messages(in: place).count : f == .spam ? box.unread(place) : 0
                        DrawerItem(label: f.label, selected: ui.place == place, count: count, counting: f == .drafts ? "drafts" : "unread") { go(place) } lead: { icon(f.icon) }
                    }

                    Spacer().frame(height: Space.lg)
                    DrawerItem(label: "Sorting rules", selected: ui.place == .sorting, count: 0) { ui.sortingTab = 0; go(.sorting) } lead: { icon(.sliders) }
                    DrawerItem(label: "Settings", selected: ui.place == .settings, count: 0) { go(.settings) } lead: { icon(.gear) }
                        .tourTarget("settings")
                        .id("settings")

                    Hairline().padding(.vertical, Space.md)
                    HStack(spacing: Space.md) {
                        Avatar(name: box.me.name, email: box.me.email, size: 40)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(box.me.name).font(Fonts.titleSmall).foregroundStyle(p.text).lineLimit(1)
                            Text(box.me.email).font(Fonts.bodySmall).foregroundStyle(p.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if box.live {
                            ToolButton(icon: .signOut, label: "Sign out") { ui.drawerOpen = false; ui.confirmSignOut = true }
                        } else {
                            ToolButton(icon: .signOut, label: "Leave sample mail", action: onLeave)
                        }
                    }
                    .padding(.horizontal, Space.sm)
                    if !box.live {
                        Text("Sample mail: every person and message here is made up.")
                            .font(Fonts.bodySmall).foregroundStyle(p.muted)
                            .padding(.horizontal, Space.sm).padding(.top, Space.md)
                    }
                }
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: targets?.reveal) { _, key in reveal(key, reader) }
            // The tour can ask before the drawer has opened
            .task { try? await Task.sleep(for: .milliseconds(250)); reveal(targets?.reveal, reader) }
        }
    }

    private func reveal(_ key: String?, _ reader: ScrollViewProxy) {
        guard let key else { return }
        withAnimation { reader.scrollTo(key, anchor: .bottom) }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(Fonts.labelMedium).foregroundStyle(p.muted)
            .padding(.leading, Space.sm).padding(.top, Space.xl).padding(.bottom, Space.xs)
            .accessibilityAddTraits(.isHeader)
    }

    private func icon(_ icon: Ph) -> some View { PhIcon(icon, size: 18, color: p.muted) }

    private func go(_ place: Place) {
        ui.place = place
        ui.openId = nil
        ui.drawerOpen = false
    }

    private func compose() {
        ui.drawerOpen = false
        ui.later("Writing messages")
    }
}

private struct DrawerItem<Lead: View>: View {
    let label: String
    let selected: Bool
    let count: Int
    /// What the count is of, for VoiceOver.
    var counting = "unread"
    let action: () -> Void
    @ViewBuilder let lead: Lead
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                lead.frame(width: 22, alignment: .leading)
                Text(label).font(Fonts.bodyMedium.weight(selected ? .semibold : .medium)).foregroundStyle(selected ? p.text : p.body)
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").font(Fonts.labelMedium).foregroundStyle(selected ? p.text : p.muted) }
            }
            .padding(.horizontal, Space.md)
            .frame(minHeight: 48)
            .background(selected ? p.pressed : .clear, in: .rect(cornerRadius: Radius.small))
            .contentShape(.rect(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(count > 0 ? "\(count) \(counting)" : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
