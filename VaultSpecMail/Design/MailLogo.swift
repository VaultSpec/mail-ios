import SwiftUI

/// The VaultSpec Mail icon (vaultspec-mail web/public/landing/mail.svg): the VaultSpec twelve-bar mark with an envelope
/// cut out, white on the wax-seal red tile. Drawn on the icon's 108 grid.
struct MailLogo: View {
    var size: CGFloat
    var label: String? = nil

    private static let bars: [(CGFloat, CGFloat)] = [(21, 34), (27, 42), (33, 52), (39, 62), (45, 72), (51, 78), (57, 78), (63, 72),
                                                     (69, 62), (75, 52), (81, 42), (87, 34)]

    var body: some View {
        Canvas { context, canvas in
            let s = min(canvas.width, canvas.height) / 108
            context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 108 * s, height: 108 * s), cornerRadius: 24.3 * s, style: .continuous),
                         with: .color(logoRed))
            // The bars go on their own layer so the envelope clears only them, not the tile
            context.drawLayer { layer in
                for (cx, h) in Self.bars {
                    layer.fill(Path(roundedRect: CGRect(x: (cx - 2) * s, y: (54 - h / 2) * s, width: 4 * s, height: h * s), cornerRadius: 2 * s),
                               with: .color(.white))
                }
                layer.blendMode = .clear
                let cut = StrokeStyle(lineWidth: 4.5 * s, lineCap: .round, lineJoin: .round)
                layer.stroke(Path(roundedRect: CGRect(x: 31 * s, y: 38 * s, width: 46 * s, height: 32 * s), cornerRadius: 4 * s),
                             with: .color(.black), style: cut)
                var flap = Path()
                flap.move(to: CGPoint(x: 33 * s, y: 41 * s))
                flap.addLine(to: CGPoint(x: 54 * s, y: 57 * s))
                flap.addLine(to: CGPoint(x: 75 * s, y: 41 * s))
                layer.stroke(flap, with: .color(.black), style: cut)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(label == nil)
        .accessibilityLabel(label ?? "")
    }
}

/// The logo beside the product name, as at the top of the auth screens and the drawer.
struct Brand: View {
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: Space.md) {
            MailLogo(size: 30)
            Text("VaultSpec Mail").font(Fonts.titleMedium).foregroundStyle(p.text)
        }
        .accessibilityElement(children: .combine)
    }
}
