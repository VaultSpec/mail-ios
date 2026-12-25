import XCTest

/// Apple's accessibility audit on each main screen of the sample mailbox (no account needed), at the default
/// text size and at the largest accessibility size.
final class AccessibilityAudit: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    @MainActor private func launch(largeText: Bool = false, dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-tour.seen.v1.sample", "YES", "-appearance.mode", dark ? "dark" : "light"]
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }

    @MainActor private func audit(_ app: XCUIApplication, _ screen: String, largeText: Bool) {
        XCTContext.runActivity(named: screen) { _ in
            var found = 0
            do {
                try app.performAccessibilityAudit { issue in
                    let label = issue.element?.label ?? ""
                    // A one-line preview ending in "…" is by design at the standard sizes (rows wrap at the big ones)
                    if !largeText, issue.auditType == .textClipped, label.contains(" — ") { return true }
                    found += 1
                    print("A11Y [\(screen)] \(issue.auditType.rawValue) \(issue.compactDescription) – \(issue.element?.elementType.rawValue ?? 0) '\(label.prefix(80))'")
                    return false
                }
            } catch {
                XCTFail("\(screen): \(error)")
            }
            print("AUDITED [\(screen)] issues: \(found)")
        }
    }

    @MainActor private func screens(_ app: XCUIApplication, tag: String, largeText: Bool = false) {
        audit(app, "\(tag) list", largeText: largeText)
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Karthik Menon'")).firstMatch
        if first.waitForExistence(timeout: 5) {
            first.tap()
            if app.buttons["Back to the list"].waitForExistence(timeout: 3) {
                audit(app, "\(tag) reader", largeText: largeText)
                app.buttons["Back to the list"].tap()
            } else { print("A11Y-NAV [\(tag)] reader didn't open") }
        }
        let menu = app.buttons["Sections and folders"]
        guard menu.waitForExistence(timeout: 3) else { print("A11Y-NAV [\(tag)] no menu"); return }
        menu.tap()
        audit(app, "\(tag) drawer", largeText: largeText)
        let settings = app.buttons["Settings"].firstMatch
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            for tab in ["Account", "Addresses", "Domains", "Appearance", "Notifications", "Security"] {
                let b = app.buttons[tab].firstMatch
                if b.waitForExistence(timeout: 2) {
                    if !b.isHittable { app.scrollViews.firstMatch.swipeLeft() }
                    b.tap()
                    audit(app, "\(tag) settings \(tab)", largeText: largeText)
                } else { print("A11Y-NAV [\(tag)] no tab \(tab)") }
            }
        }
        if menu.waitForExistence(timeout: 3) {
            menu.tap()
            let sorting = app.buttons["Sorting rules"].firstMatch
            if sorting.waitForExistence(timeout: 3) { sorting.tap(); audit(app, "\(tag) sorting", largeText: largeText) }
        }
        if menu.waitForExistence(timeout: 3) {
            menu.tap()
            let compose = app.buttons["New message"].firstMatch
            if compose.waitForExistence(timeout: 3) {
                compose.tap()
                _ = app.textFields.firstMatch.waitForExistence(timeout: 3)
                audit(app, "\(tag) compose", largeText: largeText)
            } else { print("A11Y-NAV [\(tag)] no compose") }
        }
    }

    @MainActor func testDefaultTextLight() { screens(launch(), tag: "default light") }
    @MainActor func testDefaultTextDark() { screens(launch(dark: true), tag: "default dark") }
    @MainActor func testLargestText() { screens(launch(largeText: true), tag: "largest text", largeText: true) }
}
