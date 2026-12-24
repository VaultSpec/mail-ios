import Foundation
import SwiftUI
import Testing
@testable import VaultSpecMail

@MainActor
struct MailboxTests {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    @Test func sampleMailLoads() {
        let s = SampleMail.bundled(now: now)
        #expect(s.me.email == "asha@vaultspecmail.com")
        #expect(s.messages.count == 26)
        #expect(s.messages.contains { $0.unread })
        #expect(s.messages.allSatisfy { $0.date <= now })
    }

    @Test func listsNewestFirstAndBySection() {
        let box = Mailbox(SampleMail.bundled(now: now))
        #expect(box.messages == box.messages.sorted { $0.date > $1.date })
        let counts = box.counts()
        let total = Sorter.defaultSections.reduce(0) { $0 + box.messages(in: .section($1.id)).count }
        #expect(total == box.messages.count { $0.folder == .inbox })
        #expect(counts["primary", default: 0] > 0)
        #expect(counts["transactional", default: 0] > 0)
    }

    @Test func movingOnceSetsAnOverrideAndLeavesSpam() throws {
        let box = Mailbox(SampleMail.bundled(now: now))
        let m = try #require(box.messages.first { $0.folder == .inbox && box.placement($0).sectionId != "work" })
        box.move(m, to: "work", always: false)
        let after = try #require(box.message(m.id))
        #expect(box.placement(after) == Placement(sectionId: "work", reason: "you moved this message here"))
        #expect(box.rules.count == SampleMail.bundled(now: now).rules.count)
    }

    @Test func movingAlwaysMakesASenderRuleThatWins() throws {
        let box = Mailbox(SampleMail.bundled(now: now))
        let m = try #require(box.messages.first { $0.folder == .inbox })
        box.move(m, to: "social", always: false)
        box.move(m, to: "newsletters", always: true)
        let rule = try #require(box.rules.first)
        #expect(rule.kind == "sender" && rule.value == m.from.email.lowercased() && rule.source == "you")
        let after = try #require(box.message(m.id))
        #expect(after.sectionOverride == nil)
        #expect(box.placement(after).sectionId == "newsletters")
        #expect(box.placement(after).reason == "of a rule you made: mail from \(m.from.email.lowercased())")
    }

    @Test func starredSkipsTrash() {
        let box = Mailbox(SampleMail.bundled(now: now))
        guard let m = box.messages.first else { return }
        box.update(m.id) { $0.starred = true; $0.folder = .trash }
        #expect(!box.messages(in: .starred).contains { $0.id == m.id })
    }

    @Test func datesReadLikeTheWeb() {
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 18))!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
        #expect(MailDates.short(at(24, 9, 5), now: today, zone: zone) == "09:05")
        #expect(MailDates.short(at(23, 22), now: today, zone: zone) == "Yesterday")
        #expect(MailDates.short(at(21, 10), now: today, zone: zone) == "Mon")
        #expect(MailDates.short(at(3, 10), now: today, zone: zone) == "3 Dec")
        #expect(MailDates.long(at(3, 14, 5), zone: zone) == "Thu 3 Dec, 14:05")
    }

    @Test func initialsUseFirstAndLastName() {
        #expect(initials(name: "Asha Verma", email: "a@x.com") == "AV")
        #expect(initials(name: "Ananya Ravi Rao", email: "a@x.com") == "AR")
        #expect(initials(name: "", email: "zed@x.com") == "Z")
    }

    /// Every text colour passes WCAG AA (4.5:1) on the grounds it's drawn on, in both themes.
    @Test func textColoursPassContrast() {
        for p in [MailPalette.light, MailPalette.dark] {
            for ground in [p.background, p.side, p.surface] {
                for ink in [p.text, p.body, p.muted, p.faint, p.accentText] {
                    #expect(ink.contrast(with: ground) >= 4.5, "\(p.dark ? "dark" : "light")")
                }
            }
            #expect(p.onAccent.contrast(with: p.accent) >= 4.5)
            #expect(p.sectionInks.count == Sorter.palette.count)
        }
    }

    @Test func sectionInksFollowThePalette() {
        let p = MailPalette.light
        let work = Sorter.defaultSections[1]
        #expect(p.ink(work) == p.sectionInks[1])
        var custom = work
        custom.color = "#123456"
        #expect(p.ink(custom) == Color(hex: 0x123456))
    }
}
