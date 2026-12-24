import SwiftUI

/// Phosphor Icons 2.1, regular weight (MIT, https://phosphoricons.com; licence in licenses/MIT-Phosphor.txt): the same
/// icons and the same names as Mail for Android (ui/Ph.kt) and the web. Template SVGs in Assets.xcassets as
/// `ph.<phosphor name>`, tinted with `foregroundStyle`.
nonisolated enum Ph: String {
    case archive, at, globe, gear, shieldCheck = "shield-check", arrowLeft = "arrow-left", check, fileText = "file-text"
    case tray, info, lock, signOut = "sign-out", envelopeOpen = "envelope-open", list, paperclip
    case penLine = "pencil-simple-line", pencil = "pencil-simple", plus
    case replyAll = "arrow-bend-double-up-left", forward = "arrow-bend-up-right", reply = "arrow-bend-up-left"
    case search = "magnifying-glass", send = "paper-plane-right", spam = "warning-octagon", sliders = "sliders-horizontal"
    case star, trash, compass, x, monitor, sun, moon, shieldWarning = "shield-warning", undo = "arrow-u-up-left"
    case caretDown = "caret-down", eye, eyeSlash = "eye-slash", fingerprint, copy, key, rotateCw = "arrow-clockwise"
    case lockKey = "lock-key", cloudSlash = "cloud-slash", download = "download-simple", image
    case arrowUp = "arrow-up", arrowDown = "arrow-down", arrowRight = "arrow-right", restore = "arrow-counter-clockwise"
    case user, briefcase, receipt, bell, newspaper, users, tag, airplane, house, bank, shoppingBag = "shopping-bag"
    case graduationCap = "graduation-cap", heartbeat, code, car, gameController = "game-controller", forkKnife = "fork-knife"
    case starFill = "star-fill"

    var image: Image { Image("ph.\(rawValue)") }

    /// A section's stored icon name (kept from the older Lucide set, as on the web) drawn with Phosphor.
    static func section(_ name: String) -> Ph {
        switch name {
        case "user": .user
        case "briefcase": .briefcase
        case "receipt": .receipt
        case "bell": .bell
        case "newspaper": .newspaper
        case "users": .users
        case "plane": .airplane
        case "house": .house
        case "landmark": .bank
        case "shopping-bag": .shoppingBag
        case "graduation-cap": .graduationCap
        case "heart-pulse": .heartbeat
        case "code": .code
        case "car": .car
        case "gamepad-2": .gameController
        case "utensils": .forkKnife
        case "star": .star
        default: .tag
        }
    }
}

/// A Phosphor icon at a size, in a colour. Decorative unless given a label.
struct PhIcon: View {
    let icon: Ph
    var size: CGFloat = 18
    var color: Color? = nil

    init(_ icon: Ph, size: CGFloat = 18, color: Color? = nil) {
        self.icon = icon
        self.size = size
        self.color = color
    }

    @ScaledMetric private var scale: CGFloat = 1

    var body: some View {
        icon.image
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size * min(scale, 1.6), height: size * min(scale, 1.6))
            .foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
            .accessibilityHidden(true)
    }
}
