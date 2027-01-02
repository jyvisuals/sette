import AVFoundation
import MediaPlayer
import SwiftUI
import XCTest

@testable import Sette

final class PlaybackTests: XCTestCase {
    @MainActor func testCaseStartsAtTheSelectedJacketAndFinishesLatched() {
        let source = CasePickup(frame: CGRect(x: 21, y: 507, width: 54, height: 34.56), page: UIView())
        let stage = CGRect(x: 0, y: 84, width: 390, height: 642)
        let start = CaseTransfer(pickup: source, elapsed: 0, width: stage.width)
        let origin = start.placement(in: stage)
        XCTAssertEqual(stage.midX + origin.x, source.frame.midX, accuracy: 0.01)
        XCTAssertEqual(stage.midY + origin.y, source.frame.midY, accuracy: 0.01)
        XCTAssertEqual(origin.width, source.frame.width)
        XCTAssertEqual(start.lid, 0)
        XCTAssertLessThan(start.recorderX, -stage.width)
        let release = CaseTransfer(pickup: source, elapsed: 0.12, width: stage.width)
        XCTAssertGreaterThan(release.lid, 15)
        XCTAssertEqual(release.reveal, 0)
        let pinned = release.placement(in: stage)
        XCTAssertEqual(pinned.x, origin.x)
        XCTAssertEqual(pinned.y, origin.y)
        XCTAssertEqual(pinned.width, origin.width)
        XCTAssertEqual(release.pan, 0)
        let waiting = CaseTransfer(pickup: source, elapsed: 0.47, width: stage.width)
        XCTAssertGreaterThan(waiting.lid, 160)
        XCTAssertEqual(waiting.out, 0)
        let seated = CaseTransfer(pickup: source, elapsed: CaseTransfer.duration, width: stage.width)
        XCTAssertEqual(seated.recorderX, 0)
        XCTAssertEqual(seated.motion.open, 0)
        XCTAssertEqual(seated.motion.lift, 0)
    }

    func testHorizontalCasesMeetTheMiniatureAtBothEnds() {
        let stage = CGRect(x: 0, y: 84, width: 390, height: 642)
        let size = CGSize(width: 600, height: 352)
        for width: CGFloat in [54, 62, 70, 88, 98, 142] {
            let frame = CGRect(x: 22, y: 230, width: width, height: width * CaseLid.aspect)
            let source = CasePickup(frame: frame, page: nil)
            for reverse in [false, true] {
                let scene = CaseTransfer(
                    pickup: source, elapsed: reverse ? CaseTransfer.returnDuration : 0,
                    width: stage.width, reversing: reverse)
                let hinge = TapeHinge(size: size, motion: scene.motion)
                let transfer = TapeHinge.Pickup(scene: scene, pose: scene.placement(in: stage))
                let face = hinge.projection(.face, pickup: transfer)
                let w = width * CaseLid.tapeFraction
                let corner = CGPoint.zero.applying(face)
                // Map the deck's local coordinate space through its quarter turn.
                XCTAssertEqual(stage.midX + scene.recorderX + size.height / 2 - corner.y, frame.midX - w / 2, accuracy: 0.01)
                XCTAssertEqual(stage.midY + corner.x - size.width / 2, frame.midY - w * 505 / 1600, accuracy: 0.01)
                XCTAssertEqual(scene.lid, 0)
            }
        }
    }

    func testEjectRetracesTheSamePathAtItsOwnSpeed() {
        let source = CasePickup(frame: CGRect(x: 20, y: 250, width: 50, height: 32), page: nil)
        let stage = CGRect(x: 0, y: 105, width: 390, height: 600)
        XCTAssertLessThan(CaseTransfer.returnDuration, CaseTransfer.duration)
        XCTAssertLessThan(CaseTransfer.duration, 1.5)
        for tick in 0...120 {
            let t = Double(tick) / 120
            let loading = CaseTransfer(pickup: source, elapsed: (1 - t) * CaseTransfer.duration, width: stage.width)
            let eject = CaseTransfer(pickup: source, elapsed: t * CaseTransfer.returnDuration, width: stage.width, reversing: true)
            XCTAssertEqual(eject.lid, loading.lid, accuracy: 0.0001)
            XCTAssertEqual(eject.motion.open, loading.motion.open, accuracy: 0.0001)
            XCTAssertEqual(eject.motion.lift, loading.motion.lift, accuracy: 0.0001)
            XCTAssertEqual(eject.recorderX, loading.recorderX, accuracy: 0.0001)
            let a = loading.placement(in: stage)
            let b = eject.placement(in: stage)
            XCTAssertEqual(a.width, b.width, accuracy: 0.0001)
            XCTAssertEqual(a.freeX, b.freeX, accuracy: 0.0001)
            XCTAssertEqual(a.freeY, b.freeY, accuracy: 0.0001)
        }
        let end = CaseTransfer(pickup: source, elapsed: 2, width: stage.width, reversing: true)
        XCTAssertEqual(end.lid, 0)
        XCTAssertEqual(end.backdrop, 0)
        XCTAssertEqual(end.placement(in: stage).width, source.frame.width)
    }

