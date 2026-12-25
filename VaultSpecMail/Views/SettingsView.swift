import SwiftUI
import VaultSpecAccount

/// Settings: the VaultSpec account (shared with Pass and Drive), addresses, domains, appearance, notifications and
/// security, as on the web and Android. The sample mailbox gets a sample account that stays in memory.
struct SettingsView: View {
    let ui: MailUI
    let box: Mailbox
    let live: LiveMail?
    let menu: (() -> Void)?
    let onTour: () -> Void
    @State private var ops: AccountOps
    @State private var info: MailSession.AccountInfo?
    @State private var loadProblem: String?
    @Environment(\.palette) private var p

    private static let tabs = ["Account", "Addresses", "Domains", "Appearance", "Notifications", "Security"]

    init(ui: MailUI, box: Mailbox, live: LiveMail?, menu: (() -> Void)?, onTour: @escaping () -> Void) {
        self.ui = ui
        self.box = box
        self.live = live
        self.menu = menu
        self.onTour = onTour
        _ops = State(initialValue: live.map { l in
            LiveAccount(l.session) { [weak box] list in
                box?.mine = list
                l.refreshGrant()
            }
        } ?? SampleAccount())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                header
                tabBar
                switch ui.settingsTab {
                case 1: content { AddressesTab(info: $0, ops: ops, set: { info?.addresses = $0 }, say: { ui.say($0) }) }
                case 2: DomainsTab()
                case 3: AppearanceTab(onTour: onTour)
                case 4: NotificationsTab(box: box, live: live)
                case 5: content { SecurityTab(info: $0, ops: ops, say: { ui.say($0) }) }
                default: content { AccountTab(info: $0, ops: ops, set: { info = $0 }, say: { ui.say($0) }, ui: ui, live: live) }
                }
                Text("VaultSpec Mail \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(Fonts.bodySmall).foregroundStyle(p.faint)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.sm)
            .padding(.bottom, Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .task { await load() }
    }

    private func load() async {
        do {
            info = try await ops.accountNow()
            loadProblem = nil
        } catch {
            loadProblem = accountProblem(error)
        }
    }

    /// A tab that needs the account: a spinner until it's read, or what went wrong.
    @ViewBuilder private func content<C: View>(@ViewBuilder _ make: (MailSession.AccountInfo) -> C) -> some View {
        if let info {
            make(info)
        } else if let loadProblem {
            VStack(alignment: .leading, spacing: Space.md) {
                Text(loadProblem).font(Fonts.bodyMedium).foregroundStyle(p.danger)
                SecondaryButton(title: "Try again", icon: .rotateCw) { Task { await load() } }
            }
        } else {
            ProgressView().tint(p.muted).frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: 0) {
                if let menu {
                    Button(action: menu) {
                        PhIcon(.list, size: 22, color: p.text).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Sections and folders")
                    .padding(.leading, -10).padding(.trailing, Space.xs)
                }
                Text("Settings").font(Fonts.headline).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            }
            .frame(minHeight: 56)
            Text(ops.sample ? "This is the sample account. Changes here stay on this screen and never reach VaultSpec."
                            : "Your VaultSpec account is the same in Mail, Pass and Drive. Changes here apply to all of them.")
                .font(Fonts.bodyMedium).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tabBar: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ForEach(Array(Self.tabs.enumerated()), id: \.offset) { i, name in
                        let on = ui.settingsTab == i
                        Button { withAnimation(.snappy) { ui.settingsTab = i } } label: {
                            Text(name).font(Fonts.label).foregroundStyle(on ? p.text : p.muted)
                                .padding(.horizontal, Space.lg).frame(minHeight: 44)
                                .background(on ? p.raised : .clear, in: .capsule)
                                .overlay(Capsule().stroke(on ? p.outline : .clear, lineWidth: 1))
                                .contentShape(.capsule)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .id(i)
                    }
                }
                .padding(Space.xs)
            }
            .background(p.surface, in: .capsule)
            .overlay(Capsule().stroke(p.outline, lineWidth: 1))
            .onChange(of: ui.settingsTab, initial: true) { _, tab in withAnimation { reader.scrollTo(tab, anchor: .center) } }
        }
    }
}

// MARK: Account

private struct AccountTab: View {
    let info: MailSession.AccountInfo
    let ops: AccountOps
    let set: (MailSession.AccountInfo) -> Void
    let say: (String) -> Void
    let ui: MailUI
    let live: LiveMail?
    @State private var step = "idle"
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @Environment(\.palette) private var p

