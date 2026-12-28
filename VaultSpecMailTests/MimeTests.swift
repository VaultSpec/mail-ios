import Foundation
import Testing
@testable import VaultSpecMail

/// The MIME reader and HTML clean-up give the answers Android's MimeReaderTest and HtmlLookTest expect.
@MainActor
struct MimeTests {
    private func crlf(_ s: String) -> Data { Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }

    @Test func readsTextHtmlAndFiles() throws {
        let r = MimeReader.read(crlf("""
            From: Asha <asha@example.com>
            To: me@vaultspecmail.com
            Subject: Trip
            MIME-Version: 1.0
            Content-Type: multipart/mixed; boundary="outer"

            --outer
            Content-Type: multipart/alternative; boundary="alt"

            --alt
            Content-Type: text/plain; charset=utf-8

            Hello there,
            here is the plan.

            See you   soon.
            --alt
            Content-Type: text/html; charset=utf-8

            <p>Hello there,</p><script>alert(1)</script><p onclick="x()">See you <a href="javascript:evil()">soon</a> <a href="https://example.com">site</a></p>
            --alt--
            --outer
            Content-Type: application/pdf; name="ticket.pdf"
            Content-Disposition: attachment; filename="ticket.pdf"
            Content-Transfer-Encoding: base64

            JVBERi0xLjQK
            --outer--
            """))
        #expect(r.body.map { $0.replacingOccurrences(of: "\n", with: " ") } == ["Hello there, here is the plan.", "See you soon."])
        #expect(r.files.count == 1)
        #expect(r.files.first?.name == "ticket.pdf")
        #expect(r.files.first?.type == "application/pdf")
        #expect(r.files.first.map { String(decoding: $0.data, as: UTF8.self) } == "%PDF-1.4\n")
        let html = try #require(r.html)
        #expect(!html.lowercased().contains("script"))
        #expect(!html.lowercased().contains("onclick"))
        #expect(!html.lowercased().contains("javascript:"))
        #expect(html.contains("https://example.com"))
    }

    @Test func htmlOnlyBecomesParagraphs() throws {
        let r = MimeReader.read(crlf("""
            From: shop@example.com
            Subject: Order
            MIME-Version: 1.0
            Content-Type: text/html; charset=utf-8

            <html><head><style>p{color:red}</style><title>x</title></head><body><div>Order 42 shipped</div><p>Thanks<br>Team</p></body></html>
            """))
        #expect(r.body == ["Order 42 shipped", "Thanks\nTeam"])
        #expect(try #require(r.html).contains("color:red"), "head styles kept for the viewer")
        #expect(r.files.isEmpty)
    }

    @Test func emptyMessageSaysSo() {
        let r = MimeReader.read(crlf("From: a@example.com\nSubject: Empty\nContent-Type: text/plain\n\n"))
        #expect(r.body == ["(This message has no text.)"])
    }

