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
        horizontal(button("play.episode"), from: 0.35, to: 0.75)
        XCTAssertTrue(app.staticTexts["Playing next"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Next"].exists)
        horizontal(button("play.episode"), from: 0.83, to: 0.19)
        XCTAssertTrue(app.staticTexts["Out of Next"].waitForExistence(timeout: 3))
        button("Undo").tap()
        XCTAssertTrue(app.staticTexts["Next"].waitForExistence(timeout: 3))
        button("tab.Discover").tap()
        horizontal(button("Try it"), from: 0.23, to: 0.9)
        XCTAssertTrue(app.staticTexts["One episode added to Feed"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["mini.open"].exists)
        button("Undo").tap()
        horizontal(button("Try it"), from: 0.86, to: 0.24)
        XCTAssertTrue(app.staticTexts["Skipped"].waitForExistence(timeout: 3))
        button("Undo").tap()
        XCTAssertTrue(app.staticTexts["After the Storm"].waitForExistence(timeout: 3))
    }

    func testChangingTapesAndWinding() throws {
        launch("-show-player")
        let tape = button("player.tape")
        let first = tape.label
        tape.tap()
        XCTAssertEqual(button("transport.play").label, "Play")
        let initialTime = tape.value as? String
        tape.swipeLeft()
        XCTAssertTrue(
            tape.wait(for: \.label, toEqual: "Common Ground, What happens after the tide goes out?", timeout: 4))
        XCTAssertEqual(button("transport.play").label, "Play")
        image("Second tape")
        // The door has to close before the next change.
        XCTAssertTrue(button("player.notes").waitForExistence(timeout: 2))
        Thread.sleep(forTimeInterval: 1.4)
        tape.swipeRight()
        XCTAssertTrue(tape.wait(for: \.label, toEqual: first, timeout: 4))
        XCTAssertEqual(tape.value as? String, initialTime)
        Thread.sleep(forTimeInterval: 1.4)
        let start = tape.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = tape.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.03)
        XCTAssertNotEqual(tape.value as? String, initialTime)
        XCTAssertEqual(button("transport.play").label, "Play")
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
        let showButton = button("open.show")
        image("Feed")
        showButton.tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["transport.play"].exists)
        image("Show")
        app.navigationBars.buttons.firstMatch.tap()
        button("Shows").tap()
        button("shows.row").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        button("play.episode").tap()
        button("transport.play").tap()
        button("transport.Eject to Feed").tap()
        XCTAssertTrue(button("Episodes").isSelected)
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
        button("player.notes").tap()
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
        XCTAssertEqual(button("player.notes").label, "Turn the tape back over")
        button("player.show").tap()
        XCTAssertTrue(app.textFields["Find an episode"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        // A tap while the page is still sliding away gets lost.
        XCTAssertTrue(app.textFields["Find an episode"].wait(for: \.exists, toEqual: false, timeout: 8))
        button("player.notes").tap()
        XCTAssertTrue(notes.wait(for: \.exists, toEqual: false, timeout: 8))
        XCTAssertTrue(button("player.tape").exists)
        button("transport.Eject to Feed").tap()
        XCTAssertTrue(button("Episodes").isSelected)
        image("Paused mini")
        button("mini.open").tap()
        XCTAssertEqual(button("transport.play").label, "Play")
        button("player.time").tap()
        XCTAssertEqual(button("player.time").label, paused)
    }

    func testFiltersAndDiscover() {
        launch("-show-filter")
        button("Any").tap()
        image("Filter")
        button("play.episode").tap()
        button("transport.Eject to Feed").tap()
        XCTAssertTrue(button("Episodes").isSelected)
        XCTAssertEqual(button("mini.toggle").label, "Pause")
        button("tab.Discover").tap()
        let trial = button("Try it")
        image("Discover")
        trial.tap()
        XCTAssertTrue(app.staticTexts["One episode added to Feed"].waitForExistence(timeout: 4))
        button("Undo").tap()
        XCTAssertTrue(app.buttons["Try it"].waitForExistence(timeout: 5))
        horizontal(button("Try it"), from: 0.86, to: 0.24)
        XCTAssertTrue(app.staticTexts["Skipped"].waitForExistence(timeout: 4))
        button("mini.open").tap()
        button("transport.Eject to Feed").tap()
        XCTAssertTrue(button("Episodes").isSelected)
        XCTAssertEqual(button("mini.toggle").label, "Pause")
    }
}