    private func run(_ block: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do { try await block() } catch { self.error = accountProblem(error) }
            busy = false
        }
    }

    var body: some View {
        SettingsGroup(title: "Account", icon: .user) {
            Line(title: "Username", detail: "Chosen once; it can't be changed or used by anyone else.") {
                Text(info.username ?? "Not chosen yet").font(Fonts.bodyMedium).foregroundStyle(p.text)
            }
            Hairline()
            Line(title: "Main address", detail: "Mail you write is sent from it unless you pick another. Change it in Addresses.") {
                Text(info.addresses.first(where: \.main)?.address ?? "—").font(Fonts.bodyMedium).foregroundStyle(p.text)
            }
        }
        SettingsGroup(title: "Getting back in", icon: .key) {
            Line(title: "Recovery key", detail: "Shown once when you made your account. With it you can choose a new password if you forget yours; VaultSpec never sees it.")
            Hairline()
            let rec = info.recoveryEmail
            Line(title: "Recovery email",
                 detail: rec.map { "\($0.address) · \($0.verified ? "confirmed" : "not confirmed yet")" }
                    ?? "None. With one, using your recovery key also needs a code sent there.",
                 trailing: step == "idle" ? AnyView(SmallButton(title: rec == nil ? "Add" : "Change") { step = "email"; error = nil }) : nil) {
                if step == "email" {
                    FieldLabel("Email address outside VaultSpec")
                    InputField(text: $email, label: "Email address outside VaultSpec", content: .emailAddress, keyboard: .emailAddress)
                    FieldLabel("Your password")
                    InputField(text: $password, label: "Your password", secret: true, content: .password)
                    ErrorText(text: error)
                    HStack(spacing: Space.sm) {
                        PrimaryButton(title: "Send code") {
                            run {
                                try await ops.setRecoveryEmail(password: password, email: email.trimmingCharacters(in: .whitespaces))
                                password = ""
                                step = "code"
                            }
                        }
                        .disabled(busy || !email.contains("@") || password.isEmpty)
                        SecondaryButton(title: "Cancel") { step = "idle"; error = nil; password = "" }
                    }
                } else if step == "code" {
                    FieldLabel("Code sent to \(email)")
                    InputField(text: $code, label: "Code sent to \(email)", content: .oneTimeCode, keyboard: .numberPad)
                    ErrorText(text: error)
                    HStack(spacing: Space.sm) {
                        PrimaryButton(title: "Confirm") {
                            run {
                                set(try await ops.verifyRecoveryEmail(code.trimmingCharacters(in: .whitespaces)))
                                code = ""
                                step = "idle"
                                say("Recovery email confirmed")
                            }
                        }
                        .disabled(busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                        SecondaryButton(title: "Cancel") { step = "idle"; error = nil }
                    }
                }
            }
            Hairline()
            Line(title: "Emails from VaultSpec", detail: "Notices about your account, like a new sign-in or a password change, go to your main address and your recovery email. Codes for getting back in go only to your recovery email, because you can't open your inbox when you're locked out.")
        }
        if let live { ThisDevice(ui: ui, live: live) }
    }
}

/// Face ID and signing out: about this device, not the account.
private struct ThisDevice: View {
    let ui: MailUI
    let live: LiveMail
    @Environment(\.palette) private var p

