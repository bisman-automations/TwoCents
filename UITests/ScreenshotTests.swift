import XCTest

/// Captures App Store screenshots. Run by the TestFlight workflow; the images are pulled
/// out of the test results and uploaded to App Store Connect.
/// Attachment names become file names, and "iMessage" in a name marks an iMessage screenshot.
final class ScreenshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor
    func testAppScreenshots() {
        let app = launch()

        snap("01-Budget", after: app.navigationBars.firstMatch)

        tapTab("Activity", in: app)
        snap("02-Activity", after: app.navigationBars["Activity"])

        tapTab("People", in: app)
        snap("03-People", after: app.navigationBars.firstMatch)

        tapTab("Budget", in: app)
        let add = app.buttons["Add expense"].firstMatch
        if add.waitForExistence(timeout: 5) {
            add.tap()
            let amount = app.textFields.firstMatch
            if amount.waitForExistence(timeout: 5) {
                amount.tap()
                amount.typeText("42.18")
                let groceries = app.buttons["Groceries"].firstMatch
                if groceries.exists { groceries.tap() }
                let merchant = app.textFields["Merchant (optional)"].firstMatch
                if merchant.exists { merchant.tap(); merchant.typeText("Trader Joe's") }
            }
            snap("04-AddExpense", after: app.navigationBars.firstMatch)
        }
        app.terminate()
    }

    @MainActor
    func testMessagesScreenshots() {
        let compact = launch(scene: "messages-compact")
        snap("iMessage-01-Bubbles", after: compact.buttons["Log Expense"])
        compact.terminate()

        let expanded = launch(scene: "messages-expanded")
        let amount = expanded.textFields.firstMatch
        if amount.waitForExistence(timeout: 5) {
            amount.tap()
            amount.typeText("86.42")
            let groceries = expanded.buttons["Groceries"].firstMatch
            if groceries.exists { groceries.tap() }
        }
        snap("iMessage-02-LogExpense", after: expanded.buttons["Log & Share"])
        expanded.terminate()
    }

    // MARK: - Helpers

    @MainActor
    private func launch(scene: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-screenshots"] + (scene.map { ["-screenshotScene", $0] } ?? [])
        app.launch()
        return app
    }

    @MainActor
    private func tapTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name].firstMatch
        if tab.waitForExistence(timeout: 5) {
            tab.tap()
        } else {
            app.buttons[name].firstMatch.tap()
        }
    }

    @MainActor
    private func snap(_ name: String, after element: XCUIElement) {
        _ = element.waitForExistence(timeout: 8)
        sleep(1) // let animations settle
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
