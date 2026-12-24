import SwiftUI

// The Security envelope look, the same values as Mail for Android (ui/Theme.kt) and the web (styles.css): paper and
// navy ink, wax-seal red only for the seal, unread mail and danger, and the fine tint printed inside envelopes for
// what is still sealed.

struct MailPalette: Sendable {
    let background, side, surface, raised, pressed: Color
    let outline, strong: Color
    let text, body, muted, faint: Color
    /// `accent` fills the one primary control, under `onAccent`; `accentText` is for links.
    let accent, onAccent, accentText: Color
    /// Wax-seal red: the seal, unread mail. `tint` draws the envelope's security pattern.
    let seal, tint: Color
    let success, danger, favorite: Color
    let dark: Bool
    /// Section inks for the stored palette (`Sorter.palette`), drawn for this theme.
    let sectionInks: [Color]

    // Contrast (WCAG AA): every text colour passes 4.5:1 on its grounds, faint included, in both themes.
    static let dark = MailPalette(
        background: Color(hex: 0x0D1322), side: Color(hex: 0x111A2C), surface: Color(hex: 0x152035), raised: Color(hex: 0x1C2842),
        pressed: Color(hex: 0x24314F), outline: Color(hex: 0x222E47), strong: Color(hex: 0x34425F),
        text: Color(hex: 0xEEF1F7), body: Color(hex: 0xC8CFDD), muted: Color(hex: 0xA0AAC0), faint: Color(hex: 0x8E99B2),
        accent: Color(hex: 0xE8ECF5), onAccent: Color(hex: 0x101A2E), accentText: Color(hex: 0xA9BFF2),
        seal: Color(hex: 0xE2656C), tint: Color(hex: 0x8B98B3),
        success: Color(hex: 0x6CC79A), danger: Color(hex: 0xF07A72), favorite: Color(hex: 0xE5B350), dark: true,
        sectionInks: [0xEEF1F7, 0x7FA6EC, 0x6CC79A, 0x6EC3D3, 0xE0B55A, 0xEC84AE, 0xA9C868, 0xEE9670, 0xB59AE6, 0xD8C25A, 0xE68CC0].map { Color(hex: $0) }
    )

    static let light = MailPalette(
        background: Color(hex: 0xFBFBF8), side: Color(hex: 0xF1F3F7), surface: Color(hex: 0xF4F5F8), raised: Color(hex: 0xE9ECF2),
        pressed: Color(hex: 0xDFE3EB), outline: Color(hex: 0xE1E5EC), strong: Color(hex: 0xC6CDD9),
        text: Color(hex: 0x16213A), body: Color(hex: 0x34405A), muted: Color(hex: 0x56607A), faint: Color(hex: 0x626B82),
        accent: Color(hex: 0x16213A), onAccent: .white, accentText: Color(hex: 0x24448A),
        seal: Color(hex: 0xA3242B), tint: Color(hex: 0x5D6B85),
        success: Color(hex: 0x2C6A4C), danger: Color(hex: 0xB3261E), favorite: Color(hex: 0xA86A12), dark: false,
        sectionInks: [0x16213A, 0x2F5FA8, 0x2C7A55, 0x2B7A8C, 0x9A6B12, 0xB0356A, 0x5F7A1E, 0xB5532C, 0x6F4FA0, 0x8A7414, 0xA8457E].map { Color(hex: $0) }
    )

    static func of(_ scheme: ColorScheme) -> MailPalette { scheme == .dark ? .dark : .light }

    /// A section's ink. Stored colours are `Sorter.palette` values, shared with the web and synced settings; each is
    /// drawn in its ink for this theme. A colour outside the palette keeps its own hex.
    func ink(_ section: MailSection) -> Color {
        if let i = Sorter.palette.firstIndex(where: { $0.caseInsensitiveCompare(section.color) == .orderedSame }) { return sectionInks[i] }
        return Color(hexString: section.color) ?? faint
    }
}

/// The Mail icon's tile: solid wax-seal red, the same in both themes.
let logoRed = Color(hex: 0xA3242B)

/// 4pt steps.
enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

/// Corner radii, the family's 10 / 14 / 18.
enum Radius {
    static let small: CGFloat = 10
    static let medium: CGFloat = 14
    static let large: CGFloat = 18
}

// MARK: The palette in the environment

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = MailPalette.light
}

extension EnvironmentValues {
    var palette: MailPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Puts the palette for the current colour scheme into the environment. Applied at the root and inside sheets.
private struct Themed: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let p = MailPalette.of(scheme)
        content.environment(\.palette, p).tint(p.accentText).foregroundStyle(p.text)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

// MARK: Appearance

/// Light, dark, or the same as the device, kept in the app's preferences.
enum Appearance: String, CaseIterable, Sendable {
    case system, light, dark
    static let key = "appearance.mode"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

// MARK: Colour helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    /// `#rrggbb`, or nil.
    init?(hexString: String) {
        var s = hexString
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    /// WCAG relative luminance.
    var luminance: Double {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ v: CGFloat) -> Double {
            let v = Double(v)
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG contrast ratio between two colours.
    func contrast(with other: Color) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// Initials for an avatar: first and last word of the name, else the address's first letter.
func initials(name: String, email: String) -> String {
    let cleaned = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " })
    let words = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
    var s = words.first.map { String($0.prefix(1)) } ?? ""
    if words.count > 1, let last = words.last { s += String(last.prefix(1)) }
    s = s.uppercased()
    return s.isEmpty ? String(email.prefix(1)).uppercased() : s
}
