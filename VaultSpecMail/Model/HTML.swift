import Foundation

/// A message's HTML, read without a browser: made into plain text for the list and the reader, or cleaned for the
/// locked-down viewer. Only formatting tags and attributes are kept (no scripts, forms, frames, objects or event
/// handlers) and links keep only http, https and mailto: the same allowlist as Android's (Jsoup's relaxed one plus
/// mail's own tags). The viewer also runs without JavaScript and, until allowed, without loading anything.
nonisolated enum HTML {
    // MARK: Tokens

    enum Token: Equatable {
        case text(String)
        case start(name: String, attrs: [(String, String)], selfClosing: Bool)
        case end(String)
        /// The contents of <style> (kept) or other raw-text elements (dropped).
        case raw(name: String, content: String)

        static func == (a: Token, b: Token) -> Bool {
            switch (a, b) {
            case (.text(let x), .text(let y)): x == y
            case (.end(let x), .end(let y)): x == y
            case (.raw(let n1, let c1), .raw(let n2, let c2)): n1 == n2 && c1 == c2
            case (.start(let n1, let a1, let s1), .start(let n2, let a2, let s2)):
                n1 == n2 && s1 == s2 && a1.map(\.0) == a2.map(\.0) && a1.map(\.1) == a2.map(\.1)
            default: false
            }
        }
    }

    /// Elements whose contents are raw text, not markup.
    private static let rawText: Set<String> = ["script", "style", "title", "textarea", "xmp", "iframe", "noembed", "noframes", "noscript", "template"]

    static func tokens(_ html: String) -> [Token] {
        let s = Array(html.unicodeScalars)
        var out: [Token] = []
        var text = String.UnicodeScalarView()
        var i = 0

        func flush() { if !text.isEmpty { out.append(.text(String(text))); text = String.UnicodeScalarView() } }
        func isLetter(_ c: Unicode.Scalar) -> Bool { (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") }
        func isSpace(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\u{0C}" }
        func find(_ needle: String, from: Int) -> Int? {
            let n = Array(needle.unicodeScalars)
            var j = from
            while j + n.count <= s.count {
                var k = 0
                while k < n.count, s[j + k] == n[k] { k += 1 }
                if k == n.count { return j }
                j += 1
            }
            return nil
        }
        func findCaseless(_ needle: String, from: Int) -> Int? {
            let n = needle.lowercased().unicodeScalars.map(\.value)
            func lower(_ c: Unicode.Scalar) -> UInt32 { c.value >= 65 && c.value <= 90 ? c.value + 32 : c.value }
            var j = from
            while j + n.count <= s.count {
                var k = 0
                while k < n.count, lower(s[j + k]) == n[k] { k += 1 }
                if k == n.count { return j }
                j += 1
            }
            return nil
        }

        while i < s.count {
            let c = s[i]
            guard c == "<", i + 1 < s.count else { text.append(c); i += 1; continue }
            let next = s[i + 1]
            if next == "!" {
                flush()
                if i + 3 < s.count, s[i + 2] == "-", s[i + 3] == "-" {
                    i = (find("-->", from: i + 4).map { $0 + 3 }) ?? s.count
                } else {
                    i = (find(">", from: i + 2).map { $0 + 1 }) ?? s.count
                }
                continue
            }
            if next == "?" {
                flush()
                i = (find(">", from: i + 2).map { $0 + 1 }) ?? s.count
                continue
            }
            let closing = next == "/"
            let nameStart = closing ? i + 2 : i + 1
            guard nameStart < s.count, isLetter(s[nameStart]) else { text.append(c); i += 1; continue }
            flush()
            var j = nameStart
            while j < s.count, !isSpace(s[j]), s[j] != "/", s[j] != ">" { j += 1 }
            let name = String(String.UnicodeScalarView(s[nameStart..<j])).lowercased()
            // Attributes, up to the closing >
            var attrs: [(String, String)] = []
            var selfClosing = false
            while j < s.count, s[j] != ">" {
                if isSpace(s[j]) { j += 1; continue }
                if s[j] == "/" { selfClosing = true; j += 1; continue }
                selfClosing = false
                let a = j
                while j < s.count, !isSpace(s[j]), s[j] != "=", s[j] != ">", !(s[j] == "/" && j + 1 < s.count && s[j + 1] == ">") { j += 1 }
                let key = String(String.UnicodeScalarView(s[a..<j])).lowercased()
                while j < s.count, isSpace(s[j]) { j += 1 }
                var value = ""
                if j < s.count, s[j] == "=" {
                    j += 1
                    while j < s.count, isSpace(s[j]) { j += 1 }
                    if j < s.count, s[j] == "\"" || s[j] == "'" {
                        let q = s[j]
                        let v = j + 1
                        j = v
                        while j < s.count, s[j] != q { j += 1 }
                        value = String(String.UnicodeScalarView(s[v..<min(j, s.count)]))
                        j += 1
                    } else {
                        let v = j
                        while j < s.count, !isSpace(s[j]), s[j] != ">" { j += 1 }
                        value = String(String.UnicodeScalarView(s[v..<j]))
                    }
                }
                if !key.isEmpty, !attrs.contains(where: { $0.0 == key }) { attrs.append((key, decodeEntities(value))) }
            }
            i = min(j + 1, s.count)
            if closing { out.append(.end(name)); continue }
            out.append(.start(name: name, attrs: attrs, selfClosing: selfClosing))
            if rawText.contains(name), !selfClosing {
                let end = findCaseless("</\(name)", from: i) ?? s.count
                out.append(.raw(name: name, content: String(String.UnicodeScalarView(s[i..<end]))))
                out.append(.end(name))
                i = end < s.count ? ((find(">", from: end).map { $0 + 1 }) ?? s.count) : s.count
            }
        }
        flush()
        return out
    }

    // MARK: Entities

    private static let named: [String: String] = [
        "nbsp": "\u{00a0}", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "copy": "©", "reg": "®",
        "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "bull": "•", "middot": "·", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "rupee": "₹", "times": "×",
        "zwnj": "\u{200c}", "zwj": "\u{200d}", "shy": "\u{00ad}", "laquo": "«", "raquo": "»", "deg": "°", "rarr": "→",
        "larr": "←", "thinsp": "\u{2009}", "ensp": "\u{2002}", "emsp": "\u{2003}", "sect": "§", "para": "¶",
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var rest = s[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(12).firstIndex(of: ";") {
                let name = String(after[..<semi])
                var value: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if name.hasPrefix("#") {
                    value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
                } else {
                    value = named[name] ?? named[name.lowercased()]
                }
                if let value { out += value; rest = after[after.index(after: semi)...]; continue }
            }
            out += "&"
            rest = after
        }
        return out + rest
    }

    static func escape(_ s: String, attribute: Bool = false) -> String {
        var out = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        if attribute { out = out.replacingOccurrences(of: "\"", with: "&quot;") }
        return out
    }

    // MARK: Text

    private static let blocks: Set<String> = ["p", "div", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6", "table", "blockquote", "ul", "ol"]

    /// HTML to plain text: blocks become paragraphs, <br> a line break; head, styles and scripts go.
    static func text(_ html: String) -> String {
        var out = ""
        var inHead = false
        for t in tokens(html) {
            switch t {
            case .text(let s): if !inHead { out += decodeEntities(s) }
            case .start(let name, _, _):
                if name == "head" { inHead = true }
                else if name == "body" { inHead = false }
                else if name == "br" { out += "\n" }
                else if name == "p" || name == "li" { out += "\n\n" }
            case .end(let name):
                if name == "head" { inHead = false }
                else if blocks.contains(name) { out += "\n\n" }
            case .raw: break
            }
        }
        return out.replacingOccurrences(of: "\u{00a0}", with: " ")
    }

    // MARK: Cleaning

    private static let allowedTags: Set<String> = [
        "a", "b", "blockquote", "br", "caption", "cite", "code", "col", "colgroup", "dd", "div", "dl", "dt", "em",
        "h1", "h2", "h3", "h4", "h5", "h6", "i", "img", "li", "ol", "p", "pre", "q", "small", "span", "strike", "strong",
        "sub", "sup", "table", "tbody", "td", "tfoot", "th", "thead", "tr", "u", "ul", "style", "center", "font", "hr",
    ]
    private static let void: Set<String> = ["br", "hr", "img", "col"]
    private static let allAttributes: Set<String> = ["style", "class", "align", "valign", "width", "height", "bgcolor", "color", "dir",
                                                     "border", "cellpadding", "cellspacing"]
    private static let tagAttributes: [String: Set<String>] = [
        "a": ["href", "title"], "blockquote": ["cite"], "col": ["span", "width"], "colgroup": ["span", "width"],
        "img": ["align", "alt", "height", "src", "title", "width"], "ol": ["start", "type"], "q": ["cite"],
        "table": ["summary", "width"], "td": ["abbr", "axis", "colspan", "rowspan", "width"],
        "th": ["abbr", "axis", "colspan", "rowspan", "scope", "width"], "ul": ["type"], "font": ["face", "size"],
    ]
    private static let protocols: [String: [String: Set<String>]] = [
        "a": ["href": ["http", "https", "mailto", "ftp"]], "blockquote": ["cite": ["http", "https"]], "q": ["cite": ["http", "https"]],
        "img": ["src": ["http", "https", "data", "cid"]],
    ]

    /// Whether a URL uses one of the allowed schemes. Relative links have none and go, as with Jsoup.
    private static func allowedURL(_ value: String, _ schemes: Set<String>) -> Bool {
        let compact = value.unicodeScalars.filter { $0.value > 32 && $0.value != 127 }
        let lower = String(String.UnicodeScalarView(compact)).lowercased()
        guard let colon = lower.firstIndex(of: ":") else { return false }
        return schemes.contains(String(lower[..<colon]))
    }

    /// HTML made safe to show (see the type's note). Styles in <head> are kept by moving them into the body.
    static func clean(_ html: String) -> String {
        let list = tokens(html)
        var headStyles = ""
        var body = ""
        var stack: [String] = []
        var inHead = false
        var skipping: String?

        for t in list {
            if let s = skipping {
                if case .end(let name) = t, name == s { skipping = nil }
                continue
            }
            switch t {
            case .text(let s):
                guard !inHead else { continue }
                let plain = decodeEntities(s)
                // Addresses written out in the text become links, as in a plain message
                body += stack.contains("a") ? escape(plain) : Links.find(plain).map { span in
                    span.url.map { "<a href=\"\(escape($0, attribute: true))\">\(escape(span.text))</a>" } ?? escape(span.text)
                }.joined()
            case .raw(let name, let content):
                guard name == "style" else { continue }
                // Can't end the element early: it was cut at its own end tag
                let css = "<style>\(content.replacingOccurrences(of: "<", with: "\\3c "))</style>"
                if inHead { headStyles += css } else { body += css }
            case .start(let name, let attrs, let selfClosing):
                if name == "head" { inHead = true; continue }
                if name == "body" { inHead = false; continue }
                if rawText.contains(name) {
                    if name != "style", !selfClosing { skipping = name }
                    continue
                }
                guard !inHead, allowedTags.contains(name) else { continue }
                var kept = ""
                for (key, value) in attrs {
                    guard allAttributes.contains(key) || tagAttributes[name]?.contains(key) == true else { continue }
                    if let schemes = protocols[name]?[key], !allowedURL(value, schemes) { continue }
                    kept += " \(key)=\"\(escape(value, attribute: true))\""
                }
                body += "<\(name)\(kept)>"
                if !void.contains(name), !selfClosing { stack.append(name) }
            case .end(let name):
                if name == "head" { inHead = false; continue }
                guard !inHead, allowedTags.contains(name), !void.contains(name), let at = stack.lastIndex(of: name) else { continue }
                for open in stack[at...].reversed() { body += "</\(open)>" }
                stack.removeSubrange(at...)
            }
        }
        for open in stack.reversed() { body += "</\(open)>" }
        return headStyles + body
    }

    // MARK: Look

    nonisolated(unsafe) private static let designedPattern = try! Regex(
        #"<table|<img|\sbgcolor\s*=|\sbackground\s*=|background(-color|-image)?\s*:|<font[^>]*\scolor\s*=|style\s*=\s*["'][^"']*(^|[;\s"'])color\s*:"#
    ).ignoresCase()

    /// Mail its sender laid out (tables, colours, images) is drawn for a light page, so it gets its own card: light, or
    /// recoloured (DarkMail) in dark mode. A plain note, like most mail people write, has none of that and reads in the
    /// reader's own colours instead.
    static func isDesigned(_ html: String) -> Bool { html.contains(designedPattern) }

    nonisolated(unsafe) private static let remotePattern = try! Regex(#"(src|background)\s*=\s*["']?\s*https?:|url\(\s*["']?\s*https?:"#).ignoresCase()

    /// Whether showing it all would load something from the network (images, backgrounds).
    static func hasRemote(_ html: String) -> Bool { html.contains(remotePattern) }
}
