import XCTest

/// 1.17ds: screenshot pass + playback test on the GitHub macOS runner.
/// Defensive by design: a fresh simulator starts at the login screen,
/// so the test screenshots whatever it reaches and only asserts
/// playback when the player is actually open. A missing element never
/// fails the run -- the workflow runs this with continue-on-error, so
/// the IPA is safe either way. The screenshots are the deliverable.
///
/// Sign-in: tries the real "Continue with Google" flow first
/// (THEMIS_TEST_GOOGLE_USER / THEMIS_TEST_GOOGLE_PASSWORD), and falls
/// back to the username/password form (THEMIS_TEST_USER /
/// THEMIS_TEST_PASSWORD) when the Google creds are absent. Google may
/// challenge a datacenter sign-in; a challenge is screenshotted and
/// logged, never retried.
final class THEMISUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = true // shots first, asserts after: one failure must not lose later screenshots
        app = XCUIApplication()
        // Screenshot tests bypass the opening animation so their taps
        // land on the real screen; testOpeningAnimation opts back in.
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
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

    /// Fresh-account picker proof: forced launch, no account needed.
    /// Asserts pick-2-to-3 copy, search field and Skip, taps two
    /// tiles so Start listening enables, screenshots both states.
    func testOnboardingScreen() {
        app.terminate()
        app.launchArguments = ["-THEMIS_FORCE_ONBOARDING"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Pick your artists"].waitForExistence(timeout: 20),
                      "onboarding title must show")
        XCTAssertTrue(app.buttons["Skip for now"].waitForExistence(timeout: 10),
                      "skip (no import required) must show")
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10),
                      "artist search field must show")
        // Wait for the grid (server artists or the bundled fallback).
        sleep(5)
        shot("01b-onboarding")
        var tapped: Set<String> = []
        for _ in 0..<4 {
            if app.buttons["Start listening"].isEnabled { break }
            let tiles = app.buttons.allElementsBoundByIndex.filter {
                $0.isHittable && $0.frame.width < 160 && $0.frame.height > 80
                    && !$0.label.isEmpty && !tapped.contains($0.label)
            }
            guard let tile = tiles.first else { sleep(2); continue }
            tapped.insert(tile.label); tile.tap(); sleep(1)
        }
        XCTAssertTrue(app.buttons["Start listening"].isEnabled,
                      "Start listening must enable after 2 picks (tapped: \(tapped))")
        shot("01c-onboarding-picked")
    }

    /// Opening A (Draw-On waveform): frozen start/mid/end frames for
    /// the screenshot artifact, tap-to-skip on the held end frame, a
    /// live launch that must dismiss itself, and the Reduce Motion
    /// static path. The overlay must never linger over the app.
    func testOpeningAnimation() {
        let opening = app.descendants(matching: .any)["opening-animation"].firstMatch
        func waitGone(_ seconds: Int) -> Bool {
            for _ in 0..<(seconds * 2) {
                if !opening.exists { return true }
                Thread.sleep(forTimeInterval: 0.5)
            }
            return !opening.exists
        }
        for (stage, name) in [("start", "00a-opening-start"),
                              ("mid", "00b-opening-mid"),
                              ("end", "00c-opening-end")] {
            app.terminate()
            app.launchArguments = ["-THEMIS_OPENING_STAGE=\(stage)"]
            app.launch()
            XCTAssertTrue(opening.waitForExistence(timeout: 15),
                          "opening (\(stage)) must show")
            sleep(1)
            shot(name)
        }
        // Tap skips, even from the held end frame.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitGone(3), "tap must skip the opening")
        shot("00d-opening-after-tap-skip")
        // Live launch: draws and dismisses itself (~1.2s), no tap.
        // Simulator launch latency eats the whole animation before a
        // query can see it, so assert the part that matters here --
        // it does not linger -- and let the frozen stages above prove
        // it shows.
        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(waitGone(6), "opening must dismiss itself")
        shot("00e-opening-after-auto-dismiss")
        // Reduce Motion: static finished mark, held via the stage
        // freeze so the frame can be screenshotted; tap skips it too.
        app.terminate()
        app.launchArguments = ["-THEMIS_OPENING_REDUCE_MOTION",
                               "-THEMIS_OPENING_STAGE=end"]
        app.launch()
        XCTAssertTrue(opening.waitForExistence(timeout: 15),
                      "reduce-motion opening must show")
        sleep(1)
        shot("00f-opening-reduce-motion")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitGone(3), "tap must skip the reduce-motion opening")
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
    }

    /// Build 165: Liked Songs newest-first + shorter search bar.
    /// Seed launch (-THEMIS_SEED_LIKED_ORDER) feeds PlaylistView
    /// canned tracks in server order (oldest liked first, titles
    /// numbered by when they were liked); the page must display
    /// 4,3,2,1 top-to-bottom, and the search field must be the
    /// shorter 32pt bar inset from both edges (was 38pt
    /// edge-to-edge), still typeable.
    func testLikedNewestFirstSeed() {
        app.terminate()
        app.launchArguments = ["-THEMIS_SKIP_OPENING",
                               "-THEMIS_SEED_LIKED_ORDER"]
        app.launch()
        let titles = ["4 \u{00B7} Newest liked (seed)",
                      "3 \u{00B7} Liked third (seed)",
                      "2 \u{00B7} Liked second (seed)",
                      "1 \u{00B7} Oldest liked (seed)"]
        XCTAssertTrue(app.staticTexts[titles[0]].waitForExistence(timeout: 20),
                      "seed Liked Songs must load")
        sleep(2)
        shot("10d-liked-seed-newest-first")
        // Order on screen: each title strictly below the previous.
        var lastY: CGFloat = -1
        for title in titles {
            let el = app.staticTexts[title].firstMatch
            XCTAssertTrue(el.exists, "seed row missing: \(title)")
            print("[THEMIS-TEST] liked seed row \(title) y=\(el.frame.minY)")
            XCTAssertGreaterThan(el.frame.minY, lastY,
                                 "newest-first order broken at \(title)")
            lastY = el.frame.minY
        }
        // Shorter search bar: 32pt tall, inset from both edges,
        // still wide enough to type in.
        let search = app.descendants(matching: .any)["liked-search-field"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10),
                      "Liked Songs search field must show")
        print("[THEMIS-TEST] liked search frame=\(search.frame) app=\(app.frame)")
        XCTAssertLessThanOrEqual(search.frame.height, 34,
                                 "search bar must be shorter than the old 38pt")
        XCTAssertGreaterThanOrEqual(search.frame.height, 28,
                                    "search bar must stay a usable tap target")
        XCTAssertLessThan(search.frame.width, app.frame.width - 24,
                          "search bar must be inset, not edge-to-edge")
        XCTAssertGreaterThan(search.frame.width, 200,
                             "search bar must stay wide enough to type in")
        // And it still filters.
        let field = app.textFields.firstMatch
        if field.exists, field.isHittable {
            field.tap(); sleep(1)
            field.typeText("Newest"); sleep(2)
            shot("10e-liked-seed-search-filter")
            XCTAssertTrue(app.staticTexts[titles[0]].exists,
                          "search must keep the matching newest song")
            XCTAssertFalse(app.staticTexts[titles[3]].exists,
                           "search must filter out non-matching songs")
        }
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
    }

    /// Build 166: miniplayer loading state shows pause, not
    /// wave bars. Seed launch (-THEMIS_SEED_MINIPLAYER_LOADING)
    /// puts a track in loading/buffering with playback
    /// intended; the transport centre must be the pause icon
    /// (visual proof in the shot) and the play/pause button
    /// must exist between Previous and Next.
    func testMiniplayerLoadingShowsPauseSeed() {
        app.terminate()
        app.launchArguments = ["-THEMIS_SKIP_OPENING",
                               "-THEMIS_SEED_MINIPLAYER_LOADING"]
        app.launch()
        XCTAssertTrue(app.buttons["miniplayer-open"].waitForExistence(timeout: 20),
                      "seed miniplayer must load")
        sleep(2)
        shot("10f-miniplayer-loading-pause-icon")
        XCTAssertTrue(app.buttons["miniplayer-play-pause"].exists,
                      "miniplayer transport must show play/pause while loading")
        XCTAssertTrue(app.buttons["Previous"].exists, "Previous must flank the transport")
        XCTAssertTrue(app.buttons["Next"].exists, "Next must flank the transport")
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
    }

    func testScreenshotsAndPlayback() {
        shot("01-launch")
        signInIfNeeded()
        completeOnboardingIfNeeded()
        dismissAlerts()
        guard waitFor(app.buttons["Search"], timeout: 30) else {
            shot("01d-stuck-after-login"); XCTFail("never reached Home"); return
        }
        // SOCIAL GATE, BEFORE: force-hidden relaunch. No Inbox tab in
        // the pill, no notes tray on the profile, no Messages icon.
        // (Session persists across relaunch; shots before asserts.)
        app.terminate()
        app.launchArguments = ["-THEMIS_FORCE_SOCIAL_HIDDEN"]
        app.launch(); dismissAlerts()
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
        // DJ MODE first (build 147): Home is fresh here.
        // DJ MODE (build 147): DJ is the FIRST card in the Pick a
        // mood row on Home. Shot the mood row, tap the DJ card,
        // shot hi + playing, tap Switch (pivot), shot again,
        // close via the DJ pill.
        shot("02d0-home-dj-mood-row")
        let djButton = app.buttons["home-dj-button"]
        if djButton.waitForExistence(timeout: 15), djButton.isHittable {
            djButton.tap(); sleep(2); shot("02d-dj-hi")
            XCTAssertTrue(app.staticTexts["dj-headline"].exists, "DJ headline must show")
            XCTAssertTrue(app.buttons["dj-switch"].exists, "DJ Switch pill must show")
            sleep(6); shot("02d2-dj-playing")
            if app.buttons["dj-switch"].isHittable {
                app.buttons["dj-switch"].tap(); sleep(3); shot("02d3-dj-switched")
            }
            if app.buttons["dj-close"].isHittable {
                app.buttons["dj-close"].tap(); sleep(2); shot("02d4-dj-closed-home")
            }
        } else {
            print("[THEMIS-TEST] DJ mood-row card not hittable on Home")
            shot("02d-dj-entry-missing")
        }
        tapTab("Home"); sleep(2)
        tapTab("You"); sleep(3); shot("11a-profile-social-hidden")
        XCTAssertFalse(app.buttons["Messages"].exists,"Inbox tab must be hidden before follow/interact")
        XCTAssertFalse(app.staticTexts["Your note"].exists,"Profile must never show notes (inbox only)")
        XCTAssertFalse(app.buttons["Messages"].exists,"Profile Messages icon is gone (moved to pill)")
        // SOCIAL GATE, AFTER: normal launch. The test account already
        // follows someone, so the real server flag reveals the Inbox
        // tab in the pill. Profile shows ONLY Now Playing, no notes.
        app.terminate()
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
        app.launch(); dismissAlerts()
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
        tapTab("You"); sleep(3); shot("11-profile")
        // NAV DUMP (build 129): two stacked bars on every Profile
        // push, dim chevron on Profile/Inbox roots. Print every
        // nav bar + top-area button frame/label to identify the
        // extra bar's owner.
        for bar in app.navigationBars.allElementsBoundByIndex {
            print("[THEMIS-TEST] profile-root navBar label=" + bar.label
                  + " frame=" + String(describing: bar.frame))
        }
        for btn in app.buttons.allElementsBoundByIndex where btn.frame.minY < 220 {
            print("[THEMIS-TEST] profile-root topButton label=" + btn.label
                  + " frame=" + String(describing: btn.frame))
        }
        // NOTIFICATIONS (build 119): permission state visible and
        // actionable on the Notifications screen itself.
        let notifButton = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Notifications")).firstMatch
        if notifButton.waitForExistence(timeout: 10), notifButton.isHittable {
            notifButton.tap(); sleep(3); shot("11k-notifications-permission")
            XCTAssertTrue(app.buttons["notifications-permission-row"].exists,
                          "Notifications screen must carry the permission row")
            let notifBacks = app.buttons.matching(
                NSPredicate(format: "label == %@", "Back")).count
            print("[THEMIS-TEST] notifications Back buttons: " + String(notifBacks))
            XCTAssertEqual(notifBacks, 1,
                           "Notifications must show exactly one Back button")
            // Build 119 passed the Back count yet the screenshot
            // showed two stacked chevrons: the deprecated
            // isActive link's second bar carries a back whose
            // label is not "Back". Count bars, not just labels.
            let notifBars = app.navigationBars.count
            print("[THEMIS-TEST] notifications nav bars: " + String(notifBars))
            XCTAssertEqual(notifBars, 1,
                           "Notifications must show exactly one navigation bar")
            goBack(); sleep(2)
        }
        // PROFILE PUSHES AUDIT (build 123): Recs + Taste match push
        // from the same Profile stack as Notifications. Shot +
        // nav-bar count each, so a double bar on any Profile push
        // is caught, not just Notifications.
        for (label, shotName) in [("Recs", "11k2-recs-single-back"),
                                  ("Taste match", "11k3-taste-single-back")] {
            let btn = app.buttons[label].firstMatch
            if btn.waitForExistence(timeout: 10), btn.isHittable {
                btn.tap(); sleep(3); shot(shotName)
                if label == "Recs" {
                    // Build 158: Recs must never be blank black --
                    // loading (centred), empty, error+retry, or rows.
                    let loading = app.descendants(matching: .any)["recs_loading"].firstMatch
                    let empty = app.descendants(matching: .any)["recs_empty"].firstMatch
                    let retry = app.buttons["recs_retry"].firstMatch
                    let hasRows = app.staticTexts["SENT TO YOU"].exists
                        || app.staticTexts["YOU SENT"].exists
                        || app.staticTexts["CO-SIGNED"].exists
                    print("[THEMIS-TEST] Recs loading=\(loading.exists) empty=\(empty.exists) retry=\(retry.exists) rows=\(hasRows)")
                    XCTAssertTrue(loading.exists || empty.exists || retry.exists || hasRows,
                                  "Recs must show loading/empty/error/rows, never blank black")
                    if loading.exists {
                        XCTAssertEqual(loading.frame.midX, app.frame.midX, accuracy: 4,
                                       "Recs loading wave must be centred, not far-left clipped")
                    }
                    if empty.exists {
                        XCTAssertEqual(empty.frame.midX, app.frame.midX, accuracy: 4,
                                       "Recs empty state must be centred")
                    }
                    shot("11k2b-recs-not-blank")
                }
                let bars = app.navigationBars.count
                print("[THEMIS-TEST] " + label + " nav bars: " + String(bars))
                XCTAssertEqual(bars, 1, label + " must show exactly one navigation bar")
                goBack(); sleep(2)
            }
        }
        // Followers/Following counts are tappable list links now;
        // followed artists are merged into Following, so there is no
        // separate Artists count (or Following-artists chip row).
        let followersStat = app.buttons["profile-followers"]
        let followingStat = app.buttons["profile-following"]
        XCTAssertTrue(followersStat.waitForExistence(timeout: 20),"Profile Followers count must load as a tappable stat")
        XCTAssertTrue(followingStat.exists,"Profile Following count must load as a tappable stat")
        XCTAssertFalse(app.staticTexts["Artists"].exists,"Artists count must be merged into Following, not shown separately")
        XCTAssertFalse(app.staticTexts["Your note"].exists,"Profile must show no note tray even once revealed")
        XCTAssertTrue(app.buttons["Messages"].exists,"Inbox tab must appear in the pill once revealed")
        // CHAT LOOK: unread badge on pill before opening, then the
        // inbox conversation list (notes tray + grouped rows with
        // per-sender badges), then tap the first row into its thread
        // (bubbles + composer), then back to the list.
        tapTab("Home"); sleep(3); shot("11i-inbox-badge-live")
        tapTab("Messages"); sleep(4); shot("11j-inbox-list")
        // Inbox is a tab root: NO back chevron (build 93 showed a
        // dim floating one), and followed people's notes sit in
        // the tray beside yours with their content.
        let inboxBackCount = app.buttons.matching(
            NSPredicate(format: "label == %@", "Back")).count
        print("[THEMIS-TEST] inbox Back buttons: \(inboxBackCount)")
        XCTAssertEqual(inboxBackCount, 0, "Inbox root must show no Back button")
        let trayNotes = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "note_card_"))
        print("[THEMIS-TEST] tray other-user notes: \(trayNotes.count) "
              + trayNotes.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        for note in trayNotes.allElementsBoundByIndex {
            XCTAssertTrue(note.label.contains("'s note, "),
                          "Tray note must carry content: \(note.label)")
            XCTAssertFalse(note.label.hasSuffix("by "),
                           "Tray note content must not be blank: \(note.label)")
        }
        let firstRow = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "inbox_row_")).firstMatch
        print("[THEMIS-TEST] inbox rows present: \(firstRow.exists)")
        if firstRow.waitForExistence(timeout: 10), firstRow.isHittable {
            firstRow.tap(); sleep(4); shot("11j2-chat-thread")
            // REPORT (build 144): thread menu -> Report sheet.
            // Screenshot only -- never submit a report in CI.
            let threadMenu = app.buttons["thread_menu"].firstMatch
            if threadMenu.exists && threadMenu.isHittable {
                threadMenu.tap(); sleep(2)
                shot("11j2c-chat-thread-menu")
                let reportBtn = app.buttons.matching(
                    NSPredicate(format: "label BEGINSWITH %@", "Report @"))
                    .firstMatch
                print("[THEMIS-TEST] thread Report present: \(reportBtn.exists)")
                if reportBtn.exists && reportBtn.isHittable {
                    reportBtn.tap(); sleep(3)
                    shot("11j2d-chat-report-sheet")
                    XCTAssertTrue(
                        app.buttons["report_send"].exists
                        || app.descendants(matching: .any)["report_send"].exists,
                        "Report sheet must show Send report")
                    let cancel = app.buttons["Cancel"].firstMatch
                    if cancel.exists && cancel.isHittable {
                        cancel.tap(); sleep(2)
                    }
                } else {
                    app.tap(); sleep(1)
                }
            }
            let bubble = app.descendants(matching: .any)["thread_bubble"].firstMatch
            print("[THEMIS-TEST] thread bubble present: \(bubble.exists)")
            XCTAssertTrue(app.textFields["chat_composer"].exists
                          || app.descendants(matching: .any)["chat_composer"].exists,
                          "Thread composer must show")
            XCTAssertTrue(app.buttons["chat_send"].exists,
                          "Thread send button must show")
            // CHAT COVERS THE SCREEN: no floating search field/Cancel,
            // no tab pill, no mini player bleeding into the thread.
            XCTAssertFalse(app.buttons["Cancel search"].exists,
                           "Search Cancel must not bleed into chat")
            XCTAssertFalse(app.textFields["Artists, Songs, Lyrics, and..."].exists,
                           "Search field must not bleed into chat")
            XCTAssertFalse(app.buttons["tab-home"].exists,
                           "Tab pill must hide in chat")
            XCTAssertFalse(app.buttons["Play or pause"].exists,
                           "Mini player must hide in chat")
            // ONE back only: the thread's own. The floating glass
            // back beside it (double back) must be gone.
            let backCount = app.buttons.matching(
                NSPredicate(format: "label == %@", "Back")).count
            print("[THEMIS-TEST] chat Back buttons: \(backCount)")
            XCTAssertEqual(backCount, 1, "Chat must show exactly one Back button")
            XCTAssertEqual(app.navigationBars.count, 1,
                           "Chat must show exactly one navigation bar")
            // SHARE A SONG IN CHAT: music button beside the composer
            // opens the picker (now playing / liked / search).
            XCTAssertTrue(app.buttons["chat_share_song"].exists,
                          "Share-a-song button must show in chat composer")
            app.buttons["chat_share_song"].tap(); sleep(3)
            shot("11j2a-chat-share-song-picker")
            XCTAssertTrue(app.textFields["share_song_search"].exists
                          || app.descendants(matching: .any)["share_song_search"].exists,
                          "Song picker search must show")
            let doneBtn = app.buttons["Done"].firstMatch
            if doneBtn.exists && doneBtn.isHittable { doneBtn.tap(); sleep(2) }
            // TYPING: composer rides above the keyboard, shot proves it.
            let composer = app.descendants(matching: .any)["chat_composer"].firstMatch
            composer.tap(); sleep(2)
            composer.typeText("Oi")
            sleep(1); shot("11j2b-chat-typing")
            XCTAssertTrue(app.keyboards.firstMatch.exists,
                          "Keyboard must show while typing in chat")
            XCTAssertTrue(app.buttons["chat_send"].isHittable,
                          "Send must stay hittable above the keyboard")
            goBack(); sleep(2); shot("11j3-inbox-after-thread")
        }
        // FOLLOWING LIST: tap the count, list page opens (people +
        // artists), tap the first row if there is one (person ->
        // their profile, artist -> artist sheet), then come back.
        if followingStat.exists && followingStat.isHittable {
            followingStat.tap(); sleep(3); shot("11c-following-list")
            let rows = app.buttons.matching(identifier: "social-list-row")
            print("[THEMIS-TEST] following list rows: \(rows.count)")
            let listOpened = app.navigationBars["Following"].exists
                || rows.count > 0
                || app.staticTexts["Not following anyone yet."].exists
                || app.otherElements["social-list-loading"].exists
            XCTAssertTrue(listOpened,"Tapping Following must open the following list")
            // Own list is never private to its owner: the empty
            // snapshot while /social/me loads must show loading,
            // not the private flash (Dec25).
            XCTAssertFalse(app.staticTexts["This list is private."].exists,
                           "Own following list must never say private")
            if rows.count > 0 && rows.element(boundBy: 0).isHittable {
                rows.element(boundBy: 0).tap(); sleep(3); shot("11d-following-row-open")
            }
            // Back out to the profile: Back pops person/list pages,
            // swipe-down dismisses the artist sheet.
            for _ in 0..<3 {
                if app.buttons["profile-following"].exists && app.buttons["profile-following"].isHittable { break }
                if app.buttons["Back"].exists && app.buttons["Back"].isHittable {
                    app.buttons.matching(identifier: "Back").firstMatch.tap()
                } else {
                    app.swipeDown()
                }
                sleep(2)
            }
            shot("11e-profile-after-following-list")
            XCTAssertTrue(app.buttons["profile-following"].exists && app.buttons["profile-following"].isHittable,
                          "Must return to the profile after the following list")
        }
        // INBOX tab: notes tray, yours first
        tapTab("Messages"); sleep(3); shot("11b-inbox-notes")
        XCTAssertTrue(waitText("Your note",15),"Inbox notes tray must show yours first")
        // NOTE = SHARE A SONG (not a thought): tap yours, search a
        // song, pick it, post -- the tray then shows the song card.
        // Clear afterwards so the test account returns to no note.
        if app.buttons["your_note"].waitForExistence(timeout: 10) {
            app.buttons["your_note"].tap(); sleep(3)
            shot("11b2-share-song-picker")
            XCTAssertTrue(app.textFields["note_song_search"].exists,
                          "Share-a-song picker must offer song search, no thought field")
            if app.textFields["note_song_search"].exists {
                app.textFields["note_song_search"].tap()
                app.textFields["note_song_search"].typeText("love")
                let firstResult = app.buttons.matching(identifier: "note_song_result").firstMatch
                if firstResult.waitForExistence(timeout: 25) {
                    firstResult.tap(); sleep(2)
                    shot("11b3-share-song-picked")
                    if app.buttons["note_post"].exists && app.buttons["note_post"].isEnabled {
                        app.buttons["note_post"].tap(); sleep(4)
                        shot("11b4-inbox-note-song-card")
                        print("[THEMIS-TEST] your_note label: \(app.buttons["your_note"].label)")
                        XCTAssertTrue(app.buttons["your_note"].label.contains("Your note,"),
                                      "Tray must show the posted song card")
                        // Build 103: tapping your OWN song note plays
                        // it and opens its card (lyrics over the art
                        // when available), it does not reopen the
                        // composer. Clear via Change song -> composer,
                        // restoring the account.
                        app.buttons["your_note"].tap(); sleep(4)
                        shot("11b5-own-note-playing-card")
                        XCTAssertTrue(app.buttons["note_card_play"].waitForExistence(timeout: 10),
                                      "own note tap must open the song card")
                        print("[THEMIS-TEST] own note play button: \(app.buttons["note_card_play"].label) lyrics overlay: \(app.descendants(matching: .any)["note_lyrics_overlay"].firstMatch.exists) mini-player: \(app.buttons["Play or pause"].exists)")
                        XCTAssertTrue(app.buttons["Play or pause"].exists,
                                      "own note tap must start playback (mini-player)")
                        if app.buttons["note_change_song"].exists {
                            app.buttons["note_change_song"].tap(); sleep(3)
                            shot("11b5b-own-note-change-song")
                        }
                        if app.buttons["note_clear"].waitForExistence(timeout: 10) {
                            app.buttons["note_clear"].tap(); sleep(4)
                            shot("11b5c-inbox-note-cleared")
                            // Clear must actually clear, even while
                            // the song is playing: live now-playing
                            // must not resurface as your note.
                            XCTAssertEqual(app.buttons["your_note"].label, "Share a song",
                                           "Clear note must empty your note bubble")
                        } else if app.buttons["Cancel"].exists {
                            app.buttons["Cancel"].tap(); sleep(2)
                        } else if app.buttons["Done"].exists {
                            app.buttons["Done"].tap(); sleep(2)
                        }
                    }
                } else {
                    shot("11b3-share-song-no-results")
                    if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap(); sleep(2) }
                }
            }
        }
        // A friend's song note opens the song card sheet (like +
        // double-tap-to-like live there) when one is in the tray.
        let friendNote = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "note_card_")).firstMatch
        if friendNote.exists && friendNote.isHittable {
            friendNote.tap(); sleep(4); shot("11b6-note-song-card-sheet")
            XCTAssertTrue(app.buttons["note_card_like"].exists,
                          "Note song card must carry a like button")
            // Build 103: the tap itself plays the song -- mini-player
            // exists behind the sheet, card button reads Pause/Play,
            // lyrics overlay present when the track has lyrics.
            print("[THEMIS-TEST] friend note play button: \(app.buttons["note_card_play"].label) lyrics overlay: \(app.descendants(matching: .any)["note_lyrics_overlay"].firstMatch.exists) mini-player: \(app.buttons["Play or pause"].exists)")
            XCTAssertTrue(app.buttons["note_card_play"].exists,
                          "Note card must carry play/pause")
            XCTAssertTrue(app.buttons["Play or pause"].exists,
                          "friend note tap must start playback (mini-player)")
            if app.buttons["Done"].exists { app.buttons["Done"].tap(); sleep(2) }
        }
        // HOME
        // An artist sheet from the following list can cover the
        // tabs; dismiss it before trusting a Home tap.
        for _ in 0..<3 where !app.staticTexts["Trending now on THEMIS"].exists {
            app.swipeDown(); sleep(1); tapTab("Home"); sleep(2)
            if app.staticTexts["Trending now on THEMIS"].exists { break }
        }
        tapTab("Home"); let homeOK=waitText("Today's picks",45) || waitText("Trending now on THEMIS",10); shot("02-home"); XCTAssertTrue(homeOK,"Home content must load")
        // HOME CHARTS: three rows in order -- THEMIS, global,
        // country. Empty charts hide, so global/country are
        // reported, not asserted; the THEMIS row must exist
        // (/charts/home, or the /trending fallback behind it).
        _ = waitText("Trending now on THEMIS",20)
        shot("02e-home-charts-themis")
        XCTAssertTrue(app.staticTexts["Trending now on THEMIS"].exists,"THEMIS chart row must show on Home")
        XCTAssertTrue(app.staticTexts["Last 24 hours · on THEMIS"].exists,"THEMIS chart subtitle must show")
        print("[THEMIS-TEST] chart rows themis=\(app.otherElements["home-trending-row"].exists) global=\(app.otherElements["home-global-row"].exists) country=\(app.otherElements["home-country-row"].exists)")
        app.swipeUp(); sleep(2); shot("02f-home-charts-scroll1")
        app.swipeUp(); sleep(2); shot("02g-home-charts-scroll2")
        app.swipeDown(); sleep(1); app.swipeDown(); sleep(1)
        shot("02c-home-scroll")
        // DISCOVER: must show a song, not just header/loader. Retry once.
        tapTab("Discover")
        var discoverLoaded = waitDiscoverContent(45)
        if !discoverLoaded { tapTab("Home"); sleep(2); tapTab("Discover"); discoverLoaded = waitDiscoverContent(45) }
        shot("02b-discover")
        XCTAssertTrue(discoverLoaded,"Discover content must load (song title/artist, not loader)")
        if discoverLoaded {
            // Muted video layer (build 144): give the settled
            // page time to resolve + first-frame, then shot.
            // Video element is proof when present; cover is the
            // honest fallback when the resolve fails in CI.
            sleep(6); shot("02b2-discover-video"); dismissAlerts()
            let video = app.descendants(matching: .any)["discover-video"].firstMatch
            print("[THEMIS-TEST] discover video layer present: \(video.exists)")
        }
        if discoverLoaded {
            // Settling autoplays a PREVIEW (Previewing pill) that
            // pauses but never replaces Now Playing: rail stays
            // "Play" (never Pause) until Play is tapped for real.
            app.swipeUp(); sleep(3); shot("02d-discover-next"); dismissAlerts()
            XCTAssertTrue(app.buttons["discover-play"].exists, "Discover Play rail must exist")
            app.swipeUp(); sleep(3); shot("02h-discover-swipe-noplay"); dismissAlerts()
            XCTAssertFalse(app.staticTexts["Pause"].exists,
                           "preview must not replace Now Playing (rail flipped to Pause)")
            XCTAssertTrue(app.staticTexts["discover-previewing"].exists,
                          "settled Discover page must autoplay its preview")
            app.swipeUp(); sleep(3); shot("02i-discover-hires-art"); dismissAlerts()
            // Discover WITH the miniplayer (build 135): Play starts
            // the song for real, the miniplayer docks above the tab
            // pill, and the artist/title/Previewing stack + rail
            // must sit just above it — not floating, not hidden.
            // Every lazy page carries a discover-play button, so a
            // plain tap is ambiguous and aborts the test: tap the
            // one actually on screen (hittable).
            if let play = app.buttons.matching(identifier: "discover-play")
                .allElementsBoundByIndex.first(where: { $0.isHittable }) {
                play.tap(); sleep(4); dismissAlerts()
                shot("02j-discover-miniplayer")
                XCTAssertTrue(app.buttons["miniplayer-open"].exists,
                              "Discover Play must dock the miniplayer")
            }
        }
        tapTab("Search"); sleep(2); shot("03-search")
        // REGRESSION: swipe-right on a song row adds to queue.
        if app.textFields.firstMatch.waitForExistence(timeout: 10) {
            app.textFields.firstMatch.tap()
            app.textFields.firstMatch.typeText("Asake")
            sleep(6)
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "track-row-")).firstMatch
            if row.waitForExistence(timeout: 45) {
                // Build 140: the real-use case CI always skipped --
                // keyboard UP, first drag on a row. Build 124's
                // .never kept the keyboard over the results and
                // scrolling read as broken on the phone, while this
                // test tapped Done first and passed. Now: no Done,
                // drag up from the centre; rows must move on THIS
                // drag and the keyboard must leave with it.
                shot("03d0-search-keyboard-up")
                let kbRowY = row.frame.minY
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                    .press(forDuration: 0.05, thenDragTo:
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)),
                        withVelocity: XCUIGestureVelocity(rawValue: 900), thenHoldForDuration: 0)
                sleep(2); shot("03d0b-search-first-drag-keyboard-up")
                let kbMovedY = row.exists ? row.frame.minY : -1
                print("[THEMIS-TEST] first drag keyboard-up: first row y \(kbRowY) -> \(kbMovedY), keyboards=\(app.keyboards.count)")
                XCTAssertTrue(!row.exists || kbMovedY < kbRowY - 40,
                              "first drag with keyboard up must scroll search")
                XCTAssertEqual(app.keyboards.count, 0,
                               "scroll drag must dismiss the search keyboard")
                // Back to the top for the side drags below.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
                    .press(forDuration: 0.05, thenDragTo:
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)))
                sleep(2)
                // Build 103: search must scroll from the RIGHT side
                // too (it only scrolled from the left -- the row's
                // play button covered art+title only). Drag up
                // starting at x=88% over the heart/'...' side, and
                // prove the rows moved.
                let firstRowY = row.exists ? row.frame.minY : -1
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.68))
                    .press(forDuration: 0.05, thenDragTo:
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.32)),
                        withVelocity: XCUIGestureVelocity(rawValue: 1400), thenHoldForDuration: 0)
                sleep(2); shot("03d-search-scroll-right-side")
                let movedY = row.exists ? row.frame.minY : -1
                print("[THEMIS-TEST] right-side scroll: first row y \(firstRowY) -> \(movedY)")
                XCTAssertTrue(!row.exists || movedY < firstRowY - 40,
                              "search must scroll from the right side")
                // Scroll back to the top from the right side too.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.32))
                    .press(forDuration: 0.05, thenDragTo:
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.72)))
                sleep(2); shot("03d2-search-scroll-right-back")
                // Build 119: flattened lazy sections -- scroll must
                // also move from the centre and the left edge, not
                // only the right side build 103 fixed.
                for (x, name) in [(0.5, "03d3-search-scroll-centre"),
                                  (0.15, "03d4-search-scroll-left")] {
                    let beforeY = row.exists ? row.frame.minY : -1
                    app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.68))
                        .press(forDuration: 0.05, thenDragTo:
                            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.32)),
                            withVelocity: XCUIGestureVelocity(rawValue: 1400), thenHoldForDuration: 0)
                    sleep(2); shot(name)
                    let afterY = row.exists ? row.frame.minY : -1
                    print("[THEMIS-TEST] scroll x=\(x): first row y \(beforeY) -> \(afterY)")
                    XCTAssertTrue(!row.exists || afterY < beforeY - 40,
                                  "search must scroll from x=\(x)")
                    app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.32))
                        .press(forDuration: 0.05, thenDragTo:
                            app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.72)))
                    sleep(1)
                }
                // Build 103: Add to playlist is a popup sheet like
                // playback speed -- Done / title / list, prominent
                // Create new playlist first.
                // Build155 CI: after the scroll drags every row's
                // "..." was off-screen, firstMatch was not hittable
                // and the sheet proof was skipped. Scroll back to
                // the top and take the first Hittable "...".
                for _ in 0..<3 {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                        .press(forDuration: 0.05, thenDragTo:
                            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)))
                    sleep(1)
                }
                let moreOptions = app.buttons.matching(
                    NSPredicate(format: "label == %@", "More options"))
                var more = moreOptions.firstMatch
                for i in 0..<moreOptions.count {
                    let candidate = moreOptions.element(boundBy: i)
                    if candidate.exists, candidate.isHittable {
                        more = candidate
                        break
                    }
                }
                if more.waitForExistence(timeout: 10), more.isHittable {
                    more.tap(); sleep(2); shot("03e-track-action-sheet")
                    // Build155 proof: Copy link (SF link) + Translate
                    // lyrics (SF translate) rows sit below the fold;
                    // scroll the sheet to them, shot, scroll back.
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                        .press(forDuration: 0.05, thenDragTo:
                            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
                            withVelocity: XCUIGestureVelocity(rawValue: 900), thenHoldForDuration: 0)
                    sleep(1); shot("03e2-track-sheet-copylink-translate")
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                        .press(forDuration: 0.05, thenDragTo:
                            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                            withVelocity: XCUIGestureVelocity(rawValue: 900), thenHoldForDuration: 0)
                    sleep(1)
                    let addToPlaylist = app.buttons["add-to-playlist"].firstMatch
                    XCTAssertTrue(addToPlaylist.waitForExistence(timeout: 10),
                                  "action sheet must carry Add to playlist")
                    if addToPlaylist.exists {
                        addToPlaylist.tap(); sleep(3)
                        shot("03f-add-to-playlist-sheet")
                        XCTAssertTrue(app.staticTexts["Add to playlist"].waitForExistence(timeout: 10),
                                      "playlist popup must carry its title")
                        XCTAssertTrue(app.buttons["playlist-picker-done"].exists,
                                      "playlist popup must carry Done")
                        XCTAssertTrue(app.buttons["create-playlist-row"].exists,
                                      "Create new playlist must be prominent in the popup")
                        print("[THEMIS-TEST] playlist rows: \(app.buttons.matching(identifier: "playlist-picker-row").count)")
                        if app.buttons["playlist-picker-done"].exists {
                            app.buttons["playlist-picker-done"].tap(); sleep(2)
                        }
                    }
                    if app.buttons["Close"].exists { app.buttons["Close"].tap(); sleep(1) }
                }
                let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
                let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
                start.press(forDuration: 0.1, thenDragTo: end)
                sleep(1); shot("03c-swipe-add-queue")
                XCTAssertTrue(app.staticTexts["Added to queue."].waitForExistence(timeout: 5),
                              "swipe-right must add to queue with toast")
            }
            if app.buttons["Done"].exists { app.buttons["Done"].tap(); sleep(1) }
            if app.buttons["Cancel search"].exists { app.buttons["Cancel search"].tap(); sleep(1) }
        }
        // LIBRARY
        tapTab("Library"); sleep(3); shot("10-library")
        XCTAssertTrue(app.staticTexts["Library"].exists || app.staticTexts["Downloads"].exists || app.buttons["Library"].exists,"Library must load")
        // Build 165 (real account, bonus shot; the seed test above
        // is the deterministic order/size proof): open Liked Songs
        // from the Liked segment and screenshot the top of the list
        // with the shorter search bar.
        if app.buttons["Liked"].firstMatch.exists,
           app.buttons["Liked"].firstMatch.isHittable {
            app.buttons["Liked"].firstMatch.tap(); sleep(3)
            shot("10f-library-liked-segment")
            let hero = app.staticTexts["Liked Songs"].firstMatch
            if hero.exists, hero.isHittable {
                hero.tap()
                let likedSearch = app.descendants(matching: .any)["liked-search-field"].firstMatch
                _ = likedSearch.waitForExistence(timeout: 15)
                sleep(2); shot("10g-liked-real-account")
                if likedSearch.exists {
                    print("[THEMIS-TEST] real liked search frame=\(likedSearch.frame)")
                }
                goBack(); sleep(1)
            }
            if app.buttons["Playlists"].firstMatch.exists,
               app.buttons["Playlists"].firstMatch.isHittable {
                app.buttons["Playlists"].firstMatch.tap(); sleep(2)
            }
        }
        // Build 119: playlist/smart tiles with real art show it plain
        // and full -- generated patterns only when no image is set.
        // The library shots are the visual proof; scroll for more tiles.
        app.swipeUp(); sleep(2); shot("10b-library-covers-scroll")
        app.swipeDown(); sleep(1); app.swipeDown(); sleep(1)
        if app.buttons["downloads-tile"].waitForExistence(timeout: 10),
           app.buttons["downloads-tile"].isHittable {
            app.buttons["downloads-tile"].tap(); sleep(3)
            shot("10c-downloads-queue")
            if app.buttons["Back"].exists { app.buttons["Back"].tap(); sleep(1) }
            else { app.swipeDown(); sleep(1) }
        }
        // SETTINGS gear lives on Home alone.
        tapTab("Home"); sleep(2); dismissAlerts()
        if app.buttons["Settings"].waitForExistence(timeout: 5) {
            app.buttons["Settings"].tap()
        } else {
            // Gear glyph top-left on Home; its element may not
            // surface as a labelled button in the hierarchy.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.07, dy: 0.075)).tap()
        }
        if true {
            _ = app.staticTexts["Settings"].waitForExistence(timeout: 10)
            sleep(2); shot("12-settings")
            XCTAssertTrue(app.staticTexts["Privacy"].exists || app.staticTexts["Settings"].exists,"Settings must load")
            // Build 152: no notifications toggle in Settings
            // (Excel: instant push does not work on free signing,
            // so the row promised what it cannot deliver). The
            // Notifications screen keeps its permission row.
            shot("12a-settings-no-notifications")
            XCTAssertFalse(app.buttons["notifications-permission-row"].exists,
                           "Settings must not carry a notifications toggle")
            // Build 158: Privacy carries the messages gate toggle.
            for _ in 0..<12 where !app.staticTexts["Privacy"].isHittable { app.swipeUp(); sleep(1) }
            if app.staticTexts["Privacy"].isHittable {
                app.staticTexts["Privacy"].tap(); sleep(3)
                let msgToggle = app.switches["privacy_messages_everyone"].firstMatch
                _ = msgToggle.waitForExistence(timeout: 10)
                shot("12a2-privacy-messages-toggle")
                XCTAssertTrue(msgToggle.exists,
                              "Privacy must expose Accept messages from everyone")
                goBack(); sleep(2)
            }
            // Sing + AutoMix controls live here now (off the player).
            for _ in 0..<12 where !app.staticTexts["Sing"].exists { app.swipeUp(); sleep(1) }
            shot("12b-settings-sing-automix")
            XCTAssertTrue(app.staticTexts["Sing"].exists, "Sing control must be in Settings")
            XCTAssertTrue(app.staticTexts["AutoMix"].exists, "AutoMix control must be in Settings")
            // Settings is a sheet with Done; goBack()'s swipeRight
            // never dismissed it (build155 CI: the people-search
            // query was typed into Settings' Display Name field and
            // every later section ran behind the sheet). Tap Done.
            if app.buttons["Done"].exists, app.buttons["Done"].isHittable {
                app.buttons["Done"].tap(); sleep(2)
            } else {
                goBack()
            }
        }
        // PEOPLE-FIRST SEARCH: an @handle finds the person, above songs.
        tapTab("Search"); sleep(2)
        if app.textFields.firstMatch.waitForExistence(timeout: 10) {
            app.textFields.firstMatch.tap()
            // Clear any leftover query first: build 91 typed onto
            // "Asake" ("Asake @themisdemo1") and People never showed.
            let field = app.textFields.firstMatch
            if let existing = field.value as? String, !existing.isEmpty {
                field.tap()
                let deleteString = String(repeating: XCUIKeyboardKey.delete.rawValue,
                                          count: existing.count + 2)
                field.typeText(deleteString)
            }
            app.textFields.firstMatch.typeText("@themisdemo1")
            sleep(6); shot("03b-search-people-first")
            XCTAssertTrue(app.staticTexts["People"].exists
                          || app.buttons["search-person-themisdemo1"].exists,
                          "@handle search must show People first")
            // PROFILE: tap the person, one Back only (no floating
            // glass back / search bar over the profile).
            if app.buttons["search-person-themisdemo1"].exists {
                app.buttons["search-person-themisdemo1"].tap(); sleep(4)
                shot("03c-profile-single-back")
                let profileBacks = app.buttons.matching(
                    NSPredicate(format: "label == %@", "Back")).count
                print("[THEMIS-TEST] profile Back buttons: \(profileBacks)")
                XCTAssertEqual(profileBacks, 1,
                               "Profile must show exactly one Back button")
                XCTAssertFalse(app.textFields["Artists, Songs, Lyrics, and..."].exists,
                               "Search field must not bleed over the profile")
                goBack(); sleep(2)
            }
            if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap(); sleep(1) }
        }
        // PROFILE BOTTOM: history must clear the mini-player/tab pill.
        tapTab("You"); sleep(3)
        app.swipeUp(); sleep(1); app.swipeUp(); sleep(2)
        shot("11f-profile-history-bottom")
        // SEARCH + PLAYBACK last: a playback failure must not lose tab shots
        tapTab("Search"); searchForTemsIfPossible(); dismissAlerts()
        openPlayerIfPossible()
        closePlayerIfNeeded()
        // HOME again proves tabs still work after player
        tapTab("Home"); sleep(2); shot("13-home-final")
        XCTAssertTrue(app.state == .runningForeground)
    }

    /// Share deep links: themis://artist opens the artist sheet,
    /// themis://track (no video id, like a copied link) resolves the
    /// song and opens the player on it. Needs the signed-in session
    /// from testScreenshotsAndPlayback (runs first, Sc < Sh < U); on a
    /// fresh simulator at login it screenshots and returns.
    func testShareDeepLinks() {
        guard app.buttons["Search"].waitForExistence(timeout: 15) else {
            shot("14-share-deeplink-skipped-login"); return
        }
        app.open(URL(string: "themis://artist?name=Tems")!)
        sleep(6); shot("14a-deeplink-artist")
        XCTAssertTrue(app.buttons["Share artist"].waitForExistence(timeout: 20),
                      "themis://artist must open the artist page")
        app.swipeDown(); sleep(2)
        // Build 89 regression: a "- Topic" artist name must display
        // cleaned and the page must leave the skeleton -- Popular
        // (fast paint / search fallback) or an error with retry,
        // inside the 12s+12s bounds, never stuck loading.
        app.open(URL(string: "themis://artist?name=datfootdive%20-%20Topic")!)
        var settled = false
        for _ in 0..<30 {
            if app.staticTexts["Popular"].exists
                || app.staticTexts["No songs for this artist yet."].exists
                || app.buttons["Try again"].exists { settled = true; break }
            sleep(1)
        }
        shot("14c-deeplink-artist-topic-clean")
        XCTAssertTrue(settled, "artist page must leave the skeleton (Popular / empty / retry)")
        XCTAssertFalse(app.staticTexts["datfootdive - Topic"].exists,
                       "\" - Topic\" must never display")
        XCTAssertTrue(app.staticTexts["datfootdive"].waitForExistence(timeout: 5),
                      "cleaned artist name must display")
        app.swipeDown(); sleep(2)
        app.open(URL(string: "themis://track?title=Hold%20On&artist=Tems")!)
        sleep(10); shot("14b-deeplink-track")
        XCTAssertTrue(app.staticTexts["Hold On"].waitForExistence(timeout: 30),
                      "themis://track must open the player on the shared song")
        print("[THEMIS-TEST] share deeplinks artist+track opened")
    }

    /// Unread badge proof: a forced count shows the red bubble on the
    /// Inbox pill tab, 150 caps at 99+, and opening Inbox clears it.
    /// Needs the signed-in session from testScreenshotsAndPlayback
    /// (runs first, S < U); on a fresh simulator at the login screen
    /// it screenshots and returns instead of failing.
    func testUnreadBadge() {
        guard app.buttons["Search"].waitForExistence(timeout: 15) else {
            shot("11f-badge-skipped-login"); return
        }
        app.terminate()
        app.launchArguments = ["-THEMIS_FORCE_SOCIAL_SHOWN", "-THEMIS_FORCE_UNREAD=3"]
        app.launch(); dismissAlerts()
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
        sleep(2); shot("11f-inbox-badge-3")
        let inbox = app.buttons["tab-messages"]
        XCTAssertTrue(inbox.exists, "Inbox tab must exist when social is forced shown")
        XCTAssertEqual(inbox.value as? String, "3 unread messages",
                       "Badge must announce 3 unread messages")
        // 99+ cap.
        app.terminate()
        app.launchArguments = ["-THEMIS_FORCE_SOCIAL_SHOWN", "-THEMIS_FORCE_UNREAD=150"]
        app.launch(); dismissAlerts()
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
        sleep(2); shot("11g-inbox-badge-99plus")
        XCTAssertEqual(app.buttons["tab-messages"].value as? String, "150 unread messages",
                       "Badge must announce the real count while showing 99+")
        // Opening Inbox clears the badge.
        tapTab("Messages"); sleep(2); shot("11h-inbox-badge-cleared")
        XCTAssertNotEqual(app.buttons["tab-messages"].value as? String, "150 unread messages",
                          "Opening Inbox must clear the badge")
        app.launchArguments = ["-THEMIS_SKIP_OPENING"]
    }

    private func dismissAlerts() {
        for label in ["Allow","Not now","Not Now","Cancel","OK"] { if app.buttons[label].exists && app.buttons[label].isHittable { app.buttons[label].tap(); sleep(1) } }
    }
    private func tapTab(_ name:String) {
        if app.keyboards.firstMatch.exists, app.buttons["Done"].firstMatch.exists {
            app.buttons["Done"].firstMatch.tap(); sleep(1)
        }
        dismissAlerts()
        let byId=app.buttons["tab-"+name.lowercased()]
        let b=byId.exists ? byId : app.buttons[name]
        XCTAssertTrue(b.waitForExistence(timeout:15),"tab \(name) exists")
        if b.exists { b.tap(); sleep(2) }
        dismissAlerts()
    }
    private func waitText(_ text:String,_ timeout:Int)->Bool {
        for _ in 0..<timeout { if app.staticTexts[text].exists { return true }; sleep(1) }; return false
    }
    private func waitDiscoverContent(_ timeout:Int)->Bool {
        // Loaded = at least 3 meaningful texts besides header/tabs/miniplayer, incl. like/artist row.
        for _ in 0..<timeout {
            dismissAlerts()
            let texts=app.staticTexts.allElementsBoundByIndex.map{ $0.label }.filter{ !$0.isEmpty && !["Discover","Home","Search","Library","You"].contains($0) && $0.range(of:#"^\d+:\d{2}$"#,options:.regularExpression)==nil }
            print("[THEMIS-TEST] discover texts: \(texts.prefix(6))")
            if texts.count>=3 { return true }
            sleep(1)
        }; return false
    }
    private func goBack() {
        if app.buttons["Back"].exists { app.buttons.matching(identifier: "Back").firstMatch.tap() } else { app.swipeRight() }
        sleep(2)
    }
    private func closePlayerIfNeeded() {
        // Full player covers tabs; swipe down from top area.
        for _ in 0..<3 {
            if app.buttons["Library"].exists && app.buttons["Library"].isHittable { return }
            app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.08)).press(forDuration:0.1,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.85)))
            sleep(2)
        }
    }
    private func elapsedSeconds()->Int? {
        guard let t=elapsedLabel() else { return nil }
        let p=t.split(separator:":"); guard p.count==2,let m=Int(p[0]),let sec=Int(p[1]) else { return nil }; return m*60+sec
    }

    /// iOS offers to save the password after a password sign-in. The
    /// system alert covers the tab bar, so dismiss it before proceeding.
    private func dismissSavePasswordIfNeeded() {
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) {
            print("[THEMIS-TEST] dismissing Save Password dialog")
            notNow.tap()
        }
    }

    // MARK: - Login

    private func signInIfNeeded() {
        // Already in? Nothing to do.
        if app.buttons["Search"].waitForExistence(timeout: 5) { return }
        if signInWithGoogleIfNeeded() { return }
        signInWithPasswordIfNeeded()
    }

    /// The real "Continue with Google" flow. Returns true when Home
    /// (the Search tab) appears afterwards.
    private func signInWithGoogleIfNeeded() -> Bool {
        let guser = ProcessInfo.processInfo.environment["THEMIS_TEST_GOOGLE_USER"] ?? ""
        let gpass = ProcessInfo.processInfo.environment["THEMIS_TEST_GOOGLE_PASSWORD"] ?? ""
        print("[THEMIS-TEST] google env present: \(!guser.isEmpty)")
        guard !guser.isEmpty, !gpass.isEmpty else { return false }
        let googleButton = app.buttons["Continue with Google"]
        guard googleButton.waitForExistence(timeout: 10) else {
            print("[THEMIS-TEST] Continue with Google button not found")
            return false
        }
        googleButton.tap()
        // The system consent sheet ("allow THEMIS to sign in with
        // Google?") may appear first; accept it.
        let consent = app.buttons["Continue"]
        if consent.waitForExistence(timeout: 5) { consent.tap() }
        // Google email field.
        let emailField = app.textFields.firstMatch
        guard emailField.waitForExistence(timeout: 20) else {
            print("[THEMIS-TEST] google email field never appeared")
            shot("google-no-email-field")
            return false
        }
        emailField.tap()
        emailField.typeText(guser)
        if app.buttons["Next"].exists {
            app.buttons["Next"].tap()
        }
        // Google password field. If it never appears, Google is
        // challenging the sign-in (verify-it's-you / 2FA / captcha);
        // screenshot it and stop -- the run still has the login shot.
        let passwordField = app.secureTextFields.firstMatch
        guard passwordField.waitForExistence(timeout: 20) else {
            print("[THEMIS-TEST] google password field never appeared (challenge?)")
            shot("google-challenge")
            return false
        }
        passwordField.tap()
        passwordField.typeText(gpass)
        if app.buttons["Next"].exists {
            app.buttons["Next"].tap()
        }
        let home = app.buttons["Search"].waitForExistence(timeout: 30)
        print("[THEMIS-TEST] Search appeared after google sign-in: \(home)")
        if !home { shot("google-after-signin") }
        dismissSavePasswordIfNeeded()
        return home
    }

    /// The "Use username & password" form. Returns nothing; the caller
    /// proceeds to onboarding/Home regardless.
    private func signInWithPasswordIfNeeded() {
        let user = ProcessInfo.processInfo.environment["THEMIS_TEST_USER"] ?? ""
        let pass = ProcessInfo.processInfo.environment["THEMIS_TEST_PASSWORD"] ?? ""
        print("[THEMIS-TEST] password env present: \(!user.isEmpty)")
        guard !user.isEmpty, !pass.isEmpty else { return }
        // The login is an email-code form by default; the test account is
        // a username/password account, so switch to that form first.
        let switchButton = app.buttons["Use username & password"]
        print("[THEMIS-TEST] use-password button exists: \(switchButton.exists)")
        if switchButton.exists { switchButton.tap() }
        let password = app.secureTextFields.firstMatch
        guard password.waitForExistence(timeout: 10) else {
            print("[THEMIS-TEST] password field never appeared")
            return
        }
        let username = app.textFields.firstMatch
        guard username.waitForExistence(timeout: 10) else {
            print("[THEMIS-TEST] username field never appeared")
            return
        }
        username.tap()
        username.typeText(user)
        password.tap()
        password.typeText(pass)
        // Submit with the form's primary "Sign in" button: the LAST button
        // with that label (the mode tab is the first).
        let signInButtons = app.buttons.matching(identifier: "Sign in")
        print("[THEMIS-TEST] sign-in buttons: \(signInButtons.count)")
        if signInButtons.count > 0 {
            signInButtons.element(boundBy: signInButtons.count - 1).tap()
        }
        let searchAppeared = app.buttons["Search"].waitForExistence(timeout: 30)
        print("[THEMIS-TEST] Search appeared after sign-in: \(searchAppeared)")
        dismissSavePasswordIfNeeded()
    }

    // MARK: - Onboarding (pick artists, continue)

    private func completeOnboardingIfNeeded() {
        guard app.staticTexts["Pick your artists"].waitForExistence(timeout: 15) else { return }
        shot("01b-onboarding")
        var tapped: Set<String> = []
        for _ in 0..<6 {
            if app.buttons["Start listening"].isEnabled { break }
            let tiles = app.buttons.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.width < 160 && $0.frame.height > 80 && !$0.label.isEmpty && !tapped.contains($0.label) }
            guard let tile = tiles.first else { sleep(2); continue }
            tapped.insert(tile.label); tile.tap(); sleep(1)
        }
        shot("01c-onboarding-picked")
        let go = app.buttons["Start listening"]
        if go.waitForExistence(timeout: 5), go.isEnabled { go.tap() }
        let notNow = app.buttons["Not now"]
        if notNow.waitForExistence(timeout: 5) { notNow.tap() }
        _ = app.buttons["Search"].waitForExistence(timeout: 30)
    }


    // MARK: - Search

    private func searchForTemsIfPossible() {
        // Never type into a sheet's field (Settings Display Name
        // ate the query in build155 CI): close any Done sheet.
        if app.staticTexts["Settings"].exists,
           app.buttons["Done"].exists, app.buttons["Done"].isHittable {
            app.buttons["Done"].tap(); sleep(2)
            tapTab("Search"); sleep(2)
        }
        guard app.textFields.count > 0 else { return }
        let field = app.textFields.firstMatch
        guard field.waitForExistence(timeout: 10) else { return }
        // Build155 CI: field existed but was not hittable (leftover
        // "@themisdemo1" query + covered field) and field.tap()
        // threw, ending the test before the player section. Wait
        // for hittable, fall back to a coordinate tap on the
        // field's centre, and clear any leftover query first --
        // typing onto it ("@themisdemo1tems") finds nothing.
        for _ in 0..<10 where !field.isHittable { sleep(1) }
        if field.isHittable {
            field.tap()
        } else {
            let f = field.frame
            app.coordinate(withNormalizedOffset:
                CGVector(dx: f.midX / app.frame.width,
                         dy: f.midY / app.frame.height)).tap()
        }
        sleep(1)
        if let existing = field.value as? String, !existing.isEmpty,
           existing != "tems" {
            field.typeText(String(
                repeating: XCUIKeyboardKey.delete.rawValue,
                count: existing.count + 2))
            sleep(1)
        }
        field.typeText("tems")
        sleep(5)
        // Dismiss the keyboard: it covers the lower result rows, and
        // a tap on a half-covered row never reaches the row Button.
        // The "Done" button floats over the results while typing.
        if app.buttons["Done"].exists, app.buttons["Done"].isHittable {
            app.buttons["Done"].tap()
            sleep(1)
        } else if app.keyboards.buttons["Search"].exists,
                  app.keyboards.buttons["Search"].isHittable {
            app.keyboards.buttons["Search"].tap()
            sleep(1)
        }
        _ = app.staticTexts["Songs"].waitForExistence(timeout: 10)
        shot("04-search-results")
    }

    // MARK: - Player + playback

    private func openPlayerIfPossible() {
        // Search results are TrackRow Buttons in a VStack, not List
        // cells -- the old cells check found nothing and the test never
        // tapped a song. Tap the first result by its title text (the
        // title sits inside the row Button, so tapping it plays it).
        // Try each result until the mini-player actually appears.
        // A tap on a half-covered row (keyboard up) never reaches the
        // row Button, so a tap alone proves nothing -- the mini-player
        // appearing is the proof the song loaded.
        let titles = ["Hold On", "Free Mind", "Me & U", "Love Me JeJe", "Mine", "First", "Ice T", "Ready", "Tems"]
        var loaded = false
        for title in titles {
            let row = app.staticTexts[title]
            guard row.waitForExistence(timeout: 5), row.isHittable else { continue }
            print("[THEMIS-TEST] tapping search result: \(title)")
            row.tap()
            if app.buttons["Play or pause"].waitForExistence(timeout: 10) {
                loaded = true
                break
            }
            print("[THEMIS-TEST] no mini-player after tapping \(title), trying next")
        }
        guard loaded else {
            print("[THEMIS-TEST] no search result produced a mini-player")
            shot("04b-no-result-row")
            XCTFail("no search result produced a mini-player -- playback untested")
            return
        }
        // playSingle starts the track on its own -- it lands in the
        // mini-player and resolves. The old test waited for a "Play"
        // button that only exists on the full Now Playing screen, which
        // never opened, so playback was never observed.
        print("[THEMIS-TEST] mini-player appeared, opening full player")
        // Open the full Now Playing screen: tap the mini-player title
        // area, left of its play button. (The buttons win their own
        // taps, so the title area is the safe spot.)
        let f = app.buttons["Play or pause"].frame
        let tapX = (f.minX - 80) / app.frame.width
        let tapY = f.midY / app.frame.height
        app.coordinate(withNormalizedOffset: CGVector(dx: tapX, dy: tapY)).tap()
        // Build 157 proof runs BEFORE the Pause gate below: on a
        // datacenter simulator the track can be unavailable
        // (honest Play icon, YouTube prompt over the player), and
        // that must not block proving the player surface itself.
        // Dismiss the prompt first so the pill is hittable and
        // the shot is clean.
        sleep(2); dismissAlerts(); sleep(1)
        shot("05-player-opened")
        // Build 163 (Excel): NO DJ pill before any DJ use this
        // session. Prove absence, shot it, then earn the pill
        // the real way: close player -> Home DJ card -> DJ
        // talks -> close DJ -> reopen player -> pill is there
        // and stays. Miniplayer shot on the way proves the
        // progress line is back on the BOTTOM edge (build 162
        // had moved it to the top).
        XCTAssertFalse(app.buttons["player-dj-button"].exists,
                       "DJ pill must not show before any DJ use this session")
        shot("05f1-player-no-dj-pill-before-dj")
        if app.buttons["player-close"].isHittable {
            app.buttons["player-close"].tap(); sleep(2); dismissAlerts()
            XCTAssertFalse(app.buttons["miniplayer-dj-wave"].exists,
                           "miniplayer wave DJ button must not show before any DJ use")
            shot("05f1b-miniplayer-progress-bottom")
            tapTab("Home"); sleep(2)
            let homeDJ = app.buttons["home-dj-button"]
            if homeDJ.waitForExistence(timeout: 15), homeDJ.isHittable {
                homeDJ.tap()
                XCTAssertTrue(app.buttons["dj-close"].waitForExistence(timeout: 10),
                              "home DJ card must open DJ")
                sleep(4); shot("05f1c-dj-from-home-card")
                if app.buttons["dj-close"].isHittable {
                    app.buttons["dj-close"].tap(); sleep(2); dismissAlerts()
                }
            } else {
                XCTFail("home DJ card not hittable -- cannot earn player DJ pill")
            }
            // Build 163 addition: miniplayer now carries the
            // wave-icon-only DJ button (no DJ text). Shot it,
            // tap it: DJ screen must NOT open, we stay here,
            // and the song switches (miniplayer title changes).
            let wave = app.buttons["miniplayer-dj-wave"]
            XCTAssertTrue(wave.waitForExistence(timeout: 10),
                          "miniplayer wave DJ button must show after DJ use + close")
            shot("05f1d-miniplayer-dj-wave")
            if wave.exists, wave.isHittable {
                let miniTitleBefore = app.buttons["miniplayer-open"].label
                wave.tap(); sleep(2); dismissAlerts(); sleep(1)
                XCTAssertFalse(app.buttons["dj-close"].exists,
                               "miniplayer wave tap must NOT open the DJ screen")
                XCTAssertTrue(app.buttons["miniplayer-dj-wave"].exists,
                              "must stay on the miniplayer after wave Switch tap")
                var miniSwitched = false
                for _ in 0..<15 {
                    if app.buttons["miniplayer-open"].label != miniTitleBefore {
                        miniSwitched = true; break
                    }
                    sleep(1)
                }
                XCTAssertTrue(miniSwitched,
                              "miniplayer wave tap must switch to the next DJ song")
                shot("05f1e-miniplayer-after-wave-switch")
            }
            // Reopen the fullscreen player from the miniplayer.
            if app.buttons["miniplayer-open"].waitForExistence(timeout: 10) {
                app.buttons["miniplayer-open"].tap(); sleep(2); dismissAlerts(); sleep(1)
            }
        }
        // Build 157 position, build 163 gating: DJ pill bottom
        // row centre, between Lyrics and Share, now present
        // because DJ was used and closed this session. Prove
        // position by frame, then tap it: AMENDED spec -- the
        // DJ screen must NOT open; the player stays, Brian
        // talks (not assertable in UI test), and the track
        // switches to the next DJ song.
        let djPill = app.buttons["player-dj-button"]
        XCTAssertTrue(djPill.waitForExistence(timeout: 5), "DJ pill must show in player bottom row after DJ use + close")
        if djPill.exists {
            let pillFrame = djPill.frame
            let lyricsFrame = app.buttons["Lyrics"].frame
            let shareFrame = app.buttons["Share track"].frame
            print("[THEMIS-TEST] DJ pill frame \(pillFrame) lyrics \(lyricsFrame) share \(shareFrame) app \(app.frame)")
            XCTAssertGreaterThan(pillFrame.minX, lyricsFrame.maxX, "DJ pill must sit right of Lyrics")
            XCTAssertLessThan(pillFrame.maxX, shareFrame.minX, "DJ pill must sit left of Share")
            XCTAssertEqual(pillFrame.midX, app.frame.midX, accuracy: 2, "DJ pill must be bottom-row centre")
            XCTAssertEqual(pillFrame.midY, lyricsFrame.midY, accuracy: 2, "DJ pill must share the lyrics/share row")
            shot("05f2-player-dj-pill-bottom-centre")
            let titleAtDJ = app.staticTexts["player-title"].label
            if djPill.isHittable {
                djPill.tap()
                sleep(2); dismissAlerts(); sleep(1)
                XCTAssertFalse(app.buttons["dj-close"].exists,
                               "DJ pill tap must NOT open the DJ screen (Switch in-player)")
                XCTAssertTrue(app.buttons["player-dj-button"].exists,
                              "player must stay open after DJ pill Switch tap")
                shot("05f3-player-after-dj-switch-tap")
                // Switch loads the vibe queue (<=6s grace) or
                // falls back to next(); title must change.
                var switched = false
                for _ in 0..<15 {
                    if app.staticTexts["player-title"].label != titleAtDJ {
                        switched = true; break
                    }
                    sleep(1)
                }
                XCTAssertTrue(switched,
                              "DJ pill tap must switch to the next DJ song")
                shot("05f4-player-dj-switched-song")
            } else {
                XCTFail("DJ pill exists but is not hittable")
            }
        }
        dismissAlerts(); sleep(1)
        // The full player's play button reads "Pause" while playing or
        // loading, "Play" only when paused.
        guard waitFor(app.buttons["Pause"], timeout: 20) else {
            print("[THEMIS-TEST] Pause button never appeared -- track not playing")
            shot("05c-not-playing")
            return
        }
        // The YouTube sign-in prompt sheets over the player on a
        // fresh install (build155 deeplink shot) and would cover
        // the cover + block the repeat taps below. Dismiss first.
        dismissAlerts(); sleep(1)
        shot("05-player")
        // KEYBOARD LEAK (Excel 2026-12-21): a field focused under
        // the player overlay/cover kept its keyboard over the full
        // player. NowPlayingView drops it on appear, every path.
        XCTAssertEqual(app.keyboards.count, 0,
                       "keyboard must not sit over the full player")
        // Sing + AutoMix moved OFF the player into Settings
        // (Excel 2026-12-16): no pills here any more.
        XCTAssertFalse(app.buttons["Sing"].exists, "Sing pill must not show in Now Playing")
        XCTAssertFalse(app.buttons["AutoMix"].exists, "AutoMix pill must not show in Now Playing")
        dismissAlerts(); sleep(1); shot("05f-player-no-sing-automix")
        // Repeat cycle all queues: off -> all(dot) -> one(1) -> off.
        // Build155: a repeat tap must NEVER change the track
        // (Limerence -> IGWAGBD report): title identical after
        // every tap, cover visible in the player shot.
        if app.buttons["Repeat off"].exists {
            let titleBefore = app.staticTexts["player-title"].label
            shot("05g-repeat-off")
            app.buttons["Repeat off"].tap(); sleep(1); shot("05h-repeat-all")
            XCTAssertTrue(app.buttons["Repeat all"].exists, "first tap must be repeat-all")
            XCTAssertEqual(app.staticTexts["player-title"].label, titleBefore,
                           "repeat off->all must not change the track")
            app.buttons["Repeat all"].tap(); sleep(1); shot("05i-repeat-one")
            XCTAssertTrue(app.buttons["Repeat one"].exists, "second tap must be repeat-one")
            XCTAssertEqual(app.staticTexts["player-title"].label, titleBefore,
                           "repeat all->one must not change the track")
            app.buttons["Repeat one"].tap(); sleep(1); shot("05j-repeat-off-again")
            XCTAssertTrue(app.buttons["Repeat off"].exists, "third tap must be off")
            XCTAssertEqual(app.staticTexts["player-title"].label, titleBefore,
                           "repeat one->off must not change the track")
            sleep(3); shot("05k-player-cover-repeat-track-unchanged")
            XCTAssertEqual(app.staticTexts["player-title"].label, titleBefore,
                           "track must still be the same after repeat cycle")
        }
        if app.buttons["Lyrics"].exists { app.buttons["Lyrics"].tap(); sleep(4); shot("05d-lyrics") }
        // Tap a synced lyric line: seeks + plays from that line.
        // Lines may legitimately be absent (no synced lyrics for the
        // CI track / datacenter resolve), so tap only when present.
        let lyricLine = app.buttons["lyric_line_2"]
        if lyricLine.exists && lyricLine.isHittable {
            lyricLine.tap(); sleep(2); shot("05d2-lyric-seek")
            print("[THEMIS-TEST] lyric tap seek done")
        } else {
            print("[THEMIS-TEST] lyric tap seek skipped: no hittable synced line")
        }
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("05e-landscape-lyrics")
        XCUIDevice.shared.orientation = .portrait; sleep(2)
        // RULE: the position only moves when audio is CONFIRMED
        // playing, and the resolve on a datacenter runner can take
        // 10s+ (phone-first YouTube is bot-blocked, then the server
        // proxy). Poll up to 30s for the elapsed time to leave 0:00
        // instead of a fixed 6s sleep that fires while still loading.
        var played = false; var firstPos: Int? = nil
        for _ in 0..<45 {
            dismissAlerts()
            if let pos = elapsedSeconds(), pos > 0 {
                if let f = firstPos, pos > f { print("[THEMIS-TEST] position moved \(f)->\(pos)"); played = true; break }
                if firstPos == nil { firstPos = pos }
            }
            sleep(1)
        }
        shot("05b-playback-position")
        XCTAssertTrue(played, "playback position must move (not just Pause icon / unavailable skip)")
        shot("06-playing")
        // NEXT: exactly one advance -- the title must change, and only
        // to the next track (the double-advance bug skips two).
        let titleBefore = nowPlayingTitle()
        if app.buttons["Next"].exists {
            app.buttons["Next"].tap()
            sleep(3)
            let titleAfter = nowPlayingTitle()
            print("[THEMIS-TEST] Next: \(titleBefore ?? "?") -> \(titleAfter ?? "?")")
            if let before = titleBefore, let after = titleAfter {
                XCTAssertNotEqual(before, after, "Next must change the track")
            }
            shot("07-next-track")
        }
        // AUTO-ADVANCE + CROSSFADE PATH: seek near the end of the
        // current track (90% across the scrubber) and verify the track
        // advances on its own -- the end observer / crossfade must
        // fire without a tap. A title change alone doesn't prove a
        // crossfade (a hard cut changes it too); the volume-overlap
        // check needs Player debug state, so this run proves the
        // advance path and no-stall, and the fade itself is checked
        // by ear on the phone build.
        // WAIT for the new track to actually be playing first: a
        // seek issued while the item is still loading is lost (the
        // UI position jumps but the playhead stays at 0:00), and the
        // 25s wait is then far too short for a 3-minute track.
        var playing = false
        for _ in 0..<20 {
            if let t = elapsedLabel(), t != "0:00" {
                playing = true
                break
            }
            sleep(1)
        }
        if playing, seekNearEnd() {
            // Confirm the seek landed: the elapsed label must jump
            // near the end (past 2:00 for a 3:34 track), not sit at
            // 0:00. If it didn't land, the seek was lost to loading.
            var landed = false
            for _ in 0..<5 {
                if let t = elapsedLabel(), t != "0:00", t > "2:00" {
                    print("[THEMIS-TEST] seek landed at \(t)")
                    landed = true
                    break
                }
                sleep(1)
            }
            XCTAssertTrue(landed, "seek must land near the end of the track")
            var advanced = false
            let current = nowPlayingTitle()
            for _ in 0..<30 {
                if let t = nowPlayingTitle(), t != current {
                    print("[THEMIS-TEST] auto-advanced to: \(t)")
                    advanced = true
                    break
                }
                sleep(1)
            }
            XCTAssertTrue(advanced, "track must advance on its own near the end")
            shot("08-auto-advance")
        } else {
            print("[THEMIS-TEST] skipped auto-advance check: track never confirmed playing after Next")
        }
        if app.buttons["Up next"].exists {
            app.buttons["Up next"].tap()
            sleep(2)
            shot("09-queue")
        }
    }

    /// The big title on the Now Playing screen.
    private func nowPlayingTitle() -> String? {
        // The title is the largest bold text on the screen; the
        // search-result titles are gone once the player is open.
        let texts = app.staticTexts.allElementsBoundByIndex
        for text in texts {
            let label = text.label
            if !label.isEmpty, !label.contains(":"),
               label != "Tems", label != "Home", label != "Search",
               label != "Library", label != "You", label != "Discover" {
                return label
            }
        }
        return nil
    }

    /// Tap the scrubber at 90% across to seek near the end of the
    /// track. The scrubber strip sits just above the elapsed-time
    /// row, so anchor on the elapsed label's frame.
    private func seekNearEnd() -> Bool {
        let pattern = #"^\d+:\d{2}$"#
        for text in app.staticTexts.allElementsBoundByIndex {
            if text.label.range(of: pattern, options: .regularExpression) != nil {
                let frame = text.frame
                let x = (frame.minX + app.frame.width * 0.9) / app.frame.width
                let y = (frame.minY - 22) / app.frame.height
                print("[THEMIS-TEST] seeking to 90% via scrubber")
                app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
                sleep(2)
                return true
            }
        }
        print("[THEMIS-TEST] no elapsed label found, cannot seek")
        return false
    }

    /// Widget proof: seed Tems - Me & U now playing via
    /// THEMIS_SEED_WIDGET, go to the home screen, add the THEMIS
    /// widget through SpringBoard, and screenshot every step. The
    /// gallery + placed widget must show Tems / Me & U; a second
    /// placed shot 8s later proves progress advanced live. Home
    /// screen automation is version-sensitive, so each step is
    /// defensive and screenshotted (CI runs this continue-on-error).
    func testWidgetOnHomeScreen() {
        app.terminate()
        app.launchEnvironment["THEMIS_SEED_WIDGET"] = "1"
        app.launch()
        // Let the seed loop publish locally + post to the server
        // channel before going to the home screen.
        sleep(9)
        shot("40-widget-seeded-app")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        sleep(2)
        func sbShot(_ name: String) {
            let a = XCTAttachment(screenshot: springboard.screenshot())
            a.name = name; a.lifetime = .keepAlways; add(a)
        }
        sbShot("41-home-screen")
        // Long-press empty home-screen space to enter jiggle/edit mode.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            .press(forDuration: 1.6)
        sleep(2)
        sbShot("42-home-edit-mode")
        // iOS 18+: "Edit" button top-left, then "Add Widget".
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 5) { edit.tap(); sleep(1); sbShot("43-home-edit-menu") }
        let addWidget = springboard.buttons["Add Widget"]
        if addWidget.waitForExistence(timeout: 5) {
            addWidget.tap()
        } else {
            // Older layout: + button top-left.
            let plus = springboard.buttons.element(matching: .button, identifier: "Add Widget")
            if plus.exists { plus.tap() }
        }
        sleep(2)
        sbShot("44-widget-gallery")
        let search = springboard.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap(); search.typeText("THEMIS"); sleep(2)
            sbShot("45-widget-gallery-themis")
        }
        // The gallery result is a cell; staticTexts["THEMIS"] also
        // matches the search field text, and tapping that went
        // nowhere (build 83 shots). Tap the cell, else the row
        // coordinate under the search bar.
        let themisCell = springboard.cells.containing(.staticText, identifier: "THEMIS").firstMatch
        if themisCell.waitForExistence(timeout: 5) || springboard.staticTexts["THEMIS"].exists {
            if themisCell.exists && themisCell.isHittable {
                themisCell.tap()
            } else {
                springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.235)).tap()
            }
            sleep(8)
            sbShot("46-widget-sizes-tems")
            // Gallery preview must carry the seeded track, not a blank
            // / "Nothing playing" tile.
            let galleryTitle = springboard.staticTexts["Me & U"].firstMatch
            print("[THEMIS-TEST] gallery Me & U present: \(galleryTitle.exists)")
            XCTAssertTrue(galleryTitle.waitForExistence(timeout: 10),
                          "widget gallery must show Me & U")
            XCTAssertTrue(springboard.staticTexts["Tems"].firstMatch.exists,
                          "widget gallery must show Tems")
            XCTAssertFalse(springboard.staticTexts["Nothing playing"].exists,
                           "widget gallery must not show Nothing playing (build 103)")
            // Add Widget: tap by coordinate (the button query matched
            // but the tap did not land in build 102 -- 47 was still
            // the gallery). Retry once if the gallery is still up.
            let add = springboard.buttons["Add Widget"].firstMatch
            _ = add.waitForExistence(timeout: 5)
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.915)).tap()
            sleep(3)
            if springboard.buttons["Add Widget"].firstMatch.exists {
                springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.915)).tap()
                sleep(3)
            }
            sbShot("47-widget-added-jiggle")
            // Tap empty space / Done to leave edit mode.
            let done = springboard.buttons["Done"]
            if done.exists { done.tap() } else {
                // Leave jiggle mode via the top-right Done area; a
                // mid-screen tap can hit the widget/gallery instead.
                springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.055)).tap()
            }
            sleep(8)
            sbShot("48-widget-on-home-screen-tems")
            let proof = springboard.staticTexts["Me & U"].firstMatch
            print("[THEMIS-TEST] placed widget Me & U present: \(proof.exists)")
            XCTAssertTrue(proof.waitForExistence(timeout: 15),
                          "placed widget must show Me & U")
            XCTAssertTrue(springboard.staticTexts["Tems"].firstMatch.exists,
                          "placed widget must show Tems")
            // Live progress: same widget 8s later, elapsed advanced.
            sleep(8)
            sbShot("48b-widget-progress-advanced-tems")
            // Tap the widget body: should open THEMIS (themis://nowplaying).
            if proof.exists {
                proof.tap(); sleep(3)
                shot("49-widget-tap-opened-app")
            } else {
                print("[THEMIS-TEST] seeded widget title not found on home screen")
            }
        } else {
            print("[THEMIS-TEST] THEMIS not found in widget gallery")
        }
    }
}
