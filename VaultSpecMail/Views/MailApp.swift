import SwiftUI

/// A short note at the bottom of the screen, with an optional undo.
struct Toast: Equatable {
    let id = UUID()
    let text: String
    var undo: (() -> Void)?

    static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
}

/// The mailbox's screen state: what's open, the drawer, the tour, the note at the bottom.
@Observable
final class MailUI {
    var place: Place = .section("primary")
    var openId: String?
    var drawerOpen = false
    var touring = false
    var toast: Toast?
    var moving: Message?
    var confirmDelete: Message?

    func say(_ text: String, undo: (() -> Void)? = nil) { toast = Toast(text: text, undo: undo) }
    func later(_ what: String) { say("\(what) comes in a later update.") }
}

/// How much room there is: a phone (the drawer and one screen at a time), a split (the list beside the reader, the
/// drawer over them) or wide (sidebar, list and reader), as Android switches at 840 dp.
enum MailLayout {
    case phone, split, wide

    init(width: CGFloat) {
        self = width >= 1000 ? .wide : width >= 700 ? .split : .phone
    }
}

/// The mailbox, for now the sample one. `onLeave` goes back to the welcome screen.
struct MailApp: View {
    let onLeave: () -> Void
    @State private var box = Mailbox(SampleMail.bundled())
    @State private var ui = MailUI()
    @State private var targets = TourTargets()
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduced

    private let who = "sample"

