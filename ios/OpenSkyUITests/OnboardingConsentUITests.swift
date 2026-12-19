import XCTest

final class OnboardingConsentUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // Auto-deny system permission alerts so they do not block the flow.
        addUIInterruptionMonitor(withDescription: "System permission alerts") { alert in
            if alert.buttons["Don’t Allow"].exists {
                alert.buttons["Don’t Allow"].tap()
                return true
            }
            if alert.buttons["Don't Allow"].exists {
                alert.buttons["Don't Allow"].tap()
                return true
            }
            if alert.buttons["Not Now"].exists {
                alert.buttons["Not Now"].tap()
                return true
            }
            return false
        }
    }

    @MainActor
    func testOnboardingToConsentAcceptAndIdle() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-reset-state"]
        app.launch()

        // Page 1 -> 2
        let continueButton = app.buttons["onboarding.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        continueButton.tap()
        // Page 2 -> 3
        XCTAssertTrue(continueButton.waitForExistence(timeout: 2))
        continueButton.tap()
        // Page 3 -> consent
        let review = app.buttons["onboarding.reviewAI"]
        XCTAssertTrue(review.waitForExistence(timeout: 2))
        review.tap()

        XCTAssertTrue(app.staticTexts["consent.title"].waitForExistence(timeout: 3))
        app.buttons["consent.allow"].tap()

        // Permissions: Not now through all three
        for _ in 0..<3 {
            let notNow = app.buttons["permission.notNow"]
            if notNow.waitForExistence(timeout: 2) {
                notNow.tap()
            }
        }

        XCTAssertTrue(app.buttons["idle.startSharing"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testConsentDeclineReachesIdle() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-reset-state"]
        app.launch()

        let continueButton = app.buttons["onboarding.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        continueButton.tap()
        continueButton.tap()
        app.buttons["onboarding.reviewAI"].tap()
        XCTAssertTrue(app.buttons["consent.decline"].waitForExistence(timeout: 3))
        app.buttons["consent.decline"].tap()

        for _ in 0..<3 {
            let notNow = app.buttons["permission.notNow"]
            if notNow.waitForExistence(timeout: 2) {
                notNow.tap()
            }
        }

        XCTAssertTrue(app.buttons["idle.startSharing"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTypedScrollCommandInSession() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-reset-state"]
        app.launch()

        let continueButton = app.buttons["onboarding.continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        continueButton.tap()
        continueButton.tap()
        app.buttons["onboarding.reviewAI"].tap()
        app.buttons["consent.allow"].tap()
        for _ in 0..<3 {
            let notNow = app.buttons["permission.notNow"]
            if notNow.waitForExistence(timeout: 2) {
                notNow.tap()
            }
        }

        let start = app.buttons["idle.startSharing"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        app.tap() // trigger interruption monitors if a system alert appeared

        let input = app.textFields["session.typedInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 15), "session typed input missing")
        input.tap()
        input.typeText("scroll down")
        app.buttons["session.sendTyped"].tap()
        XCTAssertTrue(app.staticTexts["session.status"].waitForExistence(timeout: 5))
        app.buttons["session.stop"].tap()
        XCTAssertTrue(app.buttons["idle.startSharing"].waitForExistence(timeout: 5))
    }
}
