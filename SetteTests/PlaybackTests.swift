import AVFoundation
import MediaPlayer
import SwiftUI
import XCTest

@testable import Sette

final class PlaybackTests: XCTestCase {
    func testDoorReleasesBeforeLiftAndLatchesAfterSeating() {
        let released = TapeMotion.frame(.swap, at: 0.22, landscape: false)
        XCTAssertEqual(released.open, 1)
        XCTAssertEqual(released.lift, 0.25, accuracy: 0.001)
        XCTAssertTrue(released.outgoing)
        let empty = TapeMotion.frame(.swap, at: 0.45, landscape: false)
        XCTAssertFalse(empty.outgoing)
        XCTAssertGreaterThan(empty.lift, 1.4)
        let caught = TapeMotion.frame(.swap, at: 0.70, landscape: false)
        XCTAssertEqual(caught.open, 1)
        XCTAssertEqual(caught.lift, 0.25, accuracy: 0.02)
        let closed = TapeMotion.frame(.swap, at: 1, landscape: false)
        XCTAssertEqual(closed.open, 0)
        XCTAssertEqual(closed.lift, 0, accuracy: 0.001)
        XCTAssertGreaterThan(TapeMotion.frame(.eject, at: 1, landscape: false).lift, 1.4)
    }

    func testTopSurfaceStaysAttachedAndVisibleInBothOrientations() {
        for wide in [false, true] {
            let cleared = TapeHinge(
                size: CGSize(width: 900, height: 528),
                motion: .frame(.swap, at: 0.45, landscape: wide), landscape: wide)
            let tail = CGPoint(x: 0, y: 505 * 0.987).applying(cleared.projection(.face))
            XCTAssertLessThan(tail.y, wide ? -50 : -900)
            for t in [0.22, 0.70] {
                let hinge = TapeHinge(
                    size: CGSize(width: 900, height: 528),
                    motion: .frame(.swap, at: t, landscape: wide), landscape: wide)
                for x in [0, hinge.cassetteWidth] {
                    let edge = CGPoint(x: x, y: 0).applying(hinge.projection(.face))
                    let rim = CGPoint(x: x, y: hinge.spineDepth).applying(hinge.projection(.spine))
                    let back = CGPoint(x: x, y: 0).applying(hinge.projection(.spine))
                    XCTAssertEqual(edge.x, rim.x, accuracy: 0.01)
                    XCTAssertEqual(edge.y, rim.y, accuracy: 0.01)
                    XCTAssertGreaterThan(rim.y - back.y, 40)
                    if wide { XCTAssertGreaterThan(back.y, 0) }
                }
            }
        }
    }

    func testTapeAxesAndSeekClamps() {
        let up = CGSize(width: 0, height: -60)
        let right = CGSize(width: 60, height: 0)
        XCTAssertEqual(TapeStroke.relative(right, turn: 1), up)
        XCTAssertEqual(TapeStroke.relative(up, turn: -1), right)
        let seek = TapeStroke(delta: up, landscape: true, start: 0, position: 40)
        XCTAssertEqual(seek.axis, .seek)
        XCTAssertEqual(seek.distance(up, landscape: true), 60)
        XCTAssertEqual(seek.seek(distance: 60, span: 350, duration: 100, end: 0.15), 70)
        XCTAssertEqual(seek.seek(distance: -60, span: 350, duration: 100, end: 0.12), 25)
        XCTAssertEqual(seek.seek(distance: 360, span: 350, duration: 100, end: 0.4), 100)
        XCTAssertEqual(seek.seek(distance: -240, span: 350, duration: 100, end: 0.4), 0)
        XCTAssertEqual(TapeStroke(delta: up, landscape: false, start: 0, position: 40).axis, .change)
        XCTAssertEqual(TapeStroke(delta: right, landscape: true, start: 0, position: 40).axis, .change)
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
        deck.pause()
        deck.seek(to: -5)
        XCTAssertEqual(deck.position, 0)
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
