import SwiftUI

/// The tint printed inside security envelopes: two crossed sets of fine lines (web: --tint-pattern, 135° every 4 pt at
/// 22%, 45° every 6 pt at 13%). It marks only what is still sealed: unopened rows, the tour card's edge, the welcome
/// screen's top. `strength` fades it (0 = gone).
struct SecurityTint: View, Animatable {
    var color: Color
    var strength: Double = 1

    var animatableData: Double {
        get { strength }
        set { strength = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard strength > 0 else { return }
            let w = size.width, h = size.height
            var dense = Path()
            // 135° lines: x - y = c, every 4 pt
            var c = -h
            while c < w {
                dense.move(to: CGPoint(x: c, y: 0))
                dense.addLine(to: CGPoint(x: c + h, y: h))
                c += 4
            }
            context.stroke(dense, with: .color(color.opacity(0.22 * strength)), lineWidth: 1)
            var light = Path()
            // 45° lines: x + y = c, every 6 pt
            c = 0
            while c < w + h {
                light.move(to: CGPoint(x: c, y: 0))
                light.addLine(to: CGPoint(x: c - h, y: h))
                c += 6
            }
            context.stroke(light, with: .color(color.opacity(0.13 * strength)), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
