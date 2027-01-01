import AVFoundation
import MediaPlayer
import SwiftUI
import XCTest

@testable import Sette

final class PlaybackTests: XCTestCase {
    func testDoorReleasesBeforeLiftAndLatchesAfterSeating() {
        let released = TapeMotion.frame(.swap, at: 0.22)
        XCTAssertEqual(released.open, 1)
        XCTAssertEqual(released.lift, 0.25, accuracy: 0.001)
        XCTAssertTrue(released.outgoing)
        let empty = TapeMotion.frame(.swap, at: 0.45)
        XCTAssertFalse(empty.outgoing)
        XCTAssertGreaterThan(empty.lift, 1.4)
        let caught = TapeMotion.frame(.swap, at: 0.70)
        XCTAssertEqual(caught.open, 1)
        XCTAssertEqual(caught.lift, 0.25, accuracy: 0.02)
        let closed = TapeMotion.frame(.swap, at: 1)
        XCTAssertEqual(closed.open, 0)
        XCTAssertEqual(closed.lift, 0, accuracy: 0.001)
        XCTAssertGreaterThan(TapeMotion.frame(.eject, at: 1).lift, 1.4)
    }

    /// The feed’s tapes are pictures. Each is drawn once, and only kept once it has its cover.
    @MainActor func testSmallTapesAreDrawnOnceAndKept() async throws {
        let paints: [UIColor] = [.systemTeal, .systemRed, .systemIndigo, .black, .white, .systemYellow]
        let covers = paints.map { paint in
            let setup = UIGraphicsImageRendererFormat()
            setup.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: setup).image { c in
                paint.setFill()
                c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
                UIColor.gray.setFill()
                c.fill(CGRect(x: 60, y: 200, width: 390, height: 120))
            }
        }
        var slowest = Duration.zero
        for (index, cover) in covers.enumerated() {
            let show = Podcast(id: "small-\(index)", title: "Small \(index)", artwork: "https://example.org/a.jpg")
            let key = UUID().uuidString
            let bare = await TapeShelf.draw(show, cover: nil, fill: nil, pixels: 294, key: key)
            XCTAssertNotNil(bare)
            XCTAssertNil(TapeShelf.cached(key))
            let began = ContinuousClock.now
            let drawn = await TapeShelf.draw(show, cover: cover, fill: nil, pixels: 294, key: key)
            slowest = max(slowest, began.duration(to: .now))
            let image = try XCTUnwrap(drawn)
            XCTAssertEqual(image.size.width * image.scale, 294, accuracy: 1)
            XCTAssertEqual(image.size.height * image.scale, 294 * 252.5 / 400, accuracy: 1)
            XCTAssertNotNil(TapeShelf.cached(key))
        }
        print("small tape, slowest:", slowest)
    }

    func testFirstTapeDropsIntoAnOpenDeck() {
        for t in [0, 0.2, 0.32] {
            let waiting = TapeMotion.frame(.insert, at: t)
            XCTAssertEqual(waiting.open, 1)
            XCTAssertGreaterThan(waiting.lift, 1.4)
            XCTAssertFalse(waiting.outgoing)
        }
        let closed = TapeMotion.frame(.insert, at: 1)
        XCTAssertEqual(closed.open, 0)
        XCTAssertEqual(closed.lift, 0, accuracy: 0.001)
    }

    func testTopSurfaceStaysAttachedAndTapeLeavesTheScreen() {
        let cleared = TapeHinge(size: CGSize(width: 900, height: 528), motion: .frame(.swap, at: 0.45))
        let tail = CGPoint(x: 0, y: 505 * 0.987).applying(cleared.projection(.face))
        XCTAssertLessThan(tail.y, -50)
        for t in [0.22, 0.70] {
            let hinge = TapeHinge(size: CGSize(width: 900, height: 528), motion: .frame(.swap, at: t))
            for x in [0, hinge.cassetteWidth] {
                let edge = CGPoint(x: x, y: 0).applying(hinge.projection(.face))
                let rim = CGPoint(x: x, y: hinge.spineDepth).applying(hinge.projection(.spine))
                let back = CGPoint(x: x, y: 0).applying(hinge.projection(.spine))
                XCTAssertEqual(edge.x, rim.x, accuracy: 0.01)
                XCTAssertEqual(edge.y, rim.y, accuracy: 0.01)
                XCTAssertGreaterThan(rim.y - back.y, 40)
                XCTAssertGreaterThan(back.y, 0)
            }
        }
    }

    func testTurningTapeStaysInOnePiece() {
        let box = TapeBox(size: CGSize(width: 300, height: 475))
        // Face on, either side fills the frame exactly.
        for (side, angle) in [(TapeBox.Side.front, 0.0), (.back, 180.0)] {
            for corner in [CGPoint.zero, CGPoint(x: 300, y: 475)] {
                let moved = corner.applying(box.projection(side, at: angle))
                XCTAssertEqual(moved.x, corner.x, accuracy: 0.01)
                XCTAssertEqual(moved.y, corner.y, accuracy: 0.01)
            }
        }
        // The edge joins the front on one side and the back on the other all the way round.
        for angle in [20.0, 60, 90, 120, 160] {
            for y in [0.0, 475] {
                let front = CGPoint(x: 0, y: y).applying(box.projection(.front, at: angle))
                let near = CGPoint(x: box.depth, y: y).applying(box.projection(.edge, at: angle))
                let back = CGPoint(x: 300, y: y).applying(box.projection(.back, at: angle))
                let far = CGPoint(x: 0, y: y).applying(box.projection(.edge, at: angle))
                XCTAssertEqual(front.x, near.x, accuracy: 0.01)
                XCTAssertEqual(front.y, near.y, accuracy: 0.01)
                XCTAssertEqual(back.x, far.x, accuracy: 0.01)
                XCTAssertEqual(back.y, far.y, accuracy: 0.01)
                XCTAssertGreaterThan(near.x, far.x)
            }
            XCTAssertNotEqual(TapeBox.shows(.front, at: angle), TapeBox.shows(.back, at: angle))
        }
    }

    func testReelsStopWhereTheyAre() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        var clock = ReelClock(fraction: 0.5, since: start, running: true)
        // Paused 0.4 s after the last report. The player reports a hair less.
        let pause = start.addingTimeInterval(0.4)
        let shown = clock.shown(at: pause, speed: 1, duration: 1000)
        XCTAssertEqual(shown, 0.5004, accuracy: 1e-9)
        clock.hear(0.50036, at: pause, speed: 1, duration: 1000)
        clock.run(false, at: pause, speed: 1, duration: 1000)
        XCTAssertEqual(clock.shown(at: pause.addingTimeInterval(9), speed: 1, duration: 1000), shown, accuracy: 1e-5)
        let held = clock.fraction
        clock.hear(0.5003, at: pause.addingTimeInterval(1), speed: 1, duration: 1000)
        XCTAssertEqual(clock.fraction, held)
        clock.run(true, at: pause.addingTimeInterval(9), speed: 1, duration: 1000)
        XCTAssertEqual(clock.shown(at: pause.addingTimeInterval(9), speed: 1, duration: 1000), held, accuracy: 1e-9)
        // A real move lands at once.
        clock.hear(0.7, at: pause.addingTimeInterval(10), speed: 1, duration: 1000)
        XCTAssertEqual(clock.fraction, 0.7)
    }

    @MainActor func testEveryDeckSoundIsInTheApp() throws {
        for cue in DeckSounds.Cue.allCases {
            let url = try XCTUnwrap(cue.url, cue.rawValue)
            XCTAssertGreaterThan(try AVAudioPlayer(contentsOf: url).duration, 0.1, cue.rawValue)
        }
        // The change is mixed to the door animation.
        let change = try AVAudioPlayer(contentsOf: XCTUnwrap(DeckSounds.Cue.change.url)).duration
        XCTAssertEqual(change, TapeMotion.Change.swap.duration, accuracy: 0.2)
        let insert = try AVAudioPlayer(contentsOf: XCTUnwrap(DeckSounds.Cue.insert.url)).duration
        XCTAssertEqual(insert, TapeMotion.Change.insert.duration, accuracy: 0.2)
    }

    func testTapeWindsAlongAndChangesAcross() {
        let down = CGSize(width: 8, height: 60)
        let across = CGSize(width: -60, height: 12)
        let stroke = TapeStroke(delta: down, start: 0, position: 40)
        XCTAssertEqual(stroke.axis, .seek)
        XCTAssertEqual(stroke.seek(distance: 60, span: 350, duration: 100, end: 0.15), 70)
        XCTAssertEqual(stroke.seek(distance: -60, span: 350, duration: 100, end: 0.12), 25)
        XCTAssertEqual(stroke.seek(distance: 360, span: 350, duration: 100, end: 0.4), 100)
        XCTAssertEqual(stroke.seek(distance: -240, span: 350, duration: 100, end: 0.4), 0)
        XCTAssertEqual(TapeStroke(delta: across, start: 0, position: 40).axis, .change)
    }

    @MainActor func testEveryHandFitsTheStrip() {
        let box = CGSize(width: 398, height: 84)
        for hand in TapeStyle.hands {
            XCTAssertNotNil(UIFont(name: hand.font, size: 20), hand.font)
            let long = Lettering.size(
                "How a 1,000-Year-Old Tapestry Took London by Storm (Encore)", hand: hand, in: box)
            XCTAssertGreaterThanOrEqual(long, 21, hand.font)
            XCTAssertEqual(Lettering.size("Breath", hand: hand, in: box), hand.size)
        }
    }

    func testShowsKeepTheirTapes() {
        let ids = (0..<200).map { "show-\($0)" }
        let shells = ids.map { TapeStyle.shell(Podcast(id: $0, title: $0, color: "#3399CC")) }
        // A show that is added again gets a new ID. It should still get its old tape.
        XCTAssertEqual(shells, ids.map { TapeStyle.shell(Podcast(id: UUID().uuidString, title: $0, color: "#3399CC")) })
        var black = 0
        var solid = 0
        var clear = 0
        for shell in shells {
            switch shell {
            case .black: black += 1
            case .solid: solid += 1
            case .clear: clear += 1
            }
        }
        XCTAssertGreaterThan(min(black, solid, clear), 20)
        XCTAssertEqual(Set(ids.map { TapeStyle.hand(Podcast(id: $0, title: $0)).font }).count, 5)
    }

    func testTimesInNotesBecomeLinks() {
        let notes = "00:00 Intro\n4:10 Tides\n1:02:30 Credits\nAired at 99:99, ratio 1:2, past 2:30:00"
        let found = NoteWriting.times(in: notes, duration: 4000).map(\.seconds)
        XCTAssertEqual(found, [0, 250, 3750])
        XCTAssertEqual(NoteWriting.times(in: notes, duration: 0).count, 0)
        let text = NoteWriting.attributed(notes, duration: 4000, size: 19, pitch: 27)
        let link = text.attribute(.link, at: 12, effectiveRange: nil) as? URL
        XCTAssertEqual(link.flatMap(NoteWriting.time(in:)), 250)
    }

    func testLinkedWordsReplaceAddresses() {
        let html = "<p>Read <a href=\"https://example.com/a?b=1&amp;c=2\">The <b>Fall</b></a> and https://example.org today.</p>"
        let (text, links) = NoteWriting.links(in: html)
        XCTAssertEqual(text, "Read The Fall and https://example.org today.")
        XCTAssertEqual(links.map(\.url.absoluteString), ["https://example.com/a?b=1&c=2"])
        XCTAssertEqual((text as NSString).substring(with: links[0].range), "The Fall")
        let written = NoteWriting.attributed(html, duration: 0, size: 19, pitch: 27)
        XCTAssertNotNil(written.attribute(.link, at: 20, effectiveRange: nil))
    }

    @MainActor func testLocalPlaybackSeekSpeedPauseAndResume() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.silence(url: url, seconds: 90)
        let deck = Deck()
        defer { deck.disconnect() }
        let show = Podcast(id: "local", title: "Field Notes")
        let episode = Episode(
            id: "blank", showID: show.id, title: "Room Tone", published: 1, duration: 90, position: 18)
        deck.load(episode, show: show, source: url)
        for _ in 0..<40 where deck.position < 18.2 {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertNil(deck.failure)
        XCTAssertGreaterThan(deck.position, 18)
        XCTAssertLessThan(deck.position, 24)
        deck.pause()
        let old = deck.position
        deck.skip(-15)
        XCTAssertEqual(deck.position, old - 15, accuracy: 0.01)
        deck.skip(30)
        XCTAssertEqual(deck.position, old + 15, accuracy: 0.01)
        deck.changeSpeed(1.6)
        XCTAssertEqual(deck.speed, 1.6)
        XCTAssertEqual(deck.remaining, (90 - old - 15) / 1.6, accuracy: 0.05)
        let paused = deck.position
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(deck.position, paused)
        let info = try XCTUnwrap(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(info[MPMediaItemPropertyTitle] as? String, episode.title)
        XCTAssertEqual(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double, 0)
        deck.play()
        try await Task.sleep(for: .seconds(1.6))
        XCTAssertGreaterThan(deck.position, paused + 1)
        // A hand on the tape: quiet, but still set to play.
        deck.hold()
        try await Task.sleep(for: .milliseconds(200))
        let held = deck.position
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertEqual(deck.position, held)
        XCTAssertTrue(deck.playing)
        deck.seek(to: 60)
        deck.letGo()
        for _ in 0..<40 where deck.position < 60.3 {
            try await Task.sleep(for: .milliseconds(150))
        }
        XCTAssertGreaterThan(deck.position, 60)
        XCTAssertLessThan(deck.position, 68)
        // Letting go of a paused tape leaves it paused.
        deck.pause()
        deck.hold()
        deck.seek(to: 20)
        deck.letGo()
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(deck.position, 20, accuracy: 0.01)
        XCTAssertFalse(deck.playing)
        deck.seek(to: -5)
        XCTAssertEqual(deck.position, 0)
    }

    @MainActor func testAdsAreJumpedOver() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.silence(url: url, seconds: 300)
        let deck = Deck()
        deck.skipsAds = true
        defer { deck.disconnect() }
        var show = Podcast(id: "local", title: "Field Notes")
        show.intro = 10
        let episode = Episode(id: "ads", showID: show.id, title: "Room Tone", published: 1, duration: 300)
        let opening = AdBreak(start: 0, end: 30)
        let middle = AdBreak(start: 100, end: 160)
        let last = AdBreak(start: 280, end: 300)
        func wait(_ reached: () -> Bool) async throws {
            for _ in 0..<60 where !reached() { try await Task.sleep(for: .milliseconds(150)) }
        }

        // The intro is counted from the top of the show.
        deck.load(episode, show: show, source: url)
        deck.setAds([opening, middle, last], length: 300, for: "ads")
        try await wait { deck.position > 40.2 }
        XCTAssertEqual(deck.position, 42, accuracy: 2)
        XCTAssertEqual(deck.skipped, opening)
        XCTAssertEqual(deck.listening(after: 40), 180, accuracy: 0.01)

        // Play into a break.
        deck.seek(to: 98.8)
        try await wait { deck.position > 160 }
        XCTAssertEqual(deck.position, 161, accuracy: 2)
        XCTAssertEqual(deck.skipped, middle)
        deck.pause()

        // Back and forward count only the show.
        let past = deck.position - 160
        deck.skip(-15)
        XCTAssertEqual(deck.position, 85 + past, accuracy: 0.01)
        deck.skip(30)
        XCTAssertEqual(deck.position, 175 + past, accuracy: 0.01)
        // Winding into a break lands on the near side of the show.
        deck.seek(to: 130)
        XCTAssertEqual(deck.position, 95)
        deck.seek(to: 130)
        XCTAssertEqual(deck.position, 160)
        // Times in the notes don’t know about the ads.
        XCTAssertEqual(deck.spot(atShowTime: 20), 50)
        XCTAssertEqual(deck.spot(atShowTime: 90), 180)

        // The way back.
        deck.seek(to: 99)
        deck.play()
        try await wait { deck.position > 160 }
        deck.playSkipped()
        try await wait { deck.position < 160 && deck.position > 100.8 }
        XCTAssertEqual(deck.position, 102, accuracy: 2)
        XCTAssertNil(deck.skipped)

        // Only ads are left, so that’s the end.
        var ended = false
        deck.onEnd = { _, autoplay in ended = autoplay }
        deck.seek(to: 279)
        try await wait { ended }
        XCTAssertTrue(ended)
        XCTAssertEqual(deck.episode?.completed, true)
    }

    @MainActor func testAdsFromAnotherFileAreIgnored() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.silence(url: url, seconds: 60)
        let deck = Deck()
        deck.skipsAds = true
        defer { deck.disconnect() }
        let show = Podcast(id: "local", title: "Field Notes")
        let episode = Episode(id: "late", showID: show.id, title: "Room Tone", published: 1, duration: 60, position: 9)
        // The address comes later, and so does the sound.
        deck.load(episode, show: show, source: nil, expected: true)
        XCTAssertTrue(deck.playing)
        XCTAssertTrue(deck.waiting)
        XCTAssertNil(deck.failure)
        XCTAssertFalse(deck.supply(url, spare: nil, for: "other"))
        XCTAssertTrue(deck.supply(url, spare: nil, for: "late"))
        for _ in 0..<60 where deck.position < 9.3 { try await Task.sleep(for: .milliseconds(150)) }
        XCTAssertGreaterThan(deck.position, 9)
        deck.setAds([AdBreak(start: 5, end: 40)], length: 95, for: "late")
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertLessThan(deck.position, 20)
        XCTAssertNil(deck.skipped)
        deck.setAds([AdBreak(start: 5, end: 40)], length: 60, for: "late")
        for _ in 0..<60 where deck.position < 40 { try await Task.sleep(for: .milliseconds(150)) }
        XCTAssertEqual(deck.position, 41, accuracy: 2)
    }

    @MainActor func testTheCopyTakesOverWhenTimesDiffer() async throws {
        let files = [60, 90].map { _ in
            FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        }
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        try Self.silence(url: files[0], seconds: 60)
        try Self.silence(url: files[1], seconds: 90)
        let deck = Deck()
        deck.skipsAds = true
        defer { deck.disconnect() }
        let show = Podcast(id: "local", title: "Field Notes")
        let episode = Episode(id: "swap", showID: show.id, title: "Room Tone", published: 1, duration: 60, position: 5)
        deck.load(episode, show: show, source: files[0])
        for _ in 0..<60 where deck.position < 5.3 { try await Task.sleep(for: .milliseconds(150)) }
        // A copy waits for a quiet moment.
        deck.rest(on: files[1], for: "swap")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(deck.duration, 60, accuracy: 0.5)
        XCTAssertTrue(deck.playing)
        // Unless the ads in it can’t be skipped any other way.
        deck.setAds([AdBreak(start: 4, end: 30)], length: 90, for: "swap")
        for _ in 0..<60 where deck.position < 30.2 { try await Task.sleep(for: .milliseconds(150)) }
        XCTAssertEqual(deck.position, 31, accuracy: 2)
        XCTAssertEqual(deck.duration, 90, accuracy: 0.5)
        XCTAssertTrue(deck.playing)
    }

    func testCoverColorPicksTheVividShare() throws {
        func picture(_ parts: [(UIColor, CGFloat)]) throws -> CGImage {
            let size = CGSize(width: 100, height: 100)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                var y: CGFloat = 0
                for (color, height) in parts {
                    color.setFill()
                    context.fill(CGRect(x: 0, y: y, width: 100, height: height))
                    y += height
                }
            }
            return try XCTUnwrap(image.cgImage)
        }
        let blue = UIColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1)
        let hex = CoverColor.vivid(try picture([(.black, 70), (blue, 30)]))
        let channels = Color(hex: hex).channels
        XCTAssertEqual(channels.b, 0.9, accuracy: 0.06)
        XCTAssertLessThan(channels.r, 0.2)
        XCTAssertEqual(CoverColor.vivid(try picture([(.black, 50), (.white, 50)])), CoverColor.neutral)
        XCTAssertEqual(CoverColor.vivid(try picture([(.black, 99), (.red, 1)])), CoverColor.neutral)
    }

    func testReelsTradeTape() {
        XCTAssertEqual(TapeReel.radius(fill: 0, hub: 21, full: 52), 21, accuracy: 0.001)
        XCTAssertEqual(TapeReel.radius(fill: 1, hub: 21, full: 52), 52, accuracy: 0.001)
        let left = TapeReel.radius(fill: 0.7, hub: 21, full: 52)
        let right = TapeReel.radius(fill: 0.3, hub: 21, full: 52)
        // The amount of tape on both reels together never changes.
        XCTAssertEqual(left * left + right * right, 21 * 21 + 52 * 52, accuracy: 0.001)
    }

    static func silence(url: URL, seconds: Int) throws {
        let f = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let frames = AVAudioFrameCount(8000 * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: f, frameCapacity: frames))
        buffer.frameLength = frames
        buffer.floatChannelData?[0].initialize(repeating: 0, count: Int(frames))
        let file = try AVAudioFile(forWriting: url, settings: f.settings)
        try file.write(from: buffer)
    }
}
