import Foundation
import Testing
@testable import VaultSpecMail

/// The phone builds the same bytes as the web (mime-vector.json comes from web/src/crypto/vsm.ts buildMime, and
/// Android checks the same file), and replies and forwards start the same way.
struct SendTests {
    private func vector() throws -> JSON {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "mime-vector", withExtension: "json"))
        return try JSON.parse(Data(contentsOf: url))
    }

    private func base(_ files: [VSM.OutFile] = []) -> VSM.Outgoing {
        VSM.Outgoing(
            from: VSM.Person(name: "Asha Rao", address: "asha@vaultspecmail.com"),
            to: [VSM.Person(name: "Ravi", address: "ravi@vaultspec.me"), VSM.Person(name: "", address: "friend@example.com")],
            cc: [VSM.Person(name: "Zoë \"Z\" Müller", address: "zoe@example.org")],
            subject: "Trip plans — Goa ✈", text: "Hi Ravi,\n\nTickets attached.\nSee you soon.",
            date: ISO8601DateFormatter().date(from: "2026-12-23T08:09:10Z")!,
            messageId: "<11111111-2222-3333-4444-555555555555@vaultspecmail.com>", inReplyTo: "<a@x>", references: ["<z@x>", "<a@x>"],
            attachments: files, boundary: "vsm-fixed")
    }

    @Test func plainMatchesTheWeb() throws {
        #expect(String(decoding: VSM.buildMime(base()), as: UTF8.self) == (try vector())["plain"]?.string)
    }

    @Test func attachmentsMatchTheWeb() throws {
        let files = [VSM.OutFile(name: "tickét.pdf", type: "application/pdf", data: Data((0..<100).map { UInt8($0) })),
                     VSM.OutFile(name: "a\"b.txt", type: "bad type", data: Data("hello".utf8))]
        #expect(String(decoding: VSM.buildMime(base(files)), as: UTF8.self) == (try vector())["withFile"]?.string)
    }

    @Test func readsBackWhatItBuilt() {
        let read = MimeReader.read(VSM.buildMime(base([VSM.OutFile(name: "notes.txt", type: "text/plain", data: Data("hello".utf8))])))
        #expect(read.body == ["Hi Ravi,", "Tickets attached.\nSee you soon."])
        #expect(read.files.map(\.name) == ["notes.txt"])
    }

    @Test func sealedCopyOpensWithTheRecipientsKey() throws {
        let keys = VSP.PrivateKeys.generate()
        let m = base()
        let raw = VSM.buildMime(m)
        let c = try VSM.sealCopy(raw, summary: VSM.outgoingSummary(m, raw: raw, deliveredTo: ["ravi@vaultspec.me"]),
                                 keys: [("11111111-1111-4111-8111-111111111111", try keys.publicKeys().xwing)], kind: "inbox")
        let key = try VSM.unwrapMessageKey(xwingSeed: keys.xwing, try #require(c.wrappedKeys.first), messageId: c.id)
        #expect(try VSM.decryptBody(key, try #require(Data(base64URL: c.body)), messageId: c.id) == raw)
        let s = try VSM.decryptSummary(key, c.summary, messageId: c.id)
        #expect(s.subject == "Trip plans — Goa ✈")
        #expect(s.date == "2026-12-23T08:09:10.000Z")
        #expect(s.deliveredTo == ["ravi@vaultspec.me"])
        #expect(c.state == nil)
        // The Mail API wants the key even when there's no state
        #expect(try JSON(encoding: c)["state"] == .null)
    }

    // Starting points

    private let me = "me@vaultspecmail.com"
    private var incoming: Message {
        Message(id: "1", from: Person(name: "Ravi", email: "ravi@vaultspec.me"),
                to: [Person(name: "Me", email: me), Person(name: "Asha", email: "asha@example.com")], cc: [Person(name: "Zoe", email: "zoe@example.org")],
                subject: "Plans", body: ["See you there."], date: .now, messageId: "<b@x>", references: ["<a@x>"])
    }

    @Test func replyGoesToTheSenderAndThreads() {
        let d = Drafts.reply(incoming, mine: [me], all: false)
        #expect(d.to.map(\.email) == ["ravi@vaultspec.me"])
        #expect(d.cc.isEmpty)
        #expect(d.subject == "Re: Plans")
        #expect(d.inReplyTo == "<b@x>")
        #expect(d.references == ["<a@x>", "<b@x>"])
        #expect(d.from == me)
    }

    @Test func replyAllKeepsEveryoneButYou() {
        let d = Drafts.reply(incoming, mine: [me], all: true)
        #expect(d.to.map(\.email) == ["ravi@vaultspec.me", "asha@example.com"])
        #expect(d.cc.map(\.email) == ["zoe@example.org"])
    }

    @Test func replyDoesNotStackRe() {
        var m = incoming
        m.subject = "RE: Plans"
        #expect(Drafts.reply(m, mine: [me], all: false).subject == "RE: Plans")
    }

    @Test func writingAgainFromSentGoesToTheSamePeople() {
        var m = incoming
        m.folder = .sent
        m.from = Person(name: "Me", email: me)
        m.to = [Person(name: "Ravi", email: "ravi@vaultspec.me")]
        let d = Drafts.reply(m, mine: [me], all: false)
        #expect(d.to.map(\.email) == ["ravi@vaultspec.me"])
        #expect(d.subject == "Plans")
        #expect(d.inReplyTo == nil)
    }

    @Test func forwardCarriesTheTextAndFiles() {
        let f = VSM.OutFile(name: "a.pdf", type: "application/pdf", data: Data([1, 2]))
        let d = Drafts.forward(incoming, files: [f], mine: [me])
        #expect(d.subject == "Fwd: Plans")
        #expect(d.to.isEmpty)
        #expect(d.text.contains("From: Ravi <ravi@vaultspec.me>"))
        #expect(d.text.hasSuffix("See you there."))
        #expect(d.files == [f])
    }

    @Test func sampleSendGoesToSentAndReplacesItsDraft() {
        let box = Mailbox(SampleMail.bundled())
        box.sampleDraft(Draft(id: "d1", to: [Person(email: "ravi@vaultspec.me")], subject: "Hi", text: "One\n\nTwo"))
        #expect(box.message("d1")?.folder == .drafts)
        box.sampleSend(Draft(id: "d1", to: [Person(email: "ravi@vaultspec.me")], subject: "Hi", text: "One\n\nTwo"))
        #expect(box.message("d1") == nil)
        let sent = box.messages(in: .folder(.sent)).first
        #expect(sent?.subject == "Hi")
        #expect(sent?.body == ["One", "Two"])
        #expect(sent?.e2e == true)
    }
}
