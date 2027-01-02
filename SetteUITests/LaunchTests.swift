import XCTest

@MainActor final class LaunchTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ args: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-sample-library"] + args
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
    }

    private func button(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let item = app.buttons.matching(identifier: id).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), "Missing \(id)", file: file, line: line)
        return item
    }

    private func image(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func drag(_ item: XCUIElement, from: CGFloat, to: CGFloat) {
        let start = item.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        let end = item.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5))
        start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.03)
    }

    private func horizontal(_ element: XCUIElement, from: CGFloat, to: CGFloat) {
        let y = element.frame.midY / app.frame.height
        let first = app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y))
        let last = app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y))
        first.press(forDuration: 0.04, thenDragTo: last, withVelocity: .fast, thenHoldForDuration: 0.08)
    }

    func testFastVerticalDragsScrollOverEpisodeCards() throws {
        launch("-long-feed")
        let heading = app.staticTexts["Keep going"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let top = heading.frame.midY
        let center = app.frame.midY

        // Start on buttons, where a fast first movement used to let the row steal a scroll.
        func flick(_ distance: CGFloat, drift: CGFloat) throws {
            let rows = app.buttons.matching(identifier: "play.episode").allElementsBoundByAccessibilityElement
            let card = try XCTUnwrap(
                rows.filter { abs($0.frame.midY - center) < 140 }
                    .min { abs($0.frame.midY - center) < abs($1.frame.midY - center) })
            let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: drift, dy: distance))
            start.press(forDuration: 0.035, thenDragTo: end, withVelocity: 2400, thenHoldForDuration: 0.28)
        }

        for drift: CGFloat in [0, 30] {
            try flick(-165, drift: drift)
            XCTAssertTrue(!heading.exists || heading.frame.midY < top - 80)
            try flick(210, drift: -drift)
            XCTAssertTrue(heading.waitForExistence(timeout: 4))
            // A slow machine can let go late, so the first flick coasts farther than the second one undoes.
            if heading.frame.midY < top - 12 { try flick(210, drift: -drift) }
            XCTAssertEqual(heading.frame.midY, top, accuracy: 12)
            XCTAssertFalse(app.staticTexts["Next"].exists)
            XCTAssertFalse(app.buttons["mini.open"].exists)
        }
    }

    func testSwipesMoveAndUndo() {
        launch()
        // Three keys come up. All the way does the first one.
        horizontal(button("play.episode"), from: 0.35, to: 0.65)
        XCTAssertTrue(button("swipe.Play next").isHittable)
        XCTAssertTrue(app.buttons["swipe.Open show"].exists)
        image("Keys under a row")
        button("swipe.Bottom of Next").tap()
        XCTAssertTrue(app.staticTexts["Added to Next"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["swipe.Play next"].exists)
        button("Undo").tap()
        horizontal(button("play.episode"), from: 0.1, to: 0.97)
        XCTAssertTrue(app.staticTexts["Playing next"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Next"].exists)
        horizontal(button("play.episode"), from: 0.83, to: 0.19)
        XCTAssertTrue(app.staticTexts["Out of Next"].waitForExistence(timeout: 3))
        button("Undo").tap()
        XCTAssertTrue(app.staticTexts["Next"].waitForExistence(timeout: 3))
        button("tab.Discover").tap()
        horizontal(button("Try it"), from: 0.1, to: 0.97)
        XCTAssertTrue(app.staticTexts["Playing next"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["mini.open"].exists)
        button("Undo").tap()
        horizontal(button("Try it"), from: 0.86, to: 0.24)
        XCTAssertTrue(app.staticTexts["Skipped"].waitForExistence(timeout: 3))
        button("Undo").tap()
        XCTAssertTrue(app.staticTexts["After the Storm"].waitForExistence(timeout: 3))
    }

    /// The third key opens the show, also when it’s one he doesn’t have.
    func testAShowFromDiscoverOpens() {
        launch("-show-discover")
        horizontal(button("Try it"), from: 0.35, to: 0.65)
        image("Keys on Discover")
        button("swipe.Open show").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(button("show.follow").isHittable)
        XCTAssertTrue(button("play.episode").isHittable)
        image("A show from Discover")
        horizontal(button("play.episode"), from: 0.35, to: 0.65)
        button("swipe.Bottom of Next").tap()
        XCTAssertTrue(app.staticTexts["Added to Next"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(button("Try it").isHittable)
        button("tab.Feed").tap()
        let added = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'The disappearing dunes'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5))
        image("It went into Next")
    }

    func testChangingTapesAndWinding() throws {
        launch("-show-player")
        let tape = button("player.tape")
        let first = tape.label
        tape.tap()
        XCTAssertEqual(button("transport.play").label, "Play")
        let initialTime = tape.value as? String
        func drag(from: CGVector, to: CGVector) {
            tape.coordinate(withNormalizedOffset: from).press(
                forDuration: 0.06, thenDragTo: tape.coordinate(withNormalizedOffset: to), withVelocity: .slow,
                thenHoldForDuration: 0.03)
        }
        // Not far enough for the catch, so the glass falls shut on the same tape.
        drag(from: CGVector(dx: 0.7, dy: 0.5), to: CGVector(dx: 0.48, dy: 0.5))
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(tape.label, first)
        XCTAssertFalse(app.scrollViews["player.notes.scroll"].exists)
        // Only the wheels wind it.
        drag(from: CGVector(dx: 0.48, dy: 0.3), to: CGVector(dx: 0.48, dy: 0.7))
        XCTAssertNotEqual(tape.value as? String, initialTime)
        XCTAssertEqual(button("transport.play").label, "Play")
        // A slip of the thumb can be undone.
        button("player.back").tap()
        XCTAssertEqual(tape.value as? String, initialTime)
        tape.swipeLeft()
        XCTAssertTrue(
            tape.wait(for: \.label, toEqual: "Common Ground, What happens after the tide goes out?", timeout: 4))
        XCTAssertEqual(button("transport.play").label, "Play")
        image("Second tape")
        // Up or down anywhere else puts the player away.
        Thread.sleep(forTimeInterval: 1.6)
        drag(from: CGVector(dx: 0.9, dy: 0.25), to: CGVector(dx: 0.9, dy: 0.65))
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(button("Episodes").isSelected)
        XCTAssertTrue(button("mini.open").exists)
    }

    func testTheRecorderComesUpFromBehindTheTabs() {
        launch("-show-player")
        let tape = button("player.tape")
        func pull(_ item: XCUIElement, x: CGFloat, by distance: CGFloat) {
            let start = item.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: .slow,
                thenHoldForDuration: 0.4)
        }
        // Let go too soon, and it falls back into place.
        pull(tape, x: 0.93, by: 60)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(tape.exists)
        pull(tape, x: 0.93, by: 220)
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        image("Recorder behind the tabs")
        let bar = button("mini.open")
        pull(bar, x: 0.5, by: -95)
        // It falls back behind the tabs, and stays there.
        image("After a short pull")
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(tape.exists)
        pull(bar, x: 0.5, by: -320)
        XCTAssertTrue(tape.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(button("transport.play").isHittable)
        // Up works as well as down, from the speaker too.
        pull(button("player.time"), x: -2, by: 200)
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        bar.tap()
        XCTAssertTrue(tape.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        pull(tape, x: 0.93, by: -220)
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(bar.isHittable)
    }

    func testSnappingTheTabKeepsAShow() {
        launch("-show-question")
        let tab = button("player.keep")
        XCTAssertTrue(app.staticTexts["Keep this show?"].exists)
        Thread.sleep(forTimeInterval: 0.8)
        image("Keep this show")
        tab.tap()
        XCTAssertTrue(app.staticTexts["It’s a keeper."].waitForExistence(timeout: 3))
        image("Keeper")
        XCTAssertTrue(app.staticTexts["Keeping After the Storm"].waitForExistence(timeout: 3))
        image("Before undo")
        // XCTest takes the button for as large as the player, and would tap the tape.
        XCTAssertTrue(app.buttons["Undo"].exists)
        let message = app.staticTexts["Keeping After the Storm"].frame
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.875, dy: message.midY / app.frame.height)).tap()
        image("After undo")
        // Without an answer, the Feed asks.
        Thread.sleep(forTimeInterval: 2.5)
        button("transport.Eject").tap()
        Thread.sleep(forTimeInterval: 1)
        image("Feed after undo")
        button("feed.keep").tap()
        XCTAssertTrue(app.staticTexts["Keeping After the Storm"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["feed.keep"].exists)
        button("Shows").tap()
        let row = app.buttons.matching(identifier: "shows.row").matching(
            NSPredicate(format: "label CONTAINS %@", "After the Storm"))
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 5))
    }

    /// Only when it’s being filmed. The film is cut where these lines say.
    func testTheMovesForTheFilm() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FILM"] != nil)
        func film(_ name: String, _ length: Double = 3) {
            print("small tape film", name, Date.now.timeIntervalSince1970, length)
        }
        launch("-openTapeCase", "YES")
        let row = button("play.case")
        row.tap()
        let tape = button("player.tape")
        Thread.sleep(forTimeInterval: 3)
        film("turns-over")
        tape.swipeRight()
        Thread.sleep(forTimeInterval: 1.5)
        film("turns-back")
        app.scrollViews["player.notes.scroll"].swipeRight()
        Thread.sleep(forTimeInterval: 1.5)
        func down() {
            let start = tape.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.3))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 260)), withVelocity: .default,
                thenHoldForDuration: 0)
            XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        }
        film("down")
        down()
        Thread.sleep(forTimeInterval: 1)
        film("up-from-the-bar")
        button("mini.open").tap()
        XCTAssertTrue(tape.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        down()
        Thread.sleep(forTimeInterval: 1)
        film("same-row")
        row.tap()
        XCTAssertTrue(tape.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        film("eject", 4)
        button("transport.Eject").tap()
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        film("out-of-its-case", 4)
        row.tap()
        XCTAssertTrue(tape.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        app.terminate()
        film("launch", 6)
        launch("-show-player", "-rush")
        Thread.sleep(forTimeInterval: 2)
        film("past-the-ads", 2.5)
        Thread.sleep(forTimeInterval: 3)
    }

    func testPicturesOfTheRecorderOnItsWay() {
        for place in ["0.97", "0.85", "0.65", "0.4", "0.15", "-0.3"] {
            launch("-recorder", place)
            XCTAssertTrue(app.staticTexts["Keep going"].firstMatch.waitForExistence(timeout: 8))
            Thread.sleep(forTimeInterval: 0.5)
            image("Recorder at \(place)")
        }
    }

    func testSliderWindsBothWaysWhilePaused() {
        launch("-show-player")
        let play = button("transport.play")
        play.tap()
        let time = button("player.time")
        time.tap()
        let slider = app.sliders["Position"]
        XCTAssertTrue(slider.waitForExistence(timeout: 4))
        slider.adjust(toNormalizedSliderPosition: 0.75)
        let later = time.label
        slider.adjust(toNormalizedSliderPosition: 0.25)
        XCTAssertNotEqual(time.label, later)
        XCTAssertEqual(play.label, "Play")
    }

    func testBackgroundPlayback() async throws {
        launch("-show-player")
        button("player.time").tap()
        let was = button("player.time").label
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6))
        try await Task.sleep(for: .seconds(4))
        app.activate()
        XCTAssertEqual(button("transport.play").label, "Pause")
        button("transport.play").tap()
        let now = button("player.time").label
        XCTAssertNotEqual(was, now)
    }

    func testOpeningShowsAndEpisodes() {
        launch()
        // A tap on the show’s name plays the episode, like a tap anywhere else in the row.
        let name = app.staticTexts["Sounding Lines"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        image("Feed")
        name.tap()
        let tape = button("player.tape")
        XCTAssertTrue(tape.label.contains("Sounding Lines"))
        button("transport.Eject").tap()
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        // The show is a long press away.
        button("play.episode").press(forDuration: 1.1)
        button("Open show").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transport.play"].exists)
        image("Show")
        app.navigationBars.buttons.firstMatch.tap()
        button("Shows").tap()
        let layout = button("shows.layout")
        let firstLayout = layout.label
        image("Show library")
        layout.tap()
        XCTAssertNotEqual(layout.label, firstLayout)
        XCTAssertTrue(button("shows.row").isHittable)
        layout.tap()
        XCTAssertEqual(layout.label, firstLayout)
        button("shows.row").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        button("play.episode").tap()
        button("transport.play").tap()
        button("transport.Eject").tap()
        // Back where it was opened.
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(app.textFields["Find an episode"].isHittable)
        XCTAssertTrue(button("mini.toggle").label.contains("Play"))
    }

    func testNotesSpeedAndEject() throws {
        launch("-show-player")
        let play = button("transport.play")
        XCTAssertEqual(play.label, "Pause")
        image("Player")
        play.tap()
        let time = button("player.time")
        time.tap()
        let a = time.label
        button("transport.Forward 30 seconds").tap()
        XCTAssertNotEqual(time.label, a)
        button("transport.Back 15 seconds").tap()
        let paused = time.label
        button("player.tape").swipeRight()
        let notes = app.scrollViews["player.notes.scroll"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        notes.swipeUp()
        XCTAssertEqual(time.label, paused)
        image("Notes")
        button("transport.Playback settings").tap()
        let wheel = app.descendants(matching: .any)["speed.wheel"]
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        drag(wheel, from: 0.3, to: 0.6)
        XCTAssertNotEqual(wheel.value as? String, "1×")
        image("Speed")
        drag(wheel, from: 0.7, to: 0.15)
        button("speed.reset").tap()
        XCTAssertEqual(wheel.value as? String, "1×")
        button("Done").tap()
        XCTAssertEqual(button("player.time").label, paused)
        XCTAssertTrue(notes.exists)
        button("player.show").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        // A tap while the page is still sliding away gets lost.
        XCTAssertTrue(app.textFields["Find an episode"].wait(for: \.exists, toEqual: false, timeout: 8))
        XCTAssertTrue(notes.waitForExistence(timeout: 4))
        notes.swipeRight()
        XCTAssertTrue(notes.wait(for: \.exists, toEqual: false, timeout: 8))
        XCTAssertTrue(button("player.tape").exists)
        button("transport.Eject").tap()
        XCTAssertTrue(button("Episodes").isSelected)
        image("Paused mini")
        button("mini.open").tap()
        XCTAssertEqual(button("transport.play").label, "Play")
        button("player.time").tap()
        XCTAssertEqual(button("player.time").label, paused)
    }

    func testFeedPlaybackAndMotionControls() {
        launch("-openTapeCase", "YES")
        let cover = button("play.case")
        XCTAssertGreaterThan(cover.frame.width, cover.frame.height)
        let title = cover.label
        cover.tap()
        XCTAssertTrue(button("player.tape").label.contains(String(title.dropFirst("Play ".count))))
        button("transport.Playback settings").tap()
        let menu = app.descendants(matching: .any).matching(identifier: "settings.motion").firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(app.switches["settings.case"].exists)
        XCTAssertTrue(app.switches["settings.ads"].exists)
        image("Motion controls")
        menu.tap()
        for name in ["Tape drawer", "Flip changer", "Original"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 3))
        }
        button("Twin decks").tap()
        button("Done").tap()
        XCTAssertTrue(button("player.tape").exists)
        button("transport.Eject").tap()
        XCTAssertTrue(button("Episodes").isSelected)
        XCTAssertEqual(button("play.case").label, title)
        // A tape that comes out stops.
        XCTAssertEqual(button("mini.toggle").label, "Play")
        image("Returned case")
        let key = button("mini.toggle")
        print("small tape key", key.frame, key.isHittable, button("mini.open").frame)
        key.tap()
        image("After the key")
        XCTAssertTrue(key.wait(for: \.label, toEqual: "Pause", timeout: 4))
        key.tap()
        XCTAssertTrue(key.wait(for: \.label, toEqual: "Play", timeout: 4))
    }

    func testDiscoverPlaybackReturnsToTheSameRecommendation() {
        launch("-show-discover", "-openTapeCase", "YES")
        let choice = button("discover.play")
        let title = choice.label
        choice.tap()
        let tape = button("player.tape")
        let first = tape.label
        XCTAssertTrue(first.contains("The disappearing dunes"))
        tape.swipeLeft()
        XCTAssertTrue(tape.wait(for: \.label, toEqual: "Sounding Lines, A night aboard the last lightship", timeout: 4))
        button("transport.Eject").tap()
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        let discover = button("tab.Discover")
        XCTAssertTrue(discover.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(discover.isSelected)
        XCTAssertEqual(button("discover.play").label, title)
        XCTAssertTrue(button("Try it").exists)
        button("discover.remix").tap()
        XCTAssertTrue(
            button("discover.play").wait(for: \.label, toEqual: "Play A print made from rain", timeout: 5))
        image("Remixed")
    }

    func testFiltersAndDiscover() {
        launch("-show-filter")
        button("Any").tap()
        image("Filter")
        button("play.case").tap()
        let tape = button("player.tape")
        XCTAssertTrue(tape.label.contains("The Fifth Window"))
        // The keys enter the accessibility tree partway through the pan.
        XCTAssertTrue(button("transport.play").wait(for: \.isHittable, toEqual: true, timeout: 5))
        Thread.sleep(forTimeInterval: 1.4)
        button("transport.Eject").tap()
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(button("tab.Filter").isSelected)
        XCTAssertEqual(button("mini.toggle").label, "Play")
        button("tab.Discover").tap()
        let trial = button("Try it")
        image("Discover")
        trial.tap()
        XCTAssertTrue(app.staticTexts["Added to Next"].waitForExistence(timeout: 4))
        button("Undo").tap()
        XCTAssertTrue(app.buttons["Try it"].waitForExistence(timeout: 5))
        horizontal(button("Try it"), from: 0.86, to: 0.24)
        XCTAssertTrue(app.staticTexts["Skipped"].waitForExistence(timeout: 4))
        button("mini.open").tap()
        button("transport.Eject").tap()
        XCTAssertTrue(tape.wait(for: \.exists, toEqual: false, timeout: 5))
        XCTAssertTrue(button("tab.Discover").isSelected)
        XCTAssertEqual(button("mini.toggle").label, "Play")
    }
}
