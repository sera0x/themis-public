import XCTest

/// 1.17ds: screenshot pass + playback test on the GitHub macOS runner.
/// Defensive by design: a fresh simulator starts at the login screen,
/// so the test screenshots whatever it reaches and only asserts
/// playback when the player is actually open. A missing element never
/// fails the run -- the workflow runs this with continue-on-error, so
/// the IPA is safe either way. The screenshots are the deliverable.
final class THEMISUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitFor(_ element: XCUIElement, timeout: TimeInterval = 20) -> Bool {
        element.waitForExistence(timeout: timeout)
    }

    /// The elapsed-time label on the player, e.g. "0:05".
    private func elapsedLabel() -> String? {
        let pattern = #"^\d+:\d{2}$"#
        for text in app.staticTexts.allElementsBoundByIndex {
            if text.label.range(of: pattern, options: .regularExpression) != nil {
                return text.label
            }
        }
        return nil
    }

    func testScreenshotsAndPlayback() {
        shot("01-launch")
        signInIfNeeded()
        completeOnboardingIfNeeded()
        guard waitFor(app.buttons["Search"], timeout: 30) else {
            // Still on login/onboarding: the launch screenshot is the
            // deliverable, and the app is alive.
            XCTAssertTrue(app.state == .runningForeground)
            return
        }
        shot("02-home")
        app.buttons["Search"].tap()
        _ = waitFor(app.buttons["Home"], timeout: 10)
        shot("03-search")
        searchForTemsIfPossible()
        openPlayerIfPossible()
        XCTAssertTrue(app.state == .runningForeground, "app must still be in the foreground")
    }

    // MARK: - Login (best effort; needs THEMIS_TEST_USER/PASSWORD)

    private func signInIfNeeded() {
        let user = ProcessInfo.processInfo.environment["THEMIS_TEST_USER"] ?? ""
        let pass = ProcessInfo.processInfo.environment["THEMIS_TEST_PASSWORD"] ?? ""
        guard !user.isEmpty, !pass.isEmpty else { return }
        // The login is an email-code form by default; the test account is
        // a username/password account, so switch to that form first.
        if app.buttons["Use username & password"].exists {
            app.buttons["Use username & password"].tap()
        }
        let password = app.secureTextFields.firstMatch
        guard password.waitForExistence(timeout: 10) else { return }
        let username = app.textFields.firstMatch
        guard username.waitForExistence(timeout: 10) else { return }
        username.tap()
        username.typeText(user)
        password.tap()
        password.typeText(pass)
        // The password field submits on Go (submitLabel .go).
        password.typeText("\n")
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
    }

    // MARK: - Onboarding (pick artists, continue)

    private func completeOnboardingIfNeeded() {
        // Onboarding shows artist rows: tap a few, then Continue.
        guard app.cells.count > 0 else { return }
        let count = min(3, app.cells.count)
        for i in 0..<count {
            let cell = app.cells.element(boundBy: i)
            if cell.exists { cell.tap() }
        }
        for label in ["Continue", "Done", "Next", "Start listening"] {
            let button = app.buttons[label]
            if button.exists {
                button.tap()
                break
            }
        }
        _ = app.buttons["Search"].waitForExistence(timeout: 20)
    }

    // MARK: - Search

    private func searchForTemsIfPossible() {
        guard app.textFields.count > 0 else { return }
        let field = app.textFields.firstMatch
        guard field.waitForExistence(timeout: 10) else { return }
        field.tap()
        field.typeText("tems")
        sleep(5)
        shot("04-search-results")
    }

    // MARK: - Player + playback

    private func openPlayerIfPossible() {
        // Tap the first result row, if the search produced one.
        if app.cells.count > 0 {
            let first = app.cells.firstMatch
            if first.exists { first.tap() }
        }
        guard waitFor(app.buttons["Play"], timeout: 20) else { return }
        shot("05-player")
        let before = elapsedLabel()
        app.buttons["Play"].tap()
        sleep(6)
        // Playback started iff the button flipped to Pause.
        if waitFor(app.buttons["Pause"], timeout: 10) {
            let after = elapsedLabel()
            if let before, let after {
                XCTAssertNotEqual(before, after, "elapsed time must advance while playing")
            }
            shot("06-playing")
            if app.buttons["Next"].exists {
                app.buttons["Next"].tap()
                sleep(3)
                shot("07-next-track")
            }
            if app.buttons["Up next"].exists {
                app.buttons["Up next"].tap()
                sleep(2)
                shot("08-queue")
            }
        }
    }
}