    func testReturnChoosesCurrentVisibleRowOrMiniPlayer() {
        let viewport = CGRect(x: 0, y: 110, width: 390, height: 540)
        let mini = CGRect(x: 20, y: 685, width: 70, height: 44.8)
        let row = CGRect(x: 18, y: 255, width: 84, height: 54)
        XCTAssertEqual(CaseTargets.destination(row: row, viewport: viewport, mini: mini), row)
        for frame: CGRect? in [nil, .zero, row.offsetBy(dx: 0, dy: -175), row.offsetBy(dx: 0, dy: 360)] {
            XCTAssertEqual(CaseTargets.destination(row: frame, viewport: viewport, mini: mini), mini)
        }
    }

    @MainActor func testCaseTransferKeepsBothEdgesJoinedAsItTurns() {
        let source = CasePickup(frame: CGRect(x: 18, y: 190, width: 84, height: 54), page: UIView())
        let stage = CGRect(x: 0, y: 84, width: 390, height: 642)
        for frame in 0...Int(ceil(CaseTransfer.duration * 60)) {
            let scene = CaseTransfer(pickup: source, elapsed: Double(frame) / 60, width: stage.width)
            let pickup = TapeHinge.Pickup(scene: scene, pose: scene.placement(in: stage))
            let hinge = TapeHinge(size: CGSize(width: 600, height: 352), motion: scene.motion)
            for x in [0, hinge.cassetteWidth] {
                let edge = CGPoint(x: x, y: 0).applying(hinge.projection(.face, pickup: pickup))
                let rim = CGPoint(x: x, y: hinge.spineDepth).applying(hinge.projection(.spine, pickup: pickup))
                XCTAssertEqual(edge.x, rim.x, accuracy: 0.01)
                XCTAssertEqual(edge.y, rim.y, accuracy: 0.01)
            }
        }
    }

    func testPanDoesNotTugTapeBackAndForthBeforeItSeats() {
        let pickup = CasePickup(frame: CGRect(x: 18, y: 198, width: 84, height: 54), page: nil)
        for width: CGFloat in [320, 390, 440] {
            let stage = CGRect(x: 0, y: 84, width: width, height: width * 1.58)
            let size = CGSize(width: stage.height - 20, height: (stage.height - 20) * 528 / 900)
            var path: [CGFloat] = []
            for tick in 0...240 {
                let scene = CaseTransfer(
                    pickup: pickup, elapsed: Double(tick) / 240 * CaseTransfer.duration, width: width)
                guard scene.pan > 0, scene.motion.open == 1 else { continue }
                let hinge = TapeHinge(size: size, motion: scene.motion)
                let transfer = TapeHinge.Pickup(scene: scene, pose: scene.placement(in: stage))
                let center = CGPoint(x: hinge.cassetteWidth / 2, y: hinge.cassetteWidth * 505 / 1600)
                let projected = center.applying(hinge.projection(.face, pickup: transfer))
                // The upright recorder is rotated 90 degrees on screen.
                path.append(scene.recorderX + size.height / 2 - projected.y)
            }
            guard let peak = path.max(), let turn = path.firstIndex(of: peak) else {
                return XCTFail("Missing transfer")
            }
            // One arc toward the mouth of the slot, followed by one slide in.
            XCTAssertGreaterThan(peak, 10)
            for index in path.indices.dropFirst() {
                let dx = path[index] - path[index - 1]
                XCTAssertGreaterThanOrEqual(index <= turn ? dx : -dx, -0.001)
            }
        }
    }

