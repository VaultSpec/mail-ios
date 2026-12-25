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
    /// Sorting's tab: 0 rules, 1 sections.
    var sortingTab = 0
    /// Settings' tab: account, addresses, domains, appearance, notifications, security.
    var settingsTab = 0
    var openId: String?
    var drawerOpen = false
    var touring = false
    var toast: Toast?
    var moving: Message?
    var confirmDelete: Message?
    var confirmSignOut = false
    /// What's being written; nil when the composer is closed.
    var composing: ComposeRequest?

    func compose(_ draft: Draft = Draft(), title: String = "New message") { composing = ComposeRequest(draft: draft, title: title) }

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

/// Made cheaply each time the view is; the mailbox itself only once, by the copy SwiftUI keeps.
@Observable
final class MailboxHolder {
    @ObservationIgnored private let session: MailSession?
    @ObservationIgnored lazy var live: LiveMail? = session.map { LiveMail($0) }
    @ObservationIgnored lazy var box: Mailbox = live?.box ?? Mailbox(SampleMail.bundled())

    init(_ session: MailSession?) { self.session = session }
}

/// A decrypted file on its way to Files.
struct SavedFile: Identifiable {
    let id = UUID()
    let file: MimeReader.File
}

/// The mailbox: signed in (`live`), or the sample one. `onLeave` leaves the sample; `onSignOut` signs out.
struct MailApp: View {
    let onLeave: () -> Void
    let onSignOut: () async -> Void
    @State private var holder: MailboxHolder
    @State private var ui = MailUI()
    @State private var targets = TourTargets()
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scenePhase

    init(live: MailSession?, onLeave: @escaping () -> Void, onSignOut: @escaping () async -> Void) {
        self.onLeave = onLeave
        self.onSignOut = onSignOut
        _holder = State(initialValue: MailboxHolder(live))
    }

    private var box: Mailbox { holder.box }
    private var live: LiveMail? { holder.live }
    private var who: String { live?.session.account.id ?? "sample" }

