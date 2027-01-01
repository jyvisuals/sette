import XCTest

@testable import Sette

final class FeedTests: XCTestCase {
    let now = 2_000_000_000.0
    func testRemainingListeningTime() {
        var e = Episode(id: "A", showID: "S", title: "Path", published: now, duration: 1800, position: 1619)
        XCTAssertTrue(e.qualifiesForResume(speed: 1))
        e.position = 1620
        XCTAssertTrue(e.qualifiesForResume(speed: 1))
        XCTAssertFalse(e.qualifiesForResume(speed: 1.1))
        e.position = 1621
        XCTAssertFalse(e.qualifiesForResume(speed: 1))
        XCTAssertTrue(e.qualifiesForResume(speed: 0.5))
        e.duration = 10000
        e.position = 9700
        XCTAssertFalse(e.qualifiesForResume(speed: 1))
        e.position = 300
        XCTAssertTrue(e.qualifiesForResume(speed: 1))
        e.position = 299
        XCTAssertFalse(e.qualifiesForResume(speed: 1))
    }
}