    func testCasePrintStaysHingedAndRimJoinsBothSides() {
        for width: CGFloat in [46, 84, 330] {
            for degrees in stride(from: 0.0, through: 170, by: 2) {
                let lid = CaseLid(width: width, degrees: degrees)
                for x in [0, width] {
                    let pivot = CGPoint(x: x, y: lid.height)
                    let hinge = pivot.applying(lid.projection(.print))
                    XCTAssertEqual(hinge.x, pivot.x, accuracy: 0.01)
                    XCTAssertEqual(hinge.y, pivot.y, accuracy: 0.01)
                    for (side, y) in [(CaseLid.Surface.print, lid.depth), (.paper, 0)] {
                        let edge = CGPoint(x: x, y: 0).applying(lid.projection(side))
                        let rim = CGPoint(x: x, y: y).applying(lid.projection(.rim))
                        XCTAssertEqual(edge.x, rim.x, accuracy: 0.01)
                        XCTAssertEqual(edge.y, rim.y, accuracy: 0.01)
                    }
                }
            }
        }
    }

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
        // Pushed to the left, the other edge comes around.
        for angle in [-20.0, -60, -120, -160] {
            for y in [0.0, 475] {
                let front = CGPoint(x: 300, y: y).applying(box.projection(.front, at: angle))
                let near = CGPoint(x: 0, y: y).applying(box.projection(.edge, at: angle))
                let back = CGPoint(x: 0, y: y).applying(box.projection(.back, at: angle))
                let far = CGPoint(x: box.depth, y: y).applying(box.projection(.edge, at: angle))
                XCTAssertEqual(front.x, near.x, accuracy: 0.01)
                XCTAssertEqual(front.y, near.y, accuracy: 0.01)
                XCTAssertEqual(back.x, far.x, accuracy: 0.01)
                XCTAssertEqual(back.y, far.y, accuracy: 0.01)
            }
            XCTAssertNotEqual(TapeBox.shows(.front, at: angle), TapeBox.shows(.back, at: angle))
        }
        for corner in [CGPoint.zero, CGPoint(x: 300, y: 475)] {
            let moved = corner.applying(box.projection(.back, at: -180))
            XCTAssertEqual(moved.x, corner.x, accuracy: 0.01)
            XCTAssertEqual(moved.y, corner.y, accuracy: 0.01)
        }
    }

    @MainActor func testCaseWindowReflectsTheEpisodeEvenWithoutRunningAClock() throws {
        func picture(_ position: Double) throws -> Data {
            let window = ReelsWindow(
                scale: 0.25, progress: position, playing: false, speed: 1, duration: 900, staticPack: true)
            let renderer = ImageRenderer(content: window)
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        let start = try picture(0)
        let middle = try picture(0.5)
        let end = try picture(1)
        XCTAssertNotEqual(start, middle)
        XCTAssertNotEqual(middle, end)
        XCTAssertNotEqual(start, end)
        XCTAssertEqual(try picture(0.5), middle)
    }

    func testCasePullIsBoundedAndRespectsReducedMotion() {
        XCTAssertEqual(CasePull.amount(3, reduced: false), 0)
        XCTAssertEqual(CasePull.amount(-240, reduced: true), 0)
        let right = CasePull.amount(80, reduced: false)
        XCTAssertGreaterThan(right, 0)
        XCTAssertEqual(CasePull.amount(-80, reduced: false), -right)
        XCTAssertGreaterThan(CasePull.amount(160, reduced: false), right)
        XCTAssertLessThan(CasePull.amount(900, reduced: false), 1)
    }

    func testHapticsMeetTheSeatAndLatchInBothDirections() throws {
        let source = CasePickup(frame: CGRect(x: 20, y: 120, width: 98, height: 62), page: nil)
        for reverse in [false, true] {
            let sequence = reverse ? CaseTransfer.returnCues : CaseTransfer.cues
            XCTAssertTrue(zip(sequence, sequence.dropFirst()).allSatisfy { $0.time < $1.time })
            let seat = try XCTUnwrap(sequence.first { $0.contact == .seat })
            let latch = try XCTUnwrap(sequence.first { $0.contact == .latch })
            let contact = CaseTransfer(pickup: source, elapsed: seat.time, width: 390, reversing: reverse)
            let close = CaseTransfer(pickup: source, elapsed: latch.time, width: 390, reversing: reverse)
            if reverse {
                XCTAssertEqual(contact.out, 0, accuracy: 0.001)
                XCTAssertEqual(close.lid, 0, accuracy: 0.001)
            } else {
                XCTAssertEqual(contact.motion.lift, 0, accuracy: 0.001)
                XCTAssertEqual(close.motion.open, 0, accuracy: 0.001)
            }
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

    @MainActor func testWearFollowsTheShowAndOnlyRefreshesAtThresholds() {
        var show = Podcast(id: "one", title: "The Notes")
        func key() -> String { SmallTape.key(show, fill: nil, pixels: 275) }
        let clean = key()
        show.favorite = true
        show.stats.lifetime = 7199
        XCTAssertEqual(key(), clean)
        XCTAssertEqual(TapeWear(show).strength, 0)
        show.stats.lifetime += 1
        let early = key()
        XCTAssertNotEqual(early, clean)
        show.stats.lifetime += 600
        XCTAssertEqual(early, key())
        show.stats.lifetime = 20 * 3600
        XCTAssertEqual(TapeWear(show).strength, 0.5)
        var restored = Podcast(id: "new-id", title: show.title)
        restored.stats = show.stats
        XCTAssertEqual(TapeWear(show), TapeWear(restored))
        restored.title = "A different show"
        XCTAssertNotEqual(TapeWear(show), TapeWear(restored))
        show.stats.lifetime = 100 * 3600
        XCTAssertEqual(TapeWear(show).strength, 1)
        let oldest = key()
        show.stats.lifetime *= 10
        XCTAssertEqual(oldest, key())
    }

    @MainActor func testHissAndMechanicalLevels() throws {
        let hiss = try AVAudioPlayer(contentsOf: XCTUnwrap(DeckSounds.Cue.hiss.url))
        XCTAssertEqual(hiss.duration, 0.818 + 2.5, accuracy: 0.001)
        // Loud enough for a phone’s own speaker: every recording reaches up near full scale, and none goes over.
        for cue in DeckSounds.Cue.allCases {
            let file = try AVAudioFile(forReading: XCTUnwrap(cue.url))
            let sound = try XCTUnwrap(
                AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: sound)
            let samples = UnsafeBufferPointer(
                start: try XCTUnwrap(sound.floatChannelData)[0], count: Int(sound.frameLength))
            let peak = 20 * log10(samples.reduce(0) { max($0, abs($1)) })
            XCTAssertLessThan(peak, -1, cue.rawValue)
            XCTAssertGreaterThan(peak, cue == .hiss ? -18 : (cue == .zip ? -12 : -8), cue.rawValue)
        }
    }

    @MainActor func testLeadInDoesNotConsumeSpeechOrRestartAfterPause() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: DeckSounds.setting)
        let deck = Deck()
        defer {
            deck.disconnect()
            defaults.set(previous, forKey: DeckSounds.setting)
            try? FileManager.default.removeItem(at: url)
        }
        try Self.silence(url: url, seconds: 30)
        let show = Podcast(id: "test", title: "A tape")
        let episode = Episode(id: "test", showID: show.id, title: "Leader", published: 1, duration: 30)
        defaults.set(true, forKey: DeckSounds.setting)
        deck.load(episode, show: show, source: url, latchAfter: 0.1)
        try await Task.sleep(for: .milliseconds(575))
        XCTAssertTrue(deck.playing && deck.waiting)
        XCTAssertEqual(deck.position, 0)
        deck.pause()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(deck.playing)
        XCTAssertEqual(deck.position, 0)
        deck.load(episode, show: show, source: nil, expected: true, latchAfter: 0)
        XCTAssertTrue(deck.supply(url, spare: nil, for: episode.id))
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(deck.waiting)
        XCTAssertEqual(deck.position, 0)
        for _ in 0..<35 where deck.position < 0.6 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(deck.position, 0.5)
        XCTAssertFalse(deck.waiting)
        deck.load(episode, show: show, source: url, latchAfter: 4)
        try await Task.sleep(for: .milliseconds(200))
        deck.skip(15)
        for _ in 0..<20 where deck.position < 15.2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(deck.position, 15.1)
        deck.load(episode, show: show, source: url, latchAfter: 4)
        try await Task.sleep(for: .milliseconds(100))
        defaults.set(false, forKey: DeckSounds.setting)
        deck.load(episode, show: show, source: url, latchAfter: 4)
        for _ in 0..<20 where deck.position < 0.2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(deck.position, 0.1)
        XCTAssertFalse(deck.waiting)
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

    @MainActor func testSlowReelIgnoresBackupsWithDifferentAdTiming() {
        let deck = Deck()
        defer { deck.disconnect() }
        let show = Podcast(id: "local", title: "Field Notes")
        let item = Episode(id: "voice", showID: show.id, title: "Room Tone", published: 1, duration: 90)
        let backup = FileManager.default.temporaryDirectory.appendingPathComponent("backup.mp3")
        deck.load(item, show: show, source: nil, autoplay: false, expected: true)
        deck.rest(on: backup, for: item.id, matches: false)
        XCTAssertNil(deck.windingFile)
        deck.rest(on: backup, for: item.id, matches: true)
        XCTAssertEqual(deck.windingFile, backup)
        deck.load(item, show: show, source: nil, autoplay: false, expected: true)
        XCTAssertNil(deck.windingFile)
    }

    func testSlowReelOnlyReadsLocalShowAudio() throws {
        let local = URL(fileURLWithPath: "/tmp/example.mp3")
        let ads = [AdBreak(start: 10, end: 30)]
        func pass(_ spot: Double, back: Bool = false) -> SlowReel.Pass? {
            SlowReel.Pass(file: local, at: spot, backwards: back, duration: 60, skipping: ads)
        }
        let before = try XCTUnwrap(pass(9.5))
        XCTAssertEqual(before.start + before.length, 10, accuracy: 0.001)
        XCTAssertNil(pass(15))
        XCTAssertEqual(pass(31, back: true)?.start, 30)
        XCTAssertEqual(pass(0.2, back: true)?.start, 0)
        XCTAssertEqual(try XCTUnwrap(pass(60)).start, 60 - SlowReel.span, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(pass(40, back: true)).start, 40 - SlowReel.span, accuracy: 0.001)
        XCTAssertNil(
            SlowReel.Pass(
                file: URL(string: "https://example.com/episode.mp3"),
                at: 5, backwards: false, duration: 60, skipping: []))
    }

    func testSlowReelReversesAudioAndFadesAtBothEnds() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let rate = SlowReel.sampleRate
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1))
        let frames = AVAudioFrameCount(rate * 5)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        // A pulse of test audio in the first second of the requested window.
        for i in 0..<Int(frames) {
            channel[i] = (rate..<(rate * 2)).contains(i) ? 0.3 * sin(Float(i) * 0.1) : 0
        }
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        for backwards in [false, true] {
            let pass = try XCTUnwrap(
                SlowReel.Pass(
                    file: file, at: backwards ? 1 + SlowReel.span : 1, backwards: backwards, duration: 5, skipping: []))
            let data = try XCTUnwrap(pass.render())
            XCTAssertEqual(try AVAudioPlayer(data: data).duration, 1.66, accuracy: 0.04)
            let samples = data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            XCTAssertEqual(samples.first, 0)
            XCTAssertEqual(samples.last, 0)
            // Easy to hear, and still under a voice.
            let peak = samples.map { abs(Int($0)) }.max() ?? 0
            XCTAssertLessThanOrEqual(peak, 12_000)
            XCTAssertGreaterThan(peak, 1_500)
            let half = samples.count / 2
            let first = samples.prefix(half).contains { abs(Int($0)) > 100 }
            let last = samples.suffix(half).contains { abs(Int($0)) > 100 }
            XCTAssertEqual(first, !backwards)
            XCTAssertEqual(last, backwards)
        }
        XCTAssertNil(SlowReel.clip(file: file, from: 3, length: 1, backwards: false))
        XCTAssertNil(SlowReel.clip(file: file, from: 10, length: 1, backwards: false))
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
        // A long show doesn’t fly by. The whole tape is half an hour.
        XCTAssertEqual(stroke.seek(distance: 175, span: 350, duration: 10_800, end: 0.5), 940)
        XCTAssertTrue(TapeStroke.isTap(CGSize(width: 3, height: 14), lasting: 0.1))
        XCTAssertFalse(TapeStroke.isTap(CGSize(width: 3, height: 14), lasting: 0.5))
        XCTAssertFalse(TapeStroke.isTap(down, lasting: 0.1))
        // Far enough or fast enough puts the player away.
        XCTAssertFalse(TapeStroke.leaves(down))
        XCTAssertTrue(TapeStroke.leaves(down, flung: CGSize(width: 10, height: 300)))
        XCTAssertFalse(TapeStroke.leaves(down, flung: CGSize(width: 10, height: -300)))
        XCTAssertTrue(TapeStroke.leaves(CGSize(width: 5, height: -120)))
        XCTAssertFalse(TapeStroke.leaves(across, flung: CGSize(width: -300, height: 40)))
    }

    func testTheCatchGivesWayAtOnePoint() {
        XCTAssertEqual(TapeStroke.pull(8), 0)
        XCTAssertEqual(TapeStroke.pull(64), 0.5, accuracy: 0.01)
        XCTAssertLessThan(TapeStroke.pull(117), 1)
        XCTAssertEqual(TapeStroke.pull(TapeStroke.catchPoint), 1)
        XCTAssertEqual(TapeStroke.pull(-300), -1)
        // With no other tape to put in, it never gets there.
        XCTAssertLessThan(TapeStroke.pull(2000, blocked: true), 0.6)
        // The change goes on from exactly where the finger left it.
        for style in TapeTransition.allCases {
            let cycle = DoorCycle(change: .swap, outgoing: nil, style: style, head: style.lead)
            let done = Date.now.timeIntervalSince(cycle.start) / cycle.duration
            XCTAssertEqual(done, style.lead, accuracy: 0.05)
        }
        XCTAssertEqual(TapeMotion.frame(.swap, at: TapeTransition.classic.lead).open, 1)
    }

    func testOnlyTheWheelsWind() {
        let deck = CGSize(width: 352, height: 600)
        let wheels = TapeStroke.wheels(in: deck)
        XCTAssertTrue(wheels.contains(CGPoint(x: 167, y: 150)))
        XCTAssertTrue(wheels.contains(CGPoint(x: 167, y: 300)))
        XCTAssertTrue(wheels.contains(CGPoint(x: 167, y: 450)))
        for point in [CGPoint(x: 40, y: 300), CGPoint(x: 320, y: 300), CGPoint(x: 167, y: 60), CGPoint(x: 167, y: 560)] {
            XCTAssertFalse(wheels.contains(point))
        }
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

    /// Past the ads the reels race once, and stop where the show goes on.
    func testTheReelsRaceOnce() {
        let rush = Deck.Rush(from: 0.2, to: 0.24)
        XCTAssertEqual(rush.way(at: rush.began), 0)
        XCTAssertEqual(rush.way(at: rush.began.addingTimeInterval(Deck.Rush.duration)), 1)
        XCTAssertEqual(rush.smear(at: rush.began), 0)
        XCTAssertEqual(rush.smear(at: rush.began.addingTimeInterval(Deck.Rush.duration)), 0, accuracy: 0.001)
        XCTAssertGreaterThan(rush.smear(at: rush.began.addingTimeInterval(Deck.Rush.duration / 2)), 0.5)
        XCTAssertNotNil(DeckSounds.Cue.zip.url)
    }

    /// The cassette starts where the launch screen has it, and ends as the lines at the top.
    func testTheLaunchCassetteBecomesTheLines() {
        let screen = CGSize(width: 402, height: 874)
        let lines = CGRect(x: 0, y: 62, width: 402, height: 12)
        let first = LaunchPose(at: 0, in: screen, lines: lines)
        // 150 × 96 in the middle of the screen, with its stripes from 22 to 66.
        XCTAssertEqual(first.stripes, CGRect(x: 126, y: 411, width: 150, height: 44))
        XCTAssertEqual(first.above, 22)
        XCTAssertEqual(first.below, 30)
        XCTAssertEqual(first.reel, CGSize(width: 17, height: 17))
        XCTAssertEqual(first.backdrop, 1)
        let last = LaunchPose(at: 1, in: screen, lines: lines)
        XCTAssertEqual(last.stripes, lines)
        XCTAssertEqual(last.above + last.below + last.reel.height, 0)
        XCTAssertEqual(last.backdrop, 0)
        XCTAssertEqual(last.cuts, 1)
        // It only ever gets wider.
        let widths = stride(from: 0, through: 1, by: 0.05).map {
            LaunchPose(at: $0, in: screen, lines: lines).stripes.width
        }
        XCTAssertEqual(widths, widths.sorted())
    }

    /// In the rack the spine faces you, on the page the cover does, and in between they stay one box.
    func testTheCaseFromTheRackIsOneBox() {
        let slot = CGRect(x: 12, y: 340, width: 378, height: 60)
        let landing = CGRect(x: 17, y: 117, width: 96, height: 61.4)
        func corner(_ box: RackBox, _ face: RackBox.Face, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x, y: y).applying(box.projection(face))
        }
        let shut = RackBox(slot: slot, landing: landing, way: 0)
        XCTAssertEqual(corner(shut, .spine, 0, 0).x, slot.minX, accuracy: 0.01)
        XCTAssertEqual(corner(shut, .spine, 0, 0).y, slot.minY, accuracy: 0.01)
        XCTAssertEqual(corner(shut, .spine, 378, 60).x, slot.maxX, accuracy: 0.01)
        XCTAssertEqual(corner(shut, .spine, 378, 60).y, slot.maxY, accuracy: 0.01)
        let open = RackBox(slot: slot, landing: landing, way: 1)
        XCTAssertEqual(corner(open, .cover, 0, 0).x, landing.minX, accuracy: 0.01)
        XCTAssertEqual(corner(open, .cover, 378, open.size.height).x, landing.maxX, accuracy: 0.01)
        XCTAssertEqual(corner(open, .cover, 189, open.size.height / 2).y, landing.midY, accuracy: 0.01)
        for way in stride(from: 0.05, to: 1, by: 0.05) {
            let box = RackBox(slot: slot, landing: landing, way: way)
            for x: CGFloat in [0, 378] {
                let top = corner(box, .spine, x, 0)
                let bottom = corner(box, .cover, x, box.size.height)
                XCTAssertEqual(top.x, bottom.x, accuracy: 0.05)
                XCTAssertEqual(top.y, bottom.y, accuracy: 0.05)
            }
        }
    }

    /// A case leaves from its row and lands at its place behind the player.
    func testACaseFliesToTheStack() {
        let from = CGRect(x: 20, y: 300, width: 98, height: 63)
        let toss = Toss(time: 0, from: from, to: CGPoint(x: 200, y: 720), tilt: 1, origin: .zero)
        let start = toss.place(at: 0)
        XCTAssertEqual(start.center, CGPoint(x: from.midX, y: from.midY))
        XCTAssertEqual(start.scale, 98 / NextStack.width)
        let end = toss.place(at: 1)
        XCTAssertEqual(end.center.x, 200, accuracy: 0.01)
        XCTAssertEqual(end.center.y, 720, accuracy: 0.01)
        XCTAssertEqual(end.scale, 1, accuracy: 0.001)
        // It goes up before it goes down.
        XCTAssertLessThan(toss.place(at: 0.25).center.y, from.midY)
    }

    /// Straight on, the cogs look as they always did. At an angle they’re holes with walls and teeth.
    @MainActor func testTheCogsHaveDepth() throws {
        let show = Podcast(id: "lines", title: "Sounding Lines", coverColor: "#1A6B66")
        let item = Episode(
            id: "night", showID: "lines", title: "A night aboard the last lightship", published: 1, duration: 2400,
            position: 800)
        let tape = LoadedTape(episode: item, show: show, image: nil, progress: 0.33, fill: nil)
        XCTAssertEqual(TapeBox.lean(at: 0), .zero)
        // Turned to the right, what lies deeper slides along the short side of the tape as it was drawn.
        XCTAssertEqual(TapeBox.lean(at: 30).width, 0, accuracy: 0.001)
        XCTAssertEqual(abs(TapeBox.lean(at: 30).height), tan(.pi / 6), accuracy: 0.001)
        // The label on the back slides in its hollow, and lies still once you look straight at it.
        XCTAssertEqual(TapeBox.lean(.back, at: 180).width, 0, accuracy: 0.001)
        XCTAssertEqual(abs(TapeBox.lean(.back, at: 150).width), tan(.pi / 6), accuracy: 0.001)
        let row = HStack(spacing: 24) {
            ForEach([0.0, 22, 44, 62, 124, 150, 180], id: \.self) { angle in
                TurningTape(tape: tape, playing: false, angle: angle, height: 620) {
                    BackShell(show: show) {
                        VStack(spacing: 0) {
                            TapeStripes().frame(height: 18)
                            Color.shell
                        }
                    }
                }
                .frame(width: 620 * 505 / 800, height: 620)
            }
        }
        .padding(30).background(Color(hex: "#1D1A22"))
        let renderer = ImageRenderer(content: row)
        renderer.scale = 1.5
        let picture = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        picture.name = "Cogs"
        picture.lifetime = .keepAlways
        add(picture)
        // You can see through them, and less the more they lean.
        XCTAssertTrue(Hub.opening(.zero).contains(.zero))
        let straight = Hub.opening(.zero).boundingRect.width
        let leaning = Hub.opening(CGSize(width: 0.8, height: 0)).boundingRect.width
        XCTAssertLessThan(leaning, straight - 20)
        XCTAssertTrue(Hub.opening(CGSize(width: 1.3, height: 0)).boundingRect.width > 20)
        // Seated, the wound tape has no holes in it.
        let window = CGRect(origin: .zero, size: ReelWindow.size)
        // Not in the very middle, or a line through it meets the ends of both curves.
        for hole in ReelWindow.hubs.map({ CGPoint(x: $0, y: 64) }) {
            XCTAssertTrue(TapeHoles(open: false, lean: .zero).path(in: window).contains(hole, eoFill: true))
            XCTAssertFalse(TapeHoles(open: true, lean: .zero).path(in: window).contains(hole, eoFill: true))
        }
        // Loose, the face makes room for everything behind the window, and only for that.
        let face = CGRect(x: 0, y: 0, width: 800, height: 505)
        let between = CGPoint(x: 400, y: 244)
        XCTAssertTrue(TapeFront(open: false).path(in: face).contains(between, eoFill: true))
        XCTAssertFalse(TapeFront(open: true).path(in: face).contains(between, eoFill: true))
        XCTAssertTrue(TapeFront(open: true).path(in: face).contains(CGPoint(x: 400, y: 174), eoFill: true))
        // The window in the back slides away from the one in front.
        let back = ReelWindow.pane(CGSize(width: 0, height: -1), at: ReelWindow.back).boundingRect
        XCTAssertEqual(back.minY, -ReelWindow.back, accuracy: 0.01)
    }

    /// The picture on the lock screen: its reels turn, and it ends the way it began.
    @MainActor func testThePosterTurnsAndComesAround() async throws {
        let setup = UIGraphicsImageRendererFormat()
        setup.scale = 1
        let cover = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: setup).image { context in
            UIColor(red: 0.1, green: 0.42, blue: 0.4, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            ("Sounding" as NSString).draw(
                at: CGPoint(x: 40, y: 60),
                withAttributes: [.font: UIFont.systemFont(ofSize: 110, weight: .heavy), .foregroundColor: UIColor.white])
        }
        let show = Podcast(
            id: "lines", title: "Sounding Lines", coverColor: "#1A6B66", artwork: "https://example.org/a.jpg")
        let item = Episode(
            id: "night", showID: "lines", title: "A night aboard the last lightship", published: 1, duration: 2400,
            position: 800)
        let tape = LoadedTape(episode: item, show: show, image: cover, progress: 0.33, fill: nil)
        func keep(_ image: UIImage, _ name: String) {
            let picture = XCTAttachment(image: image)
            picture.name = name
            picture.lifetime = .keepAlways
            add(picture)
        }
        for style in Poster.Style.allCases {
            let start = Date.now
            let made = await Poster.make(tape, style: style)
            let (poster, film) = try XCTUnwrap(made)
            print("small tape poster \(style) took", Date.now.timeIntervalSince(start))
            XCTAssertEqual(poster.still.size, CGSize(width: 360, height: 480))
            keep(poster.still, "Poster \(style)")
            guard style == Poster.style else { continue }
            keep(poster.square, "Poster square")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let films = PosterFilms(folder: folder)
            let none = await films.file(film.id)
            XCTAssertNil(none)
            let rolling = Date.now
            films.make(film)
            let waited = await films.file(film.id)
            let file = try XCTUnwrap(waited)
            print("small tape film took", Date.now.timeIntervalSince(rolling), film.frames, film.reels.map(\.turns))
            let asset = AVURLAsset(url: file)
            let length = try await asset.load(.duration).seconds
            XCTAssertEqual(length, Double(film.frames) / 30, accuracy: 0.02)
            let track = try await XCTUnwrapAsync(try await asset.loadTracks(withMediaType: .video).first)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size, CGSize(width: 1080, height: 1440))
            let frames = AVAssetImageGenerator(asset: asset)
            frames.requestedTimeToleranceBefore = .zero
            frames.requestedTimeToleranceAfter = .zero
            func frame(_ n: Int) async throws -> UIImage {
                UIImage(cgImage: try await frames.image(at: CMTime(value: CMTimeValue(n), timescale: 30)).image)
            }
            /// How much two pictures differ around the first reel, from 0 to 1.
            func gap(_ a: UIImage, _ b: UIImage) throws -> Double {
                let center = film.reels[0].center
                func read(_ image: UIImage) throws -> [UInt8] {
                    let side = 48
                    var bytes = [UInt8](repeating: 0, count: side * side * 4)
                    let context = try XCTUnwrap(
                        CGContext(
                            data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.translateBy(x: 0, y: CGFloat(side))
                    context.scaleBy(x: 1, y: -1)
                    UIGraphicsPushContext(context)
                    image.draw(
                        in: CGRect(
                            x: CGFloat(side) / 2 - center.x, y: CGFloat(side) / 2 - center.y, width: 360, height: 480))
                    UIGraphicsPopContext()
                    return bytes
                }
                let (one, two) = (try read(a), try read(b))
                return zip(one, two).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(one.count) / 255
            }
            let first = try await frame(0)
            let last = try await frame(film.frames - 1)
            let middle = try await frame(film.frames / 2 + 4)
            keep(middle, "Poster turning")
            XCTAssertLessThan(try gap(first, poster.still), 0.03)
            XCTAssertLessThan(try gap(first, last), try gap(first, middle))
            XCTAssertGreaterThan(try gap(first, middle), 0.02)
        }
    }

    /// Big names and busy pictures fill the label, and slide until their words miss the reels.
    func testCoversSlideUntilTheirWordsShow() async throws {
        func cover(busy: Bool, paper: UIColor, _ words: [(String, CGFloat, CGFloat)], band: CGRect? = nil) -> UIImage {
            let setup = UIGraphicsImageRendererFormat()
            setup.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: setup).image { context in
                paper.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
                if busy {
                    // Big soft shapes, like an out of focus picture.
                    var seed: UInt32 = 7
                    func next(_ range: CGFloat) -> CGFloat {
                        seed = 1_664_525 &* seed &+ 1_013_904_223
                        return CGFloat(seed >> 8 & 0xFFFF) / 65_535 * range
                    }
                    for _ in 0..<60 {
                        UIColor(hue: next(1), saturation: 0.6, brightness: 0.4 + next(0.5), alpha: 1).setFill()
                        let size = 170 + next(190)
                        context.cgContext.fillEllipse(
                            in: CGRect(x: next(700) - 150, y: next(700) - 150, width: size, height: size))
                    }
                }
                if let band {
                    UIColor.black.setFill()
                    context.fill(band)
                }
                for (text, size, y) in words {
                    (text as NSString).draw(
                        at: CGPoint(x: 24, y: y),
                        withAttributes: [
                            .font: UIFont.systemFont(ofSize: size, weight: .heavy),
                            .foregroundColor: band == nil ? UIColor.blue : UIColor.white,
                        ])
                }
            }
        }
        let name = cover(busy: false, paper: .orange, [("tetra", 150, 70), ("gramm", 150, 205), ("aton", 150, 340)])
        let stacked = try await XCTUnwrapAsync(await CassettePrint.slide(name))
        XCTAssertLessThan(stacked, 0.5)
        let low = cover(
            busy: true, paper: .gray, [("NOTES", 150, 430)], band: CGRect(x: 0, y: 420, width: 600, height: 180))
        let words = try await XCTUnwrapAsync(await CassettePrint.slide(low))
        XCTAssertGreaterThan(words, 0.5)
        let plain = cover(busy: false, paper: .white, [("Small words", 60, 90)])
        let none = await CassettePrint.slide(plain)
        XCTAssertNil(none)
        // Four lines set to the right. The last one only belongs to the name through the short one above it.
        let setup = UIGraphicsImageRendererFormat()
        setup.scale = 1
        let long = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: setup).image { context in
            let wash = CGGradient(
                colorsSpace: nil, colors: [UIColor.purple.cgColor, UIColor.systemTeal.cgColor] as CFArray,
                locations: nil)
            context.cgContext.drawLinearGradient(
                wash!, start: .zero, end: CGPoint(x: 0, y: 600), options: [])
            let right = NSMutableParagraphStyle()
            right.alignment = .right
            for (n, line) in ["Gather", "ings of", "with", "Friends"].enumerated() {
                (line as NSString).draw(
                    in: CGRect(x: 0, y: 170 + CGFloat(n) * 66, width: 360, height: 90),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 68, weight: .black), .foregroundColor: UIColor.white,
                        .paragraphStyle: right,
                    ])
            }
        }
        let whole = await CassettePrint.slide(long)
        XCTAssertNotNil(whole)
    }

    private func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?) async throws -> T {
        let value = try await value()
        return try XCTUnwrap(value)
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