    /// What Android and the web build when sending reads back the same here: encoded words, base64 text and files.
    @Test func readsWhatTheAppsSend() throws {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "mime-vector", withExtension: "json"))
        let v = try JSON.parse(Data(contentsOf: url))
        let withFile = try #require(v["withFile"]?.string)
        let r = MimeReader.read(Data(withFile.utf8))
        #expect(r.body == ["Hi Ravi,", "Tickets attached.\nSee you soon."])
        #expect(r.files.map(\.name) == ["tickét.pdf", "a_b.txt"])
        #expect(r.files[0].data == Data((0..<100).map { UInt8($0) }))
        #expect(r.files[1].data == Data("hello".utf8))
        let plainText = try #require(v["plain"]?.string)
        let plain = MimeReader.read(Data(plainText.utf8))
        #expect(plain.files.isEmpty)
        #expect(!plain.body.isEmpty)
    }

    @Test func charsetsAndQuotedPrintable() {
        let r = MimeReader.read(crlf("""
            Subject: =?ISO-8859-1?Q?Caf=E9_ouvert?=
            Content-Type: text/plain; charset=iso-8859-1
            Content-Transfer-Encoding: quoted-printable

            Le caf=E9 est ouvert, avec une tr=
            =E8s longue ligne.
            """))
        #expect(r.body == ["Le café est ouvert, avec une très longue ligne."])
        #expect(Header.decodeWords("=?ISO-8859-1?Q?Caf=E9_ouvert?=") == "Café ouvert")
        #expect(Header.decodeWords("=?UTF-8?B?VHJpcCBwbGFucw==?= =?UTF-8?B?IOKAlCBHb2E=?=") == "Trip plans — Goa")
        #expect(Header.decodeWords("plain words") == "plain words")
    }

    @Test func longFileNamesInPieces() {
        let v = Header.Value(#"attachment; filename*0*=utf-8''r%C3%A9sum%C3%A9; filename*1=".pdf""#)
        #expect(v.value == "attachment")
        #expect(v.params["filename"] == "résumé.pdf")
    }

    @Test func inlineImagesArentFiles() {
        let r = MimeReader.read(crlf("""
            Content-Type: multipart/related; boundary=b

            --b
            Content-Type: text/html

            <p>Logo <img src="cid:logo"></p>
            --b
            Content-Type: image/png
            Content-Disposition: inline
            Content-ID: <logo>
            Content-Transfer-Encoding: base64

            iVBORw0KGgo=
            --b--
            """))
        #expect(r.files.isEmpty)
        #expect(r.body == ["Logo"])
    }

    @Test func sizesMatchTheWeb() {
        #expect(MimeReader.size(900) == "900 B")
        #expect(MimeReader.size(2048) == "2 KB")
        #expect(MimeReader.size(1_572_864) == "1.5 MB")
    }

    // MARK: HTML

    @Test func plainNotesUseTheReadersColours() {
        #expect(!HTML.isDesigned(#"<div dir="ltr">Test</div>"#))
        #expect(!HTML.isDesigned(#"<div dir="ltr">Hi,<br><b>See you</b> at 5. <a href="https://example.com">Map</a></div>"#))
        #expect(!HTML.isDesigned("<p>The background check came back fine, and the colour is blue.</p>"))
    }

    @Test func laidOutMailKeepsItsPage() {
        #expect(HTML.isDesigned(#"<table width="600"><tr><td>Your receipt</td></tr></table>"#))
        #expect(HTML.isDesigned(#"<div style="background-color:#000">Sale</div>"#))
        #expect(HTML.isDesigned(#"<p style="font-size:14px; color:#333">Newsletter</p>"#))
        #expect(HTML.isDesigned(#"<img src="data:image/png;base64,AAAA">"#))
        #expect(HTML.isDesigned(##"<body bgcolor="#ffffff">Hello</body>"##))
        #expect(HTML.isDesigned(#"<font color="red">Hello</font>"#))
    }

    @Test func cleaningKeepsFormattingOnly() {
        let dirty = """
            <html><head><meta http-equiv="refresh" content="0;url=https://evil.example"><style>.a{color:blue}</style></head>
            <body onload="x()"><form action="https://evil.example"><input name="p"></form>
            <iframe src="https://evil.example">inside</iframe><object data="x"></object>
            <a href=" JaVaScRiPt:alert(1)">bad</a><a href="#top">anchor</a><a href="mailto:a@b.c">mail</a>
            <img src="https://t.example/p.gif" onerror="x()" width="1"><img src="data:image/png;base64,AA">
            <svg><script>alert(1)</script></svg><table cellpadding="2"><tr><td colspan="2">cell</td></tr></table>
            <p>Fish &amp; chips &lt;3 <b>bold</p></body></html>
            """
        let clean = HTML.clean(dirty)
        for bad in ["<meta", "refresh", "onload", "<form", "<input", "<iframe", "inside", "<object", "javascript", "#top",
                    "onerror", "<svg", "<script", "alert"] {
            #expect(!clean.lowercased().contains(bad), "\(bad) should go")
        }
        for good in [".a{color:blue}", "mailto:a@b.c", #"src="https://t.example/p.gif""#, #"width="1""#, "data:image/png",
                     #"cellpadding="2""#, #"colspan="2""#, "Fish &amp; chips &lt;3", "<b>bold</b></p>"] {
            #expect(clean.contains(good), "\(good) should stay")
        }
        #expect(HTML.hasRemote(clean))
        #expect(!HTML.hasRemote(#"<img src="data:image/png;base64,AA">"#))
    }

    @Test func addressesInTextAreLinks() {
        #expect(Links.find("Portal: https://d-1.awsapps.com/start/ or www.example.com, or write to help@example.com.") == [
            .init(text: "Portal: "), .init(text: "https://d-1.awsapps.com/start/", url: "https://d-1.awsapps.com/start/"),
            .init(text: " or "), .init(text: "www.example.com", url: "https://www.example.com"),
            .init(text: ", or write to "), .init(text: "help@example.com", url: "mailto:help@example.com"), .init(text: "."),
        ])
        #expect(Links.find("(see https://example.com/a_(b)).").map(\.url) == [nil, "https://example.com/a_(b)", nil])
        #expect(Links.find("No links, javascript:alert(1), http://").allSatisfy { $0.url == nil })
        #expect(HTML.clean("<p>See https://example.com/?a=1&amp;b=2 now</p>") ==
            #"<p>See <a href="https://example.com/?a=1&amp;b=2">https://example.com/?a=1&amp;b=2</a> now</p>"#)
        #expect(HTML.clean(#"<a href="https://example.com/x"><b>https://example.com</b></a>"#) == #"<a href="https://example.com/x"><b>https://example.com</b></a>"#)
    }

    @Test func laidOutMailInDarkColours() {
        func dark(_ html: String) -> String? { DarkMail.recolour(html, surface: 0x152035, text: 0xEEF1F7) }
        // White becomes the card, black the text; a hue stays
        #expect(dark(##"<td bgcolor="#ffffff" style="color:#000;padding:4px">Hi #fff</td>"##) == #"<td bgcolor="rgb(21,32,53)" style="color:rgb(238,241,247);padding:4px">Hi #fff</td>"#)
        #expect(dark("<style>#fff a{color:black}@media (prefers-color-scheme: dark){a{color:red}}</style>")?.hasPrefix("<style>#fff a{color:rgb(238,241,247)}@media (x-color-scheme: dark)") == true)
        // Addresses and other properties are left alone
        let picture = #"<td style="background:url(https://example.com/a.png#fff);white-space:nowrap">color: red</td>"#
        #expect(dark(picture) == picture)
        // Already dark: shown as sent
        #expect(dark(##"<table bgcolor="#111111"><tr><td style="background:#fff">x</td></tr></table>"##) == nil)
    }

    @Test func styleCantEscapeItsElement() {
        let clean = HTML.clean("<style>p{}</STYLE ><script>alert(1)</script><p>x</p>")
        #expect(!clean.contains("alert"))
        #expect(HTML.clean("<style>a{content:'</style'}</style>").components(separatedBy: "</style>").count == 2)
    }

    @Test func entitiesInText() {
        #expect(HTML.decodeEntities("a&nbsp;b &amp; &#233; &#x20B9; &unknown; &") == "a\u{00a0}b & é ₹ &unknown; &")
        #expect(HTML.text("<p>One</p><p>Two&nbsp;three</p>") == "\n\nOne\n\n\n\nTwo three\n\n")
    }
}
