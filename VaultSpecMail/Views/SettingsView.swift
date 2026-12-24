import SwiftUI

/// Settings for the sample mailbox: how Mail looks, and the tour again. Account, addresses, domains and security come
/// with signing in to a real mailbox.
struct SettingsView: View {
    let ui: MailUI
    let live: LiveMail?
    let menu: (() -> Void)?
    let onTour: () -> Void
    @Environment(\.palette) private var p
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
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

                SettingsGroup(title: "Account", icon: .user) {
                    if let live {
                        account(live)
                    } else {
                        Text("This is sample mail. Sign in to see your account, addresses, domains and security here.")
                            .font(Fonts.bodySmall).foregroundStyle(p.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
                    }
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
    }
}

extension SettingsView {
    /// Who is signed in, Face ID, and signing out. Addresses, password and recovery come with the full settings.
    @ViewBuilder func account(_ live: LiveMail) -> some View {
        let s = live.session
        VStack(alignment: .leading, spacing: 2) {
            Text(s.name).font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
            Text(s.addresses.joined(separator: " · ")).font(Fonts.bodySmall).foregroundStyle(p.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        .accessibilityElement(children: .combine)
        let biometry = s.device.biometry
        if biometry != .none {
            Hairline()
            Toggle(isOn: Binding(get: { live.biometricsOn }, set: { live.setBiometrics($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Unlock with \(biometry.word)").font(Fonts.bodyMedium.weight(.semibold)).foregroundStyle(p.text)
                    Text("Otherwise Mail asks for your password when it opens").font(Fonts.bodySmall).foregroundStyle(p.muted)
                }
            }
            .tint(p.accent)
            .padding(.horizontal, Space.lg).padding(.vertical, Space.md)
        }
        Hairline()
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

/// A titled card of rows, as Android's Settings groups.
private struct SettingsGroup<Content: View>: View {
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
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(p.surface, in: .rect(cornerRadius: Radius.medium))
                .clipShape(.rect(cornerRadius: Radius.medium))
                .overlay(RoundedRectangle(cornerRadius: Radius.medium).stroke(p.outline, lineWidth: 1))
        }
    }
}
