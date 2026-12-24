import Foundation
import Testing
@testable import VaultSpecMail

/// The on-device sorter gives the web's answers: spec/sorter-vectors.json is made by vaultspec-mail web/scripts/vectors.ts
/// from web/src/sorter.ts (the same file Mail for Android checks).
@MainActor
struct SorterTests {
    struct Vectors: Decodable {
        struct Mail: Decodable {
            let id: String
            let from: Person
            let subject: String
            let listUnsubscribe: Bool?
            let sectionOverride: String?
        }
        struct Case: Decodable {
            let set: String
            let message: String
            let sectionId: String
            let reason: String
            let ruleId: String?
            let override: String?
        }
        struct AddRule: Decodable {
            let before: [Rule]
            let add: Rule
            let after: [Rule]
        }
        let sections: [MailSection]
        let contacts: [String]
        let ruleSets: [String: [Rule]]
        let mail: [Mail]
        let cases: [Case]
        let addRule: AddRule
    }

    private func load() throws -> Vectors {
        let url = try #require(Bundle(for: Marker.self).url(forResource: "sorter-vectors", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    @Test func defaultSectionsMatchTheWeb() throws {
        #expect(try load().sections == Sorter.defaultSections)
    }

    @Test func sortsLikeTheWeb() throws {
        let v = try load()
        let mail = Dictionary(uniqueKeysWithValues: v.mail.map {
            ($0.id, Sortable(from: $0.from, subject: $0.subject, listUnsubscribe: $0.listUnsubscribe ?? false, sectionOverride: $0.sectionOverride))
        })
        #expect(v.cases.count == 189)
        for c in v.cases {
            var m = try #require(mail[c.message])
            if let o = c.override { m.sectionOverride = o }
            let rules = try #require(v.ruleSets[c.set])
            let p = Sorter.classify(m, rules: rules, sections: Sorter.defaultSections, contacts: v.contacts)
            #expect(p.sectionId == c.sectionId, "\(c.set) / \(m.subject)")
            #expect(p.reason == c.reason, "\(c.set) / \(m.subject)")
            #expect(p.ruleId == c.ruleId, "\(c.set) / \(m.subject)")
        }
    }

    @Test func addRuleReplacesAndGoesFirst() throws {
        let a = try load().addRule
        #expect(Sorter.addRule(a.before, a.add) == a.after)
    }

    @Test func sectionIconsFallBackForOlderSettings() throws {
        let old = try JSONDecoder().decode([MailSection].self, from: Data("""
            [{"id":"work","name":"Work","color":"#4f7bff","description":"","builtin":true,"hidden":false},
             {"id":"s-1","name":"Travel","color":"#a3e635","description":"","builtin":false,"hidden":false},
             {"id":"s-2","name":"Kids","color":"#a3e635","icon":"rocket","description":"","builtin":false,"hidden":false}]
            """.utf8))
        #expect(old.map(Sorter.iconOf) == ["briefcase", "tag", "tag"])
        #expect(Sorter.defaultSections.map(Sorter.iconOf) == ["user", "briefcase", "receipt", "bell", "newspaper", "users"])
    }

    @Test func everySectionIconHasAPhosphorIcon() {
        for name in Sorter.sectionIcons {
            #expect(name == "tag" || Ph.section(name) != .tag, "\(name)")
        }
    }
}

/// Finds the test bundle.
final class Marker {}
