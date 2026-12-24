import SwiftUI

/// A short guided look around the mailbox, the same tour as Mail for Android and the web (Tour.kt, Tour.tsx) and in
/// the same form as Pass for iOS: the screen dims, one real part of the app is lifted out of it, and a card says what
/// it does. A stop may set the app up first (open the drawer, open a message); a stop whose part never shows is
/// skipped. Skip, Done or the close button ends it.
struct TourStep {
    let title: String
    let text: String
    /// Finds the part to point at among the marked ones (window coordinates); nil means a card in the middle.
    var target: (([String: CGRect]) -> CGRect?)? = nil
    var before: () -> Void = {}
}

/// Where the parts the tour can point at are, in window coordinates. Marked with `tourTarget(_:)`; parts inside
/// pushed screens and sheets report here too, which a preference couldn't do across navigation containers.
@Observable
final class TourTargets {
    var rects: [String: CGRect] = [:]
    /// A part low in a scrolling list that the tour wants scrolled into view.
    var reveal: String?
}

extension EnvironmentValues {
    @Entry var tourTargets: TourTargets? = nil
}

extension Dictionary where Key == String, Value == CGRect {
    /// All the marked parts whose key starts with `prefix`, as one outline.
    func around(_ prefix: String) -> CGRect? {
        filter { $0.key.hasPrefix(prefix) && $0.value.width > 1 && $0.value.height > 1 }.values.reduce(nil) { acc, r in acc.map { $0.union(r) } ?? r }
    }
}

private struct TourTarget: ViewModifier {
    let key: String
    @Environment(\.tourTargets) private var targets
    /// The last place seen: a screen that comes back (popping the reader) reports it again, as its geometry
    /// hasn't changed and so isn't reported anew.
    @State private var last: CGRect?

    func body(content: Content) -> some View {
        if let targets {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { last = $0; targets.rects[key] = $0 }
                .onAppear { if let last { targets.rects[key] = last } }
                .onDisappear { targets.rects[key] = nil }
        } else {
            content
        }
    }
}

extension View {
    /// Marks a part of the app the tour can point at.
    func tourTarget(_ key: String) -> some View { modifier(TourTarget(key: key)) }
}

/// Whether this mailbox has had its tour on this device.
enum TourSeen {
    private static func key(_ who: String) -> String { "tour.seen.v1.\(who)" }
    static func get(_ who: String) -> Bool { UserDefaults.standard.bool(forKey: key(who)) }
    static func set(_ who: String) { UserDefaults.standard.set(true, forKey: key(who)) }
    static func reset() {
        for k in UserDefaults.standard.dictionaryRepresentation().keys where k.hasPrefix("tour.seen.") { UserDefaults.standard.removeObject(forKey: k) }
    }
}

struct TourOverlay: View {
    let steps: [TourStep]
    let targets: TourTargets
    let onDone: () -> Void

    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var i = 0
    @State private var dir = 1
    @State private var hole: CGRect?
    @State private var ready = false
    @State private var cardHeight: CGFloat = 0
    @AccessibilityFocusState private var cardFocused: Bool

