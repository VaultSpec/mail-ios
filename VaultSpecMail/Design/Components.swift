import SwiftUI

// The shared parts, as in Mail for Android (Inbox.kt "Parts", Auth.kt "Pieces"): softly rounded 10 pt controls,
// the one primary action filled with ink.

/// The one primary action: filled with ink.
struct PrimaryButton: View {
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    let title: String
    var icon: Ph? = nil
    var tall = false
    var fill = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                if let icon { PhIcon(icon, size: 18, color: p.onAccent) }
                Text(title).font(Fonts.label).foregroundStyle(p.onAccent)
            }
            .padding(.horizontal, tall ? 22 : 18)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: tall ? 56 : 48)
            .background(p.accent, in: .rect(cornerRadius: Radius.small))
            .contentShape(.rect(cornerRadius: Radius.small))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressStyle())
    }
}

struct SecondaryButton: View {
    @Environment(\.palette) private var p
    let title: String
    var icon: Ph? = nil
    var tall = false
    var fill = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                if let icon { PhIcon(icon, size: 16, color: p.text) }
                Text(title).font(Fonts.label).foregroundStyle(p.text)
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: tall ? 56 : 48)
            .background(p.raised, in: .rect(cornerRadius: Radius.small))
            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
            .contentShape(.rect(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
    }
}

/// A text link that is a button, 48 pt tall.
struct LinkButton: View {
    @Environment(\.palette) private var p
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(Fonts.label).foregroundStyle(p.accentText)
                .padding(.horizontal, Space.md).frame(minHeight: 48).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

/// Dims a little while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// An icon-only button in a toolbar, 44 pt, with its label for VoiceOver.
struct ToolButton: View {
    @Environment(\.palette) private var p
    let icon: Ph
    let label: String
    var color: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PhIcon(icon, size: 20, color: color ?? p.muted).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// A labelled action in the reader's toolbar, for the choices that need words (Not spam, Restore, Delete forever).
struct ToolPill: View {
    @Environment(\.palette) private var p
    let icon: Ph
    let title: String
    var danger = false
    let action: () -> Void

    var body: some View {
        let ink = danger ? p.danger : p.text
        Button(action: action) {
            HStack(spacing: 6) {
                PhIcon(icon, size: 16, color: ink)
                Text(title).font(Fonts.label).foregroundStyle(ink)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(danger ? p.danger.opacity(0.4) : p.outline, lineWidth: 1))
            .contentShape(.rect(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
    }
}

/// A filter chip: filled with ink when on.
struct Chip: View {
    @Environment(\.palette) private var p
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(Fonts.bodySmall.weight(.medium)).foregroundStyle(on ? p.background : p.body)
                .padding(.horizontal, 14).frame(minHeight: 36)
                .background(on ? p.text : .clear, in: .rect(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(on ? .clear : p.outline, lineWidth: 1))
                .contentShape(.rect(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// A round avatar with initials.
struct Avatar: View {
    @Environment(\.palette) private var p
    let name: String
    let email: String
    var size: CGFloat = 40

    var body: some View {
        Text(initials(name: name, email: email))
            .font(.sans(13 * size / 40, .semibold, relativeTo: .footnote))
            .foregroundStyle(p.text)
            .frame(width: size, height: size)
            .background(p.raised, in: .circle)
            .overlay(Circle().stroke(p.strong, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A section's icon in its own ink. Always shown beside the section's name, so VoiceOver skips it.
struct SectionMark: View {
    @Environment(\.palette) private var p
    let section: MailSection
    var size: CGFloat = 18

    var body: some View {
        PhIcon(Ph.section(Sorter.iconOf(section)), size: size, color: p.ink(section))
    }
}

/// A one-line search box.
struct SearchField: View {
    @Environment(\.palette) private var p
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var text: String
    let placeholder: String
    /// "Search Primary" doesn't fit at the biggest text sizes; the field still says where it searches to VoiceOver.
    private var prompt: String { typeSize.isAccessibilitySize ? "Search" : placeholder }

    var body: some View {
        HStack(spacing: Space.md) {
            PhIcon(.search, size: 18, color: p.muted)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(p.faint))
                .font(Fonts.bodyMedium)
                .foregroundStyle(p.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityLabel(placeholder)
            if !text.isEmpty {
                Button { text = "" } label: { PhIcon(.x, size: 16, color: p.muted).frame(width: 36, height: 36).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Space.lg).padding(.trailing, Space.xs)
        .frame(minHeight: 48)
        .background(p.surface, in: .rect(cornerRadius: Radius.small))
        .overlay(RoundedRectangle(cornerRadius: Radius.small).stroke(p.outline, lineWidth: 1))
    }
}

/// A hairline.
struct Hairline: View {
    @Environment(\.palette) private var p
    var vertical = false
    var body: some View {
        Rectangle().fill(p.outline).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// A radio mark: a ring, with a dot when on.
struct RadioMark: View {
    @Environment(\.palette) private var p
    let on: Bool
    var body: some View {
        Circle().stroke(on ? p.text : p.strong, lineWidth: 1.5).frame(width: 20, height: 20)
            .overlay { if on { Circle().fill(p.text).frame(width: 10, height: 10) } }
    }
}

/// A checkbox mark, ink-filled when on.
struct CheckMark: View {
    @Environment(\.palette) private var p
    let on: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(on ? p.accent : .clear)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? p.accent : p.strong, lineWidth: 1.5))
            .overlay { if on { PhIcon(.check, size: 14, color: p.onAccent) } }
            .frame(width: 22, height: 22)
    }
}

/// The device's name for what it is, for the wording ("Sorted on this iPhone").
@MainActor var deviceWord: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