    var body: some View {
        GeometryReader { geo in
            let layout = MailLayout(width: geo.size.width)
            ZStack {
                p.background.ignoresSafeArea()
                Group {
                    switch layout {
                    case .phone: phone
                    case .split: split
                    case .wide: wide
                    }
                }
                // With the drawer open, only the drawer is there for VoiceOver and Switch Control
                .accessibilityHidden(layout != .wide && ui.drawerOpen)
                if layout != .wide { drawerOverlay }
                ToastHost(ui: ui, lifted: layout != .wide && ui.openId == nil && !ui.place.isPage)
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
        .fullScreenCover(item: $ui.composing) { req in
            ComposeView(initial: req.draft, title: req.title, addresses: box.live ? box.mine : [box.me.email],
                        onSend: { d in await send(d) },
                        onClose: { d in
                            ui.composing = nil
                            if let d { Task { await saveDraft(d) } }
                        },
                        onDiscard: {
                            ui.composing = nil
                            ui.say(req.draft.id != nil ? "Changes discarded. The saved draft is still in Drafts." : "Discarded")
                        })
                .overlay { ToastHost(ui: ui, lifted: false) }
                .themed()
        }
        .confirmationDialog("Delete forever?", isPresented: Binding(get: { ui.confirmDelete != nil }, set: { if !$0 { ui.confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: ui.confirmDelete) { m in
            Button("Delete forever", role: .destructive) {
                Task {
                    if let live { guard await live.remove(m.id) else { return } } else { box.remove(m.id) }
                    if ui.openId == m.id { ui.openId = nil }
                    ui.say("Deleted forever")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { m in
            Text("\"\(m.subject)\" is removed from every device and from the server. This can't be undone.")
        }
        .confirmationDialog("Sign out of Mail?", isPresented: $ui.confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await onSignOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your mail and keys are erased from this \(deviceWord). They stay in your account.")
        }
        .task(id: box.messages.isEmpty) {
            // The guided look around: once per mailbox on this device (a signed-in one once its mail is here), and again from Settings
            guard !(box.live && box.messages.isEmpty), !TourSeen.get(who), !ui.touring else { return }
            try? await Task.sleep(for: .milliseconds(700))
            if Task.isCancelled { return }
            withAnimation { ui.touring = true }
        }
        // Signed in: new mail is checked every 15 seconds while Mail is on screen; the open message is fetched and decrypted
        .task(id: scenePhase == .active) {
            guard let live, scenePhase == .active else { return }
            await live.start()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
                await live.sync()
            }
        }
        .onChange(of: ui.openId, initial: true) { _, id in live?.openBody(id) }
        // A notification tapped: open its message once it's in the mailbox (a sync brings it if it isn't yet)
        .task(id: NotificationRoute.shared.open) {
            guard let id = NotificationRoute.shared.open, let live else { return }
            for _ in 0..<10 {
                if let m = box.message(id) {
                    NotificationRoute.shared.open = nil
                    ui.place = m.folder == .inbox ? .section(box.placement(m).sectionId) : .folder(m.folder)
                    ui.openId = id
                    if m.unread { box.update(id) { $0.unread = false } }
                    return
                }
                await live.sync()
                try? await Task.sleep(for: .seconds(1))
            }
            NotificationRoute.shared.open = nil
        }
        .onChange(of: live?.problem) { _, said in
            guard let said else { return }
            ui.say(said)
            live?.problem = nil
        }
    }

    // MARK: Writing

    /// True once it's sent (the composer closes); false keeps the composer open with what was written.
    private func send(_ d: Draft) async -> Bool {
        let said: String?
        if let live { said = await live.send(d) } else {
            box.sampleSend(d)
            said = "Sent (sample: nothing left this \(deviceWord))"
        }
        guard let said else { return false }
        ui.composing = nil
        if let id = d.id, ui.openId == id { ui.openId = nil }
        ui.say(said)
        return true
    }

    private func saveDraft(_ d: Draft) async {
        guard let live else {
            box.sampleDraft(d)
            ui.say("Draft saved")
            return
        }
        if let said = await live.saveDraft(d) { ui.say(said) } else { ui.compose(d, title: "Draft") }
    }

    // MARK: Layouts

    private var phone: some View {
        NavigationStack {
            listOrSettings
                .background(p.background.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(item: $ui.openId) { id in
                    PhoneReader(box: box, ui: ui, live: live, id: id)
                        .toolbar(.hidden, for: .navigationBar)
                        .background(p.background)
                }
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            Group {
                if ui.place.isPage {
                    page(menu: { openDrawer() })
                } else {
                    MessageList(box: box, ui: ui, live: live, onMenu: { openDrawer() }, showCompose: true)
                }
            }
            .frame(width: ui.place.isPage ? nil : 360)
            if !ui.place.isPage {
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
            if ui.place.isPage {
                page(menu: nil)
            } else {
                MessageList(box: box, ui: ui, live: live, onMenu: nil, showCompose: false).frame(width: 380)
                Hairline(vertical: true).ignoresSafeArea()
                readerPane
            }
        }
    }

    private var readerPane: some View {
        Group {
            if let m = box.message(ui.openId) {
                ReaderView(box: box, ui: ui, live: live, message: m, onBack: nil).id(m.id)
            } else {
                ReaderEmpty()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Settings or Sorting, in place of the list and reader.
    @ViewBuilder private func page(menu: (() -> Void)?) -> some View {
        if ui.place == .sorting {
            SortingView(box: box, ui: ui, menu: menu)
        } else {
            SettingsView(ui: ui, box: box, live: live, menu: menu, onTour: replayTour)
        }
    }

    @ViewBuilder private var listOrSettings: some View {
        if ui.place.isPage {
            page(menu: { openDrawer() })
        } else {
            MessageList(box: box, ui: ui, live: live, onMenu: { openDrawer() }, showCompose: true)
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

    private func openDrawer() {
        // A field left focused on the page behind (Sorting's forms) would keep the keyboard over the drawer
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        ui.drawerOpen = true
    }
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
                     text: "\(box.live ? "Your mailbox" : "This sample mailbox") sorts and opens mail on this \(deviceWord). Here's where things are; it takes under a minute.",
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

/// The pushed reader looks the message up in its own body, so it follows the message as it changes (its body
/// arriving, read, starred); a destination closure alone isn't run again when the mailbox changes.
private struct PhoneReader: View {
    let box: Mailbox
    let ui: MailUI
    let live: LiveMail?
    let id: String

    var body: some View {
        if let m = box.message(id) {
            ReaderView(box: box, ui: ui, live: live, message: m, onBack: { ui.openId = nil })
        } else {
            ReaderEmpty()
        }
    }
}