    private static let pad: CGFloat = 6
    private static let ease = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.45)

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let area = geo.size
            let step = steps[i]
            let last = i == steps.count - 1
            let spot = hole ?? CGRect(x: area.width / 2, y: area.height / 2, width: 0, height: 0)
            let radius = Radius.medium + Self.pad
            let cardWidth = min(area.width - 32, 360)
            let at = cardOrigin(hole: hole, width: cardWidth, area: area)

            ZStack(alignment: .topLeading) {
                Spotlight(hole: spot, radius: radius)
                    .fill(Color(hex: 0x0A101E).opacity(0.56), style: FillStyle(eoFill: true))
                    // The page underneath can't be touched while the tour is on
                    .contentShape(.rect)
                    .onTapGesture {}
                    .accessibilityHidden(true)

                if hole != nil {
                    RoundedRectangle(cornerRadius: radius + 1, style: .continuous)
                        .stroke(p.background, lineWidth: 2)
                        .frame(width: spot.width + 2, height: spot.height + 2)
                        .offset(x: spot.minX - 1, y: spot.minY - 1)
                        .allowsHitTesting(false)
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .stroke(p.accentText, lineWidth: 2)
                        .frame(width: spot.width + 6, height: spot.height + 6)
                        .offset(x: spot.minX - 3, y: spot.minY - 3)
                        .allowsHitTesting(false)
                }

                card(step: step, last: last)
                    .frame(width: cardWidth)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .offset(x: at.x, y: at.y)
                    .opacity(ready ? 1 : 0)
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .animation(reduced ? nil : Self.ease, value: spot)
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: ready)
            .task(id: i) { await settle(origin: origin, area: area) }
        }
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
    }

    /// Sets up the stop, waits for its part to show (a drawer slides in, a message opens) and follows it while it
    /// settles; a stop whose part doesn't show is skipped in the direction of travel.
    private func settle(origin: CGPoint, area: CGSize) async {
        let step = steps[i]
        ready = false
        step.before()
        guard let find = step.target else { hole = nil; ready = true; focus(); return }
        try? await Task.sleep(for: .milliseconds(320))
        func place() -> CGRect? {
            guard let r = find(targets.rects) else { return nil }
            let local = r.offsetBy(dx: -origin.x, dy: -origin.y)
            guard local.width > 1, local.height > 1, local.maxX > 0, local.maxY > 0, local.minX < area.width, local.minY < area.height else { return nil }
            // Kept inside the screen so the ring around a part at the edge shows whole
            let padded = local.insetBy(dx: -Self.pad, dy: -Self.pad)
            let inside = padded.intersection(CGRect(origin: .zero, size: area).insetBy(dx: 4, dy: 4))
            return inside.isNull ? padded : inside
        }
        let started = Date.now
        while !Task.isCancelled {
            if let r = place() { hole = r; ready = true; focus(); break }
            if Date.now.timeIntervalSince(started) > 1.4 {
                let next = i + dir
                if steps.indices.contains(next) { i = next } else { onDone() }
                return
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        // Follow it while it settles (a sheet or a push still moving)
        for _ in 0..<20 where !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
            if let r = place(), r != hole { hole = r }
        }
    }

    private func focus() {
        Task { try? await Task.sleep(for: .milliseconds(250)); cardFocused = true }
    }

    private func cardOrigin(hole h: CGRect?, width: CGFloat, area: CGSize) -> CGPoint {
        let margin: CGFloat = 16, gap: CGFloat = 14
        guard let h else { return CGPoint(x: (area.width - width) / 2, y: (area.height - cardHeight) / 2) }
        let x = min(max(h.minX, margin), max(margin, area.width - width - margin))
        if area.height - h.maxY - gap >= cardHeight + margin { return CGPoint(x: x, y: h.maxY + gap) }
        if h.minY - gap >= cardHeight + margin { return CGPoint(x: x, y: h.minY - gap - cardHeight) }
        if area.width - h.maxX - gap >= width + margin {
            return CGPoint(x: h.maxX + gap, y: min(max(h.minY, margin), max(margin, area.height - cardHeight - margin)))
        }
        return CGPoint(x: x, y: area.height - cardHeight - margin * 2)
    }

    private func card(step: TourStep, last: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            SecurityTint(color: p.tint).frame(height: 6).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("\(i + 1) of \(steps.count)").font(Fonts.labelMedium).foregroundStyle(p.muted)
                    Spacer()
                    Button(action: onDone) {
                        PhIcon(.x, size: 18, color: p.muted).frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("End the tour")
                }
                .padding(.trailing, -Space.sm)
                Text(step.title)
                    .font(Fonts.headlineSmall)
                    .foregroundStyle(p.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($cardFocused)
                Text(step.text)
                    .font(Fonts.bodyMedium)
                    .foregroundStyle(p.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.sm)
                HStack(spacing: 4) {
                    ForEach(steps.indices, id: \.self) { n in
                        Capsule().fill(n <= i ? p.text : p.raised).frame(height: 3)
                    }
                }
                .padding(.vertical, Space.lg)
                .accessibilityHidden(true)
                HStack(spacing: Space.sm) {
                    if i > 0 {
                        SecondaryButton(title: "Back", icon: .arrowLeft, fill: true) { dir = -1; i -= 1 }
                    } else {
                        SecondaryButton(title: "Skip", fill: true, action: onDone)
                    }
                    PrimaryButton(title: last ? "Done" : i == 0 ? "Show me" : "Next", fill: true) {
                        dir = 1
                        if last { onDone() } else { i += 1 }
                    }
                }
            }
            .padding(.leading, Space.lg).padding(.trailing, Space.lg)
            .padding(.top, Space.xs).padding(.bottom, Space.lg)
        }
        .background(p.background, in: shape)
        .clipShape(shape)
        .overlay(shape.stroke(p.outline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tour of Mail")
    }
}

/// The dimmed page with a rounded hole, filled even-odd.
private nonisolated struct Spotlight: Shape {
    var hole: CGRect
    var radius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(hole.minX, hole.minY), .init(hole.width, hole.height)) }
        set { hole = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if hole.width > 1 { path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous) }
        return path
    }
}
