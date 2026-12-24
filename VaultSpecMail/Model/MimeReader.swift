import Foundation

/// Reads a decrypted message on the device, the same way the web's live/mime.ts and Android's MimeReader do: the
/// plain text (or the HTML made into text, with nothing in it run or loaded), split into paragraphs, the cleaned HTML
/// for the locked-down viewer, and the attached files. Nothing here touches the network.
nonisolated enum MimeReader {
    struct File: Sendable, Equatable {
        var name: String
        var type: String
        var data: Data
    }

    struct Read: Sendable {
        var body: [String]
        var files: [File]
        /// Cleaned (see `HTML.clean`); nil when the message has no HTML part.
        var html: String?
    }

    static func read(_ raw: Data) -> Read {
        var text: String?
        var html: String?
        var files: [File] = []

        func walk(_ part: Part, depth: Int) {
            let type = part.contentType
            if type.value.hasPrefix("multipart/"), depth < 20 {
                if let boundary = type.params["boundary"], !boundary.isEmpty {
                    for child in Part.split(part.body, boundary: boundary) { walk(child, depth: depth + 1) }
                }
                return
            }
            let disposition = part.disposition
            let name = disposition.params["filename"] ?? type.params["name"]
            let isText = type.value == "text/plain" || type.value == "text/html"
            if isText, disposition.value != "attachment", name == nil {
                let content = part.text
                if type.value == "text/plain" { if text == nil { text = content } } else if html == nil { html = content }
                return
            }
            // As postal-mime: everything else is a file, except parts shown inside the message (inline images)
            if disposition.value == "inline", !isText { return }
            let fileName = name.map(Header.decodeWords) ?? (type.value == "message/rfc822" ? "message.eml" : "Attachment")
            files.append(File(name: fileName, type: type.value.isEmpty ? "application/octet-stream" : type.value, data: part.decoded))
        }
        walk(Part(raw), depth: 0)

        let plain = text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? html.map(HTML.text) ?? ""
        let body = paragraphs(plain)
        return Read(body: body.isEmpty ? ["(This message has no text.)"] : body, files: files, html: html.map(HTML.clean))
    }

    /// Text split at blank lines, runs of spaces made one.
    static func paragraphs(_ text: String) -> [String] {
        let unix = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return unix.split(separator: try! Regex(#"\n[ \t\u{00a0}]*\n"#)).map { para in
            para.replacing(try! Regex(#"[ \t]+"#), with: " ").split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// The same sizes the web shows.
    static func size(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1024 * 1024 { return "\(Int((Double(n) / 1024).rounded())) KB" }
        return String(format: "%.1f MB", locale: Locale(identifier: "en_GB"), Double(n) / 1024 / 1024)
    }

    // MARK: Parts

    /// One MIME part: its headers (names lowercased, folded lines joined) and its raw body bytes.
    struct Part {
        var headers: [(name: String, value: String)]
        var body: Data

        init(_ raw: Data) {
            let bytes = [UInt8](raw)
            // The headers end at the first empty line (CRLF CRLF, or LF LF from tools that write bare newlines)
            var split = bytes.count, skip = 0
            var i = 0
            if bytes.starts(with: [13, 10]) { split = 0; skip = 2 } else if bytes.first == 10 { split = 0; skip = 1 }
            while split == bytes.count, i + 1 < bytes.count {
                if bytes[i] == 10 {
                    if bytes[i + 1] == 10 { split = i; skip = 2 }
                    else if bytes[i + 1] == 13, i + 2 < bytes.count, bytes[i + 2] == 10 { split = i; skip = 3 }
                }
                i += 1
            }
            let head = Header.string(Data(bytes[0..<split]))
            body = split + skip <= bytes.count ? Data(bytes[(split + skip)...]) : Data()
            var list: [(String, String)] = []
            let lines = head.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            for line in lines.split(separator: "\n", omittingEmptySubsequences: false) {
                if let first = line.first, first == " " || first == "\t", !list.isEmpty {
                    list[list.count - 1].1 += " " + line.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if let colon = line.firstIndex(of: ":") {
                    list.append((line[..<colon].trimmingCharacters(in: .whitespaces).lowercased(),
                                 line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            }
            headers = list
        }

        func header(_ name: String) -> String? { headers.first { $0.name == name }?.value }

        var contentType: Header.Value {
            let v = Header.Value(header("content-type") ?? "text/plain")
            return v.value.contains("/") ? v : Header.Value("text/plain")
        }

        var disposition: Header.Value { Header.Value(header("content-disposition") ?? "") }

        /// The body with its transfer encoding undone.
        var decoded: Data {
            switch (header("content-transfer-encoding") ?? "").lowercased() {
            case "base64": Data(base64Encoded: Header.string(body).filter { !$0.isWhitespace }, options: .ignoreUnknownCharacters) ?? Data()
            case "quoted-printable": Header.quotedPrintable(body)
            default: body
            }
        }

        /// A text part in its own charset.
        var text: String { Header.decode(decoded, charset: contentType.params["charset"]) }

        /// The parts of a multipart body, without the preamble and epilogue.
        static func split(_ body: Data, boundary: String) -> [Part] {
            let delimiter = [UInt8](("--" + boundary).utf8)
            let bytes = [UInt8](body)
            var parts: [Part] = []
            var start: Int?
            var lineStart = 0
            while lineStart < bytes.count {
                var end = lineStart
                while end < bytes.count, bytes[end] != 10 { end += 1 }
                let line = bytes[lineStart..<end]
                if line.starts(with: delimiter) {
                    let rest = line.dropFirst(delimiter.count)
                    let closing = rest.starts(with: [45, 45])
                    let tail = closing ? rest.dropFirst(2) : rest
                    if tail.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 13 }) {
                        if let s = start {
                            // The line break before a delimiter belongs to the delimiter
                            var e = lineStart
                            if e > s, bytes[e - 1] == 10 { e -= 1 }
                            if e > s, bytes[e - 1] == 13 { e -= 1 }
                            parts.append(Part(Data(bytes[s..<max(s, e)])))
                        }
                        if closing { return parts }
                        start = min(end + 1, bytes.count)
                    }
                }
                lineStart = end + 1
            }
            if let s = start, s < bytes.count { parts.append(Part(Data(bytes[s...]))) }
            return parts
        }
    }
}

/// Header values: parameters (with RFC 2231 continuations), RFC 2047 encoded words and charsets.
nonisolated enum Header {
    struct Value {
        var value: String
        var params: [String: String]

        init(_ raw: String) {
            var pieces: [String] = []
            var current = "", quoted = false, escaped = false
            for c in raw {
                if escaped { current.append(c); escaped = false; continue }
                if quoted, c == "\\" { escaped = true; continue }
                if c == "\"" { quoted.toggle(); continue }
                if c == ";", !quoted { pieces.append(current); current = ""; continue }
                current.append(c)
            }
            pieces.append(current)
            value = pieces[0].trimmingCharacters(in: .whitespaces).lowercased()
            var plain: [String: String] = [:]
            var extended: [String: [(Int, String, Bool)]] = [:]
            for piece in pieces.dropFirst() {
                guard let eq = piece.firstIndex(of: "=") else { continue }
                let key = piece[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                let val = piece[piece.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                // name*=utf-8''a%20b, name*0=..., name*1*=...
                if let star = key.firstIndex(of: "*") {
                    let base = String(key[..<star])
                    let rest = key[key.index(after: star)...]
                    let encoded = rest.hasSuffix("*") || rest.isEmpty
                    let index = Int(rest.trimmingCharacters(in: CharacterSet(charactersIn: "*"))) ?? 0
                    extended[base, default: []].append((index, val, encoded))
                } else {
                    plain[key] = val
                }
            }
            for (key, chunks) in extended {
                var charset: String?
                var bytes = Data()
                for (n, (_, val, encoded)) in chunks.sorted(by: { $0.0 < $1.0 }).enumerated() {
                    var v = val
                    if encoded, n == 0, let first = v.firstIndex(of: "'"), let second = v[v.index(after: first)...].firstIndex(of: "'") {
                        charset = String(v[..<first])
                        v = String(v[v.index(after: second)...])
                    }
                    bytes += encoded ? Header.percentDecoded(v) : Data(v.utf8)
                }
                plain[key] = Header.decode(bytes, charset: charset)
            }
            params = plain
        }
    }

    /// Bytes as a string, byte for byte when they aren't UTF-8 (header lines may be raw Latin-1).
    static func string(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func decode(_ data: Data, charset: String?) -> String {
        if let charset {
            let name = charset.trimmingCharacters(in: .whitespaces).lowercased()
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let s = String(data: data, encoding: encoding) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    static func percentDecoded(_ s: String) -> Data {
        var out = Data()
        var bytes = Array(s.utf8)[...]
        while let b = bytes.first {
            if b == 37, bytes.count >= 3, let v = UInt8(String(decoding: bytes.dropFirst().prefix(2), as: UTF8.self), radix: 16) {
                out.append(v); bytes = bytes.dropFirst(3)
            } else {
                out.append(b); bytes = bytes.dropFirst()
            }
        }
        return out
    }

    static func quotedPrintable(_ data: Data, underscores: Bool = false) -> Data {
        let bytes = [UInt8](data)
        var out = Data(capacity: bytes.count)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: b - 48
            case 65...70: b - 55
            case 97...102: b - 87
            default: nil
            }
        }
        while i < bytes.count {
            let b = bytes[i]
            if b == 61 {
                // A soft line break: =, maybe trailing spaces, then the line ending
                var j = i + 1
                while j < bytes.count, bytes[j] == 32 || bytes[j] == 9 { j += 1 }
                if j < bytes.count, bytes[j] == 13 || bytes[j] == 10 {
                    i = j + (bytes[j] == 13 && j + 1 < bytes.count && bytes[j + 1] == 10 ? 2 : 1)
                    continue
                }
                if j >= bytes.count { i = j; continue }
                if i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                    out.append(h << 4 | l); i += 3; continue
                }
                out.append(b); i += 1
            } else if underscores, b == 95 {
                out.append(32); i += 1
            } else {
                out.append(b); i += 1
            }
        }
        return out
    }

    nonisolated(unsafe) private static let word = try! Regex(#"=\?([^?\s]+)\?([bBqQ])\?([^?\s]*)\?="#)
    nonisolated(unsafe) private static let gap = try! Regex(#"(=\?[^?\s]+\?[bBqQ]\?[^?\s]*\?=)\s+(?==\?)"#)

    /// RFC 2047: "=?UTF-8?B?...?=" words made text; the space between two encoded words goes.
    static func decodeWords(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        let joined = s.replacing(gap) { m in String(s[m.range].prefix { !$0.isWhitespace }) }
        return joined.replacing(word) { m -> String in
            let parts = joined[m.range].dropFirst(2).dropLast(2).split(separator: "?", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return String(joined[m.range]) }
            let charset = parts[0].split(separator: "*").first.map(String.init)
            let data: Data? = parts[1].lowercased() == "b"
                ? Data(base64Encoded: String(parts[2]) + String(repeating: "=", count: (4 - parts[2].count % 4) % 4))
                : quotedPrintable(Data(parts[2].utf8), underscores: true)
            guard let data else { return String(joined[m.range]) }
            return decode(data, charset: charset)
        }
    }
}
