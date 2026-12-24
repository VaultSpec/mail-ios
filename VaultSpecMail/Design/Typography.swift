import CoreText
import SwiftUI

/// Public Sans for the interface, Source Serif 4 for subjects and titles: one variable file each (SIL Open Font
/// Licence, see licenses/), the same as Mail for Android and the web. Everything follows Dynamic Type.
enum MailFont {
    static let sans = "Public Sans"
    static let serif = "Source Serif 4"

    private static let registered: Bool = {
        var any = false
        for name in ["PublicSans-Variable", "SourceSerif4-Variable"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            // Fails harmlessly if it was registered already
            any = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) || any
        }
        return any
    }()

    /// Registers both fonts with this process once.
    static func register() { _ = registered }
}

extension Font {
    /// Public Sans at `size`, scaling with `style`.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        MailFont.register()
        return .custom(MailFont.sans, size: size, relativeTo: style).weight(weight)
    }

    /// Source Serif 4 at `size`, set like a letterhead: semibold.
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .semibold, relativeTo style: Font.TextStyle = .title2) -> Font {
        MailFont.register()
        return .custom(MailFont.serif, size: size, relativeTo: style).weight(weight)
    }
}

/// The type scale (Android's MailTypography, at iOS's slightly larger reading sizes).
enum Fonts {
    /// The welcome screen's headline.
    static let display = Font.serif(30, relativeTo: .largeTitle)
    /// Screen titles, message subjects.
    static let headline = Font.serif(23, relativeTo: .title2)
    /// Tour card titles, sheet titles.
    static let headlineSmall = Font.serif(21, relativeTo: .title3)
    static let titleMedium = Font.sans(17, .semibold, relativeTo: .headline)
    static let titleSmall = Font.sans(15, .semibold, relativeTo: .subheadline)
    static let bodyLarge = Font.sans(17, relativeTo: .body)
    static let bodyMedium = Font.sans(15, relativeTo: .subheadline)
    static let bodySmall = Font.sans(13, relativeTo: .footnote)
    static let label = Font.sans(16, .semibold, relativeTo: .callout)
    static let labelMedium = Font.sans(13, .medium, relativeTo: .footnote).monospacedDigit()
    static let labelSmall = Font.sans(12, .medium, relativeTo: .caption).monospacedDigit()
}
