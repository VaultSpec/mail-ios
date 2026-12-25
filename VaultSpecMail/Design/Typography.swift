import CoreText
import SwiftUI

/// IBM Plex Sans for everything, titles in its heavier weights, and IBM Plex Mono for codes and keys (SIL Open Font
/// Licence, see licenses/), the same as VaultSpec Pass. Everything follows Dynamic Type.
enum MailFont {
    static let sans = "IBM Plex Sans"
    static let mono = "IBM Plex Mono"

    private static let registered: Bool = {
        var any = false
        for name in ["IBMPlexSans-Variable", "IBMPlexMono-Regular", "IBMPlexMono-Bold"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            // Fails harmlessly if it was registered already
            any = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) || any
        }
        return any
    }()

    /// Registers the fonts with this process once.
    static func register() { _ = registered }
}

extension Font {
    /// IBM Plex Sans at `size`, scaling with `style`.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        MailFont.register()
        return .custom(MailFont.sans, size: size, relativeTo: style).weight(weight)
    }

    /// A title: IBM Plex Sans, semibold by default.
    static func heading(_ size: CGFloat, _ weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle = .title2) -> Font {
        MailFont.register()
        return .custom(MailFont.sans, size: size, relativeTo: style).weight(weight)
    }

    /// IBM Plex Mono, for codes and recovery keys.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        MailFont.register()
        return .custom(MailFont.mono, size: size, relativeTo: style).weight(weight)
    }
}

/// The type scale (Android's MailTypography, at iOS's slightly larger reading sizes).
enum Fonts {
    /// The welcome screen's headline.
    static let display = Font.heading(28, relativeTo: .largeTitle)
    /// Screen titles, message subjects.
    static let headline = Font.heading(22, relativeTo: .title2)
    /// Tour card titles, sheet titles.
    static let headlineSmall = Font.heading(20, relativeTo: .title3)
    static let titleMedium = Font.sans(17, .semibold, relativeTo: .headline)
    static let titleSmall = Font.sans(15, .semibold, relativeTo: .subheadline)
    static let bodyLarge = Font.sans(17, relativeTo: .body)
    static let bodyMedium = Font.sans(15, relativeTo: .subheadline)
    static let bodySmall = Font.sans(13, relativeTo: .footnote)
    static let label = Font.sans(16, .semibold, relativeTo: .callout)
    static let labelMedium = Font.sans(13, .medium, relativeTo: .footnote).monospacedDigit()
    static let labelSmall = Font.sans(12, .medium, relativeTo: .caption).monospacedDigit()
}
