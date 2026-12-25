import Foundation
import Testing
@testable import VaultSpecMail

/// A push's sealed row opens with the notification grant, sorts with your rules, and alerts only for chosen sections.
struct NotifyTests {
    private let keyId = "11111111-1111-4111-8111-111111111111"

    private func row(from: VSM.Person, subject: String, sentFrom: String? = nil, spam: String? = nil, key: VSP.PrivateKeys) throws -> JSON {
        var summary = VSM.Summary(from: from, subject: subject, preview: "Hello")
        summary.spam = VSM.Spam(score: nil, action: spam)
        let c = try VSM.sealCopy(Data("raw".utf8), summary: summary, keys: [(keyId, try key.publicKeys().xwing)], kind: "inbox")
        var o: [String: JSON] = ["id": .string(c.id), "kind": .string("inbox"), "wrappedKeys": try JSON(encoding: c.wrappedKeys),
                                 "summary": try JSON(encoding: c.summary)]
        if let sentFrom { o["sentFrom"] = .string(sentFrom) }
        return .object(o)
    }

    private func grant(_ key: VSP.PrivateKeys, rules: [Rule] = [], notify: [String] = ["primary"]) -> NotifyGrant {
        NotifyGrant(accountId: "a", keys: [keyId: key.xwing], sections: Sorter.defaultSections, rules: rules, notify: notify)
    }

    @Test func aPersonAlertsInPrimary() throws {
        let k = VSP.PrivateKeys.generate()
        let n = try #require(NewMailNotice.open(try row(from: VSM.Person(name: "Ravi", address: "ravi@example.com"), subject: "Dinner?", key: k), grant: grant(k)))
        #expect(n.title == "Ravi")
        #expect(n.body == "Dinner?")
        #expect(n.sectionId == "primary")
        #expect(!n.quiet)
    }

    @Test func aRuleSendsItToAQuietSection() throws {
        let k = VSP.PrivateKeys.generate()
        let rule = Rule(id: "r", kind: "domain", value: "example.com", sectionId: "work", source: "you", enabled: true)
        let n = try #require(NewMailNotice.open(try row(from: VSM.Person(name: "Ravi", address: "ravi@example.com"), subject: "Standup", key: k),
                                                grant: grant(k, rules: [rule])))
        #expect(n.sectionId == "work")
        #expect(n.quiet)
    }

    @Test func spamNeverAlerts() throws {
        let k = VSP.PrivateKeys.generate()
        let n = try #require(NewMailNotice.open(try row(from: VSM.Person(name: "Win", address: "win@example.com"), subject: "Prize", spam: "add header", key: k),
                                                grant: grant(k)))
        #expect(n.quiet)
    }

    @Test func theServerVouchesForVaultSpecSenders() throws {
        let k = VSP.PrivateKeys.generate()
        let n = try #require(NewMailNotice.open(try row(from: VSM.Person(name: "Bank", address: "bank@example.com"), subject: "Hi",
                                                        sentFrom: "asha@vaultspecmail.com", key: k), grant: grant(k)))
        #expect(n.title == "asha@vaultspecmail.com")
    }

    @Test func anotherAccountsMessageDoesNotOpen() throws {
        let mine = VSP.PrivateKeys.generate(), theirs = VSP.PrivateKeys.generate()
        #expect(NewMailNotice.open(try row(from: VSM.Person(name: "Ravi", address: "ravi@example.com"), subject: "Hi", key: theirs), grant: grant(mine)) == nil)
    }
}