    var body: some View {
        GeometryReader { geo in
            let layout = MailLayout(width: geo.size.width)
            ZStack {
                p.background.ignoresSafeArea()
                switch layout {
                case .phone: phone
                case .split: split
                case .wide: wide
                }
                if layout != .wide { drawerOverlay }
                ToastHost(ui: ui, lifted: layout != .wide && ui.openId == nil && ui.place != .settings)
                if ui.touring {
                    TourOverlay(steps: steps(layout), targets: targets) {
                        ui.touring = false
                        targets.reveal = nil
                        ui.drawerOpen = false
                        TourSeen.set(who)
                    }
                    .transition(.opacity)
                }
            }
        }
        .environment(\.tourTargets, targets)
        .sheet(item: $ui.moving) { m in
            MoveSheet(box: box, message: m) { id, always in
                ui.moving = nil
                let current = box.placement(m).sectionId
                guard id != current || always else { return }
                box.move(m, to: id, always: always)
                let name = box.section(id)?.name ?? id
                ui.say(always ? "Mail from \(m.from.email) will go to \(name)" : "Moved to \(name)")
            }
            .themed()
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog("Delete forever?", isPresented: Binding(get: { ui.confirmDelete != nil }, set: { if !$0 { ui.confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: ui.confirmDelete) { m in
            Button("Delete forever", role: .destructive) {
                box.messages.removeAll { $0.id == m.id }
                if ui.openId == m.id { ui.openId = nil }
                ui.say("Deleted forever")
            }
            Button("Cancel", role: .cancel) {}
        } message: { m in
            Text("\"\(m.subject)\" is removed from every device and from the server. This can't be undone.")
        }
        .task {
            // The guided look around: once per mailbox on this device, and again from Settings
            guard !TourSeen.get(who) else { return }
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation { ui.touring = true }
        }
    }

    // MARK: Layouts

    private var phone: some View {
        NavigationStack {
            listOrSettings
                .background(p.background.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: $ui.openId) { id in
                    Group {
                        if let m = box.message(id) {
                            ReaderView(box: box, ui: ui, message: m, onBack: { ui.openId = nil })
                        } else {
                            ReaderEmpty()
                        }
                    }
                    .toolbar(.hidden, for: .navigationBar)
                    .background(p.background)
                }
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            Group {
                if ui.place == .settings {
                    SettingsView(ui: ui, menu: { openDrawer() }, onTour: replayTour)
                } else {
                    MessageList(box: box, ui: ui, onMenu: { openDrawer() }, showCompose: true)
                }
            }
            .frame(width: ui.place == .settings ? nil : 360)
            if ui.place != .settings {
                Hairline(vertical: true).ignoresSafeArea()
                readerPane
            }
        }
    }

    private var wide: some View {
        HStack(spacing: 0) {
            DrawerContent(box: box, ui: ui, inSidebar: true, onLeave: onLeave)
                .frame(width: 288)
                .background(p.side.ignoresSafeArea())
            Hairline(vertical: true).ignoresSafeArea()
            if ui.place == .settings {
                SettingsView(ui: ui, menu: nil, onTour: replayTour)
            } else {
                MessageList(box: box, ui: ui, onMenu: nil, showCompose: false).frame(width: 380)
                Hairline(vertical: true).ignoresSafeArea()
                readerPane
            }
        }
    }

    private var readerPane: some View {
        Group {
            if let m = box.message(ui.openId) {
                ReaderView(box: box, ui: ui, message: m, onBack: nil).id(m.id)
            } else {
                ReaderEmpty()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var listOrSettings: some View {
        if ui.place == .settings {
            SettingsView(ui: ui, menu: { openDrawer() }, onTour: replayTour)
        } else {
            MessageList(box: box, ui: ui, onMenu: { openDrawer() }, showCompose: true)
        }
    }

    private var drawerOverlay: some View {
        ZStack(alignment: .leading) {
            if ui.drawerOpen {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { closeDrawer() }
                    .accessibilityLabel("Close sections and folders")
                    .accessibilityAddTraits(.isButton)
                    .transition(.opacity)
                DrawerContent(box: box, ui: ui, inSidebar: false, onLeave: onLeave)
                    .frame(width: 304)
                    .background(
                        UnevenRoundedRectangle(bottomTrailingRadius: Radius.large, topTrailingRadius: Radius.large, style: .continuous)
                            .fill(p.side).ignoresSafeArea()
                    )
                    .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.width < -60 { closeDrawer() } })
                    .transition(.move(edge: .leading))
                    .accessibilityAddTraits(.isModal)
            }
        }
        .animation(reduced ? .easeInOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0), value: ui.drawerOpen)
    }

    private func openDrawer() { ui.drawerOpen = true }
    private func closeDrawer() { ui.drawerOpen = false }

    private func replayTour() {
        ui.place = .section("primary")
        ui.openId = nil
        withAnimation { ui.touring = true }
    }

    // MARK: Tour

    private func steps(_ layout: MailLayout) -> [TourStep] {
        let primary = Place.section("primary")
        func drawer(_ on: Bool) { if layout != .wide { ui.drawerOpen = on } }
        func firstMail() -> Message? {
            let list = box.messages(in: primary)
            return list.first { $0.unread } ?? list.first
        }
        return [
            TourStep(title: "A quick look around",
                     text: "This sample mailbox sorts and opens mail on this \(deviceWord). Here's where things are; it takes under a minute.",
                     before: {
                         drawer(false)
                         if ui.place != primary { ui.place = primary }
                         ui.openId = nil
                     }),
            TourStep(title: "Sections sort themselves",
                     text: "Primary, Work, Transactional and the rest are worked out here, after each message is decrypted. The server never learns what your mail is about.",
                     target: { $0.around("section:") },
                     before: { ui.openId = nil; drawer(true) }),
            TourStep(title: "Unopened mail stays sealed",
                     text: "Mail you haven't opened keeps a band of tint, like the inside of a security envelope. It lifts once you open it.",
                     target: { $0["row.unread"] },
                     before: { drawer(false); ui.openId = nil }),
            TourStep(title: "It always says why",
                     text: "This line explains why a message is in its section. Not right? Move it once and tick \"Always\", and mail from that sender follows.",
                     target: { $0["why"] },
                     before: {
                         if let m = firstMail(), ui.openId != m.id {
                             ui.openId = m.id
                             box.update(m.id) { $0.unread = false }
                         }
                     }),
            TourStep(title: "Write a message",
                     text: "Mail to other VaultSpec addresses is encrypted end to end.",
                     target: { $0[layout == .wide ? "compose.side" : "compose.list"] },
                     before: { if layout == .phone { ui.openId = nil } }),
            TourStep(title: "Make it yours",
                     text: "Your addresses, password, recovery and theme live in Settings. You can replay this tour from there.",
                     target: { $0["settings"] },
                     before: { drawer(true); targets.reveal = "settings" }),
        ]
    }
}

/// The note at the bottom, kept above the floating New message button where there is one.
private struct ToastHost: View {
    let ui: MailUI
    let lifted: Bool
    @Environment(\.palette) private var p

    var body: some View {
        VStack {
            Spacer()
            if let t = ui.toast {
                HStack(spacing: Space.md) {
                    Text(t.text).font(Fonts.bodyMedium).foregroundStyle(p.background).frame(maxWidth: .infinity, alignment: .leading)
                    if let undo = t.undo {
                        Button("Undo") { undo(); ui.toast = nil }
                            .font(Fonts.label)
                            .foregroundStyle(p.background)
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .frame(minHeight: 52)
                .background(p.text, in: .rect(cornerRadius: Radius.medium))
                .frame(maxWidth: 520)
                .padding(.horizontal, Space.lg)
                .padding(.bottom, lifted ? 88 : Space.lg)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(t.id)
                .task(id: t.id) {
                    AccessibilityNotification.Announcement(t.text).post()
                    try? await Task.sleep(for: .seconds(t.undo == nil ? 3 : 5))
                    if ui.toast?.id == t.id { ui.toast = nil }
                }
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0), value: ui.toast)
    }
}

/// Keeps the back swipe on pushed screens whose navigation bar is hidden (the reader draws its own).
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
