import Foundation

/// Web and email addresses written in plain text, found the same way as the web's live/rich.ts.
nonisolated enum Links {
    /// A piece of text; `url` when it's an address.
    struct Span: Equatable {
        let text: String
        var url: String?
    }

    private static let address = try! NSRegularExpression(
        pattern: #"(?:https?://|www\.)[^\s<>"]+|[\w.+-]+@[a-z\d-]+(?:\.[a-z\d-]+)*\.[a-z]{2,}"#, options: .caseInsensitive)

    static func find(_ text: String) -> [Span] {
        let ns = text as NSString
        var out: [Span] = []
        var at = 0
        for hit in address.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // Punctuation that ends the sentence isn't part of the address; a closing bracket is only if it was opened in it
            var s = ns.substring(with: hit.range)
            while let last = s.last, ".,;:!?'’”*]".contains(last) || (last == ")" && s.count(where: { $0 == ")" }) > s.count(where: { $0 == "(" })) { s.removeLast() }
            let lower = s.lowercased()
            let url: String
            if lower.hasPrefix("http"), let scheme = lower.range(of: "://") {
                guard scheme.upperBound < lower.endIndex else { continue }
                url = s
            } else if lower.hasPrefix("www.") { url = "https://\(s)" }
            else if s.contains("@") { url = "mailto:\(s)" }
            else { continue }
            if hit.range.location > at { out.append(Span(text: ns.substring(with: NSRange(location: at, length: hit.range.location - at)))) }
            out.append(Span(text: s, url: url))
            at = hit.range.location + (s as NSString).length
        }
        if at < ns.length { out.append(Span(text: ns.substring(from: at))) }
        return out
    }

    /// The text with its addresses as links, for a `Text`.
    static func attributed(_ text: String) -> AttributedString {
        find(text).reduce(into: AttributedString()) { out, span in
            var piece = AttributedString(span.text)
            if let url = span.url.flatMap({ URL(string: $0) }) {
                piece.link = url
                piece.underlineStyle = .single
            }
            out += piece
        }
    }
}
