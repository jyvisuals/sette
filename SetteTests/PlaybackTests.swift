import AVFoundation
import MediaPlayer
import XCTest

@testable import Sette

final class PlaybackTests: XCTestCase {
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