    var body: some View {
        SettingsGroup(title: "This \(deviceWord)", icon: .lock) {
            let biometry = live.session.device.biometry
            if biometry != .none {
                Toggle(isOn: Binding(get: { live.biometricsOn }, set: { live.setBiometrics($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Unlock with \(biometry.word)").font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                        Text("Otherwise Mail asks for your password when it opens").font(Fonts.bodySmall).foregroundStyle(p.muted)
                    }
                }
                .tint(p.accent)
                .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                Hairline()
            }
            Button { ui.confirmSignOut = true } label: {
                HStack(spacing: Space.md) {
                    PhIcon(.signOut, size: 18, color: p.danger)
                    Text("Sign out").font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.danger)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.lg).frame(minHeight: 52)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: Addresses

private struct AddressesTab: View {
    let info: MailSession.AccountInfo
    let ops: AccountOps
    let set: ([StoredAddress]) -> Void
    let say: (String) -> Void
    @State private var busy = false
    @State private var error: String?
    @Environment(\.palette) private var p

    private var username: String { (info.username ?? "").lowercased() }
    private func own(_ x: StoredAddress) -> Bool { local(x.address).lowercased() == username }
    private func required(_ x: StoredAddress) -> Bool { x.main || (own(x) && x.address.hasSuffix("@vaultspecmail.com")) }
    private var used: Int { info.addresses.count { $0.active && !own($0) } }

    private var sorted: [StoredAddress] {
        info.addresses.sorted { a, b in
            if a.main != b.main { return a.main }
            if a.active != b.active { return a.active }
            if own(a) != own(b) { return own(a) }
            return a.address < b.address
        }
    }

    private func act(_ call: @escaping () async throws -> [StoredAddress], done: String) {
        busy = true
        error = nil
        Task {
            do { set(try await call()); say(done) } catch { self.error = accountProblem(error) }
            busy = false
        }
    }

    var body: some View {
        SettingsGroup(title: "Your addresses", icon: .at) {
            ForEach(Array(sorted.enumerated()), id: \.element.id) { i, x in
                if i > 0 { Hairline() }
                Line(title: x.address,
                     detail: x.main ? "Main address" : !x.active ? "Off. Mail to it is refused; the name stays yours."
                        : own(x) ? "Your username on the other domain" : "Alias",
                     off: !x.active) {
                    HStack(spacing: Space.sm) {
                        if x.main {
                            Tag(text: "Main")
                        } else if x.active {
                            SmallButton(title: "Make main") { act({ try await ops.setMainAddress(x.id) }, done: "\(x.address) is your main address") }
                                .disabled(busy)
                            if !required(x) {
                                SmallButton(title: "Turn off") { act({ try await ops.turnOffAddress(x.id) }, done: "\(x.address) is off") }
                                    .disabled(busy)
                            }
                        } else {
                            SmallButton(title: "Turn on") {
                                act({ try await ops.addAddress(name: local(x.address), domain: domain(x.address)) }, done: "\(x.address) is on again")
                            }
                            .disabled(busy)
                        }
                    }
                }
            }
            if let error { ErrorText(text: error).padding(.horizontal, Space.lg) }
            Hairline()
            AddAlias(ops: ops, used: used) { list, address in set(list); say("\(address) is ready") }
        }
        Note(icon: .shieldCheck, text: "Each address gets its own post-quantum keys, made on this \(deviceWord) the moment it's added. Mail to an address is accepted once its keys exist.")
    }
}

private func local(_ address: String) -> String { String(address[..<(address.lastIndex(of: "@") ?? address.endIndex)]) }
private func domain(_ address: String) -> String { address.lastIndex(of: "@").map { String(address[address.index(after: $0)...]) } ?? "" }

private struct AddAlias: View {
    let ops: AccountOps
    let used: Int
    let added: ([StoredAddress], String) -> Void
    @State private var open = false
    @State private var name = ""
    @State private var domain = "vaultspec.me"
    @State private var status: NameStatus?
    @State private var busy = false
    @State private var error: String?
    @Environment(\.palette) private var p

    private var full: Bool { used >= freeExtraAliases }

    private var hint: (ok: Bool, text: String)? {
        switch status {
        case .available(let n): (true, "\(n)@\(domain) is free")
        case .taken: (false, "That name is taken.")
        case .unavailable(let problem): (false, problem == "reserved" ? "That name is reserved." : "That name can't be used.")
        case nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                Text("\(used) of \(freeExtraAliases) alias with another name used on the free plan")
                    .font(Fonts.bodySmall).foregroundStyle(p.muted).frame(maxWidth: .infinity, alignment: .leading)
                if !open { SmallButton(title: "Add an alias") { open = true }.disabled(full) }
            }
            if full && !open { Hint(text: "Turn your alias off to add a different one. Paid plans include more aliases and your own domain.") }
            if open {
                FieldLabel("Alias name")
                HStack(spacing: Space.sm) {
                    InputField(text: $name, placeholder: "shop.asha", label: "Alias name")
                    Text("@").font(Fonts.bodyLarge).foregroundStyle(p.muted)
                    DomainPicker(domain: $domain)
                }
                if let hint { Hint(text: hint.text, color: hint.ok ? p.success : p.danger).accessibilityAddTraits(.updatesFrequently) }
                Hint(text: "Once added, the name is yours for good, even if you turn the alias off.")
                ErrorText(text: error)
                HStack(spacing: Space.sm) {
                    PrimaryButton(title: "Add alias") {
                        busy = true
                        error = nil
                        Task {
                            do {
                                let n = name.trimmingCharacters(in: .whitespaces)
                                added(try await ops.addAddress(name: n, domain: domain), "\(n)@\(domain)")
                                name = ""
                                open = false
                            } catch { self.error = accountProblem(error) }
                            busy = false
                        }
                    }
                    .disabled(busy || { if case .available = status { false } else { true } }())
                    SecondaryButton(title: "Cancel") { open = false; error = nil }
                }
                .padding(.top, Space.sm)
            }
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        .onChange(of: name) { _, v in if v != v.lowercased() { name = v.lowercased() } }
        .task(id: name + domain) {
            status = nil
            let n = name.trimmingCharacters(in: .whitespaces)
            guard n.count >= 3 else { return }
            try? await Task.sleep(for: .milliseconds(350))
            if Task.isCancelled { return }
            status = try? await ops.checkName(n)
        }
    }
}

// MARK: Domains

private struct DomainsTab: View {
    var body: some View {
        SettingsGroup(title: "Your own domain", icon: .globe) {
            Line(title: "Mail at a domain you own, like you@yourname.com",
                 detail: "Comes with paid and Business plans. You add the domain here, copy a few DNS records to where it's registered, and VaultSpec checks each one before any mail is accepted.") {
                Tag(text: "Paid plans")
            }
        }
    }
}

// MARK: Appearance

private struct AppearanceTab: View {
    let onTour: () -> Void
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @Environment(\.palette) private var p

    var body: some View {
        SettingsGroup(title: "Appearance", icon: .sun) {
            let choices: [(Appearance, String, String)] = [
                (.system, "Same as \(deviceWord)", "Light by day, dark at night, as your \(deviceWord) is set"),
                (.light, "Light", "Paper and navy ink"),
                (.dark, "Dark", "Navy paper, for low light"),
            ]
            ForEach(Array(choices.enumerated()), id: \.offset) { i, c in
                let on = appearance == c.0.rawValue
                if i > 0 { Hairline() }
                Button { appearance = c.0.rawValue } label: {
                    HStack(spacing: Space.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.1).font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                            Text(c.2).font(Fonts.bodySmall).foregroundStyle(p.muted)
                        }
                        Spacer(minLength: 0)
                        RadioMark(on: on)
                    }
                    .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                    .background(on ? p.raised : .clear)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        SettingsGroup(title: "Getting around", icon: .compass) {
            Button(action: onTour) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show the tour again").font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                        Text("A short look at sections, sealed mail, the envelope header and sorting")
                            .font(Fonts.bodySmall).foregroundStyle(p.muted).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    PhIcon(.arrowRight, size: 16, color: p.muted)
                }
                .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: Notifications

private struct NotificationsTab: View {
    let box: Mailbox
    let live: LiveMail?
    @Environment(\.palette) private var p
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if let live {
            let n = live.notify
            SettingsGroup(title: "New mail", icon: .bell) {
                Toggle(isOn: Binding(get: { n.on }, set: { on in Task { await live.setNotifications(on) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notify me").font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                        Text("Who it's from and the subject, opened on this \(deviceWord). The server never sees them.")
                            .font(Fonts.bodySmall).foregroundStyle(p.muted)
                    }
                }
                .tint(p.accent)
                .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                if n.deniedBySystem {
                    Hairline()
                    Line(title: "Off in iOS Settings", detail: "Allow notifications for VaultSpec Mail there, then turn this on again.") {
                        SmallButton(title: "Open Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                    }
                }
            }
            if n.on {
                SettingsGroup(title: "Sections that alert", icon: .tray) {
                    ForEach(Array(box.visibleSections.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Hairline() }
                        Toggle(isOn: Binding(get: { n.sections.contains(s.id) }, set: { live.setNotify(s.id, alerts: $0) })) {
                            HStack(spacing: Space.md) {
                                SectionMark(section: s)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                                    Text(s.description).font(Fonts.bodySmall).foregroundStyle(p.muted).lineLimit(2)
                                }
                            }
                        }
                        .tint(p.accent)
                        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                    }
                }
                Note(icon: .info, text: "Mail in other sections still arrives quietly in Notification Center, without a sound. Spam never alerts.")
            }
            Note(icon: .lockKey, text: "To open new mail while your \(deviceWord) is locked, notifications keep your address keys on this \(deviceWord) after its first unlock, and nothing else: they can't sign, send or reach your account. Turning notifications off removes them.")
                .task(id: scenePhase) { await live.checkSystemPermission() }
        } else {
            SettingsGroup(title: "New mail", icon: .bell) {
                Line(title: "Notifications", detail: "The sample mailbox gets no new mail. Sign in to choose which sections notify you.")
            }
        }
    }
}

// MARK: Security

private struct SecurityTab: View {
    let info: MailSession.AccountInfo
    let ops: AccountOps
    let say: (String) -> Void
    @State private var open = false
    @State private var current = ""
    @State private var next = ""
    @State private var again = ""
    @State private var busy = false
    @State private var error: String?
    @Environment(\.palette) private var p

    var body: some View {
        SettingsGroup(title: "Password", icon: .lockKey) {
            Line(title: "Change your password", detail: "Your mail and keys stay as they are. Every other device is signed out and needs the new password.",
                 trailing: open ? nil : AnyView(SmallButton(title: "Change") { open = true })) {
                if open {
                    FieldLabel("Current password")
                    InputField(text: $current, label: "Current password", secret: true, content: .password)
                    FieldLabel("New password")
                    InputField(text: $next, label: "New password", secret: true, content: .newPassword)
                    if !next.isEmpty && next.count < 10 { Hint(text: "Use at least 10 characters.", color: p.danger) }
                    FieldLabel("New password again")
                    InputField(text: $again, label: "New password again", secret: true, content: .newPassword)
                    if !again.isEmpty && again != next { Hint(text: "The two don't match.", color: p.danger) }
                    ErrorText(text: error)
                    HStack(spacing: Space.sm) {
                        PrimaryButton(title: "Change password") {
                            busy = true
                            error = nil
                            Task {
                                do {
                                    try await ops.changePassword(current: current, new: next)
                                    current = ""; next = ""; again = ""; open = false
                                    say("Password changed. Other devices are signed out.")
                                } catch { self.error = accountProblem(error) }
                                busy = false
                            }
                        }
                        .disabled(busy || current.isEmpty || next.count < 10 || again != next)
                        SecondaryButton(title: "Cancel") { open = false; error = nil; current = ""; next = ""; again = "" }
                    }
                    .padding(.top, Space.sm)
                }
            }
        }
        SettingsGroup(title: "Two-step sign-in", icon: .shieldCheck) {
            Line(title: info.twoFactor ? "On" : "Off",
                 detail: info.twoFactor ? "Signing in asks for a code from your authenticator app."
                    : "Turn it on in VaultSpec Pass or Authenticator: signing in will then also ask for a code from your phone.") {
                Tag(text: info.twoFactor ? "On" : "Off", on: info.twoFactor)
            }
        }
    }
}

// MARK: Parts, as Android's Settings

/// A titled card of rows.
struct SettingsGroup<Content: View>: View {
    let title: String
    let icon: Ph
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                PhIcon(icon, size: 16, color: p.muted)
                Text(title).font(Fonts.labelMedium).foregroundStyle(p.muted)
            }
            .padding(.leading, Space.xs)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(p.surface, in: .rect(cornerRadius: Radius.medium))
                .clipShape(.rect(cornerRadius: Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(p.outline, lineWidth: 1))
        }
    }
}

/// A row: a title and a line of detail, an optional action at the right, then anything below (a form).
private struct Line<Below: View>: View {
    let title: String
    var detail: String? = nil
    var off = false
    var trailing: AnyView? = nil
    @ViewBuilder var below: Below
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(off ? p.muted : p.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail).font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let trailing { trailing }
            }
            .accessibilityElement(children: .combine)
            below
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
    }
}

extension Line where Below == EmptyView {
    init(title: String, detail: String? = nil, off: Bool = false, trailing: AnyView? = nil) {
        self.init(title: title, detail: detail, off: off, trailing: trailing) { EmptyView() }
    }
}

private struct Tag: View {
    let text: String
    var on = false
    @Environment(\.palette) private var p

    var body: some View {
        Text(text).font(Fonts.labelSmall).foregroundStyle(on ? p.success : p.muted)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(on ? p.success.opacity(0.12) : p.raised, in: .capsule)
            .overlay(Capsule().stroke(on ? p.success.opacity(0.35) : p.outline, lineWidth: 1))
            .padding(.top, 2)
    }
}

private struct SmallButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Text(title).font(Fonts.labelMedium).foregroundStyle(p.text)
                .padding(.horizontal, Space.md).frame(minHeight: 36)
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
                .contentShape(.rect)
                .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressStyle())
        .frame(minHeight: 44)
    }
}

private struct Note: View {
    let icon: Ph
    let text: String
    @Environment(\.palette) private var p

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            PhIcon(icon, size: 16, color: p.muted).padding(.top, 2)
            Text(text).font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(p.outline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}
