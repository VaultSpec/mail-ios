import Foundation

/// A message its sender drew for a light page, in dark colours: every colour in its styles keeps its hue but swaps light
/// for dark, from the app's own surface (for white) to its text colour (for black). Pictures are left as they are.
/// The same rules as Android's DarkMail.kt.
nonisolated enum DarkMail {
    private static let names = "white|black|gr[ae]y|silver|lightgr[ae]y|darkgr[ae]y|dimgr[ae]y|gainsboro|whitesmoke|snow|ivory|red|darkred|green|darkgreen|blue|darkblue|navy|orange|yellow|purple|teal|maroon"
    private static let named: [String: Int] = [
        "white": 0xFFFFFF, "black": 0x000000, "gray": 0x808080, "silver": 0xC0C0C0, "lightgray": 0xD3D3D3, "darkgray": 0xA9A9A9,
        "dimgray": 0x696969, "gainsboro": 0xDCDCDC, "whitesmoke": 0xF5F5F5, "snow": 0xFFFAFA, "ivory": 0xFFFFF0, "red": 0xFF0000,
        "darkred": 0x8B0000, "green": 0x008000, "darkgreen": 0x006400, "blue": 0x0000FF, "darkblue": 0x00008B, "navy": 0x000080,
        "orange": 0xFFA500, "yellow": 0xFFFF00, "purple": 0x800080, "teal": 0x008080, "maroon": 0x800000,
    ]
    private static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: .caseInsensitive) }
    private static let styleBlock = regex(#"(<style[^>]*>)([^<]*)(</style>)"#)
    private static let tag = regex(#"<[a-z][^">]*+(?:"[^"]*+"[^">]*+)*+>"#)
    private static let styleAttr = regex(#"(\sstyle=")([^"]*)(")"#)
    private static let colourAttr = regex(#"(\s(?:bgcolor|color)=")([^"]*)(")"#)
    private static let declaration = regex(#"((?<![\w-])(?:background|border|outline|color|box-shadow|text-shadow|text-decoration)[\w-]*\s*:)([^;}]*)"#)
    // url(…) is matched so that a # inside an address is passed over
    private static let colour = regex(#"url\([^)]*\)|#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{3,4})\b|rgba?\([^)]*\)|(?<![\w-])(?:\#(names))(?![\w-])"#)
    private static let background = regex(#"(?<![\w-])background(?:-color)?\s*:([^;}]*)"#)
    private static let bgcolor = regex(#"\sbgcolor="([^"]*)""#)

    /// Red, green, blue and alpha, 0 to 1.
    private struct RGBA {
        let r, g, b, a: Double
        var light: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
        init(_ n: Int, _ a: Double = 1) { self.init(r: Double(n >> 16 & 255) / 255, g: Double(n >> 8 & 255) / 255, b: Double(n & 255) / 255, a: a) }
        init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
    }

    /// `html` recoloured, with white becoming `surface` and black `text` (0xRRGGBB). Nil when it's already a dark design.
    static func recolour(_ html: String, surface: Int, text: Int) -> String? {
        if isDark(html) { return nil }
        func swap(_ s: String) -> String { replace(colour, in: s) { g in parse(g[0]).map { css($0, surface, text) } ?? g[0] } }
        func declarations(_ s: String) -> String { replace(declaration, in: s) { $0[1] + swap($0[2]) } }
        let inTags = replace(tag, in: html) { t in
            let styled = replace(styleAttr, in: t[0]) { $0[1] + declarations($0[2]) + $0[3] }
            return replace(colourAttr, in: styled) { $0[1] + swap(legacy($0[2])) + $0[3] }
        }
        // Its own dark colours, if it has any, would be applied on top of these
        return replace(styleBlock, in: inTags) {
            $0[1] + declarations(asDrawn($0[2])) + $0[3]
        }
    }

    /// Without the sender's own dark colours: they'd be applied whatever page the message is shown on.
    static func asDrawn(_ html: String) -> String {
        html.replacingOccurrences(of: "prefers-color-scheme", with: "x-color-scheme", options: .caseInsensitive)
    }

    /// Whether the first background it sets is a dark one.
    private static func isDark(_ html: String) -> Bool {
        let ns = html as NSString
        var dark = false
        tag.enumerateMatches(in: html, range: NSRange(location: 0, length: ns.length)) { m, _, stop in
            guard let m else { return }
            let t = ns.substring(with: m.range)
            let value = first(bgcolor, in: t).map { legacy($0[1]) } ?? first(styleAttr, in: t).flatMap { first(background, in: $0[2]) }?[1]
            guard let c = value.flatMap({ first(colour, in: $0) }).flatMap({ parse($0[0]) }), c.a > 0.5 else { return }
            dark = c.light < 0.3
            stop.pointee = true
        }
        return dark
    }

    /// bgcolor="ffffff" is allowed without its #.
    private static func legacy(_ v: String) -> String {
        let t = v.trimmingCharacters(in: .whitespaces)
        return t.count == 6 && t.allSatisfy(\.isHexDigit) ? "#\(t)" : t
    }

    private static func parse(_ s: String) -> RGBA? {
        let v = s.lowercased()
        if v.hasPrefix("url(") { return nil }
        if v.hasPrefix("#") {
            var h = String(v.dropFirst())
            if h.count <= 4 { h = h.map { "\($0)\($0)" }.joined() }
            guard let n = Int(h.prefix(6), radix: 16) else { return nil }
            return RGBA(n, h.count == 8 ? Double(Int(h.suffix(2), radix: 16) ?? 255) / 255 : 1)
        }
        if v.hasPrefix("rgb"), let open = v.firstIndex(of: "(") {
            var n: [Double] = []
            for (i, p) in v[v.index(after: open)...].dropLast().split(whereSeparator: { ", /".contains($0) }).enumerated() {
                let percent = p.hasSuffix("%")
                guard let d = Double(percent ? p.dropLast() : p) else { return nil }
                n.append(min(max(percent ? d / 100 : i < 3 ? d / 255 : d, 0), 1))
            }
            return n.count < 3 ? nil : RGBA(r: n[0], g: n[1], b: n[2], a: n.count > 3 ? n[3] : 1)
        }
        return named[v.replacingOccurrences(of: "grey", with: "gray")].map { RGBA($0) }
    }

    private static func css(_ c: RGBA, _ surface: Int, _ text: Int) -> String {
        // Moving all three channels by the same amount turns the brightness over and keeps the hue
        let shift = 1 - 2 * c.light
        func channel(_ v: Double, _ bits: Int) -> Int {
            let lo = Double(surface >> bits & 255), hi = Double(text >> bits & 255)
            return Int((lo + (hi - lo) * min(max(v + shift, 0), 1)).rounded())
        }
        let (r, g, b) = (channel(c.r, 16), channel(c.g, 8), channel(c.b, 0))
        return c.a < 1 ? "rgba(\(r),\(g),\(b),\((c.a * 100).rounded() / 100))" : "rgb(\(r),\(g),\(b))"
    }

    // MARK: Matching

    private static func groups(_ m: NSTextCheckingResult, _ ns: NSString) -> [String] {
        (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    private static func first(_ re: NSRegularExpression, in s: String) -> [String]? {
        let ns = s as NSString
        return re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)).map { groups($0, ns) }
    }

    private static func replace(_ re: NSRegularExpression, in s: String, _ with: ([String]) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at)) + with(groups(m, ns))
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
}
