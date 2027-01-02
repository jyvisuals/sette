import XCTest

@testable import Sette

/// Every file here is made up: real frame headers and byte rhythms, with zeros for sound.
final class AdTests: XCTestCase {
    /// Writes MP3 frames the way a steady-bitrate encoder does.
    private struct Encoder {
        var bitrate = 128
        /// Bits an encoder sets once for the whole file, such as “original”.
        var flags: UInt8 = 0x04
        var borrows = true
        private var total: Int
        private var saved = 0
        private var count = 0

        init(bitrate: Int = 128, flags: UInt8 = 0x04, borrows: Bool = true) {
            self.bitrate = bitrate
            self.flags = flags
            self.borrows = borrows
            total = 44_100 - 1 - (144_000 * bitrate) % 44_100
        }

        mutating func frames(_ seconds: Double) -> Data {
            var data = Data()
            for _ in 0..<Int((seconds * 44_100 / 1152).rounded()) { data.append(frame()) }
            return data
        }

        private mutating func frame() -> Data {
            let slots = 144_000 * bitrate
            total += slots % 44_100
            let padded = total >= 44_100
            if padded { total -= 44_100 }
            let size = slots / 44_100 + (padded ? 1 : 0)
            let level = UInt8([128: 9, 160: 10, 192: 11][bitrate]!)
            var bytes = [UInt8](repeating: 0, count: size)
            bytes[0] = 0xFF
            bytes[1] = 0xFB
            bytes[2] = level << 4 | (padded ? 2 : 0)
            bytes[3] = flags
            // Uses a little less than it has and saves the rest, up to a limit.
            let room = size - 36
            count += 1
            let used = borrows ? min(saved + room, room - 20 + (count * 37) % 50) : room - 9
            put(borrows ? saved : 0, at: 0, count: 9, in: &bytes)
            for part in 0..<4 { put(used * 2, at: 20 + 59 * part, count: 12, in: &bytes) }
            saved = borrows ? min(400, saved + room - used) : 0
            return Data(bytes)
        }

        private func put(_ value: Int, at bit: Int, count: Int, in bytes: inout [UInt8]) {
            for n in 0..<count where value >> (count - 1 - n) & 1 == 1 {
                bytes[4 + (bit + n) / 8] |= 0x80 >> UInt8((bit + n) % 8)
            }
        }
    }

    private func ad(_ seconds: Double, flags: UInt8 = 0x04, borrows: Bool = true, bitrate: Int = 128) -> Data {
        var encoder = Encoder(bitrate: bitrate, flags: flags, borrows: borrows)
        return encoder.frames(seconds)
    }

    private func splices(_ data: Data) throws -> Splices { try XCTUnwrap(Splices.read(MP3Frame.all(in: data))) }

    private func check(
        _ breaks: [AdBreak], _ expected: [(Double, Double)], file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(breaks.count, expected.count, "\(breaks)", file: file, line: line)
        for (found, real) in zip(breaks, expected) {
            XCTAssertEqual(found.start, real.0, accuracy: 0.1, file: file, line: line)
            // It may let the last of an ad through, but never cuts into the show.
            XCTAssertLessThan(found.end, real.1 + 0.1, file: file, line: line)
            XCTAssertGreaterThan(found.end, real.1 - 0.9, file: file, line: line)
        }
    }

    func testOneRecordingHasNoAds() throws {
        for bitrate in [128, 160, 192] {
            var show = Encoder(bitrate: bitrate)
            let whole = try splices(show.frames(900))
            XCTAssertEqual(whole.pieces.count, 1)
            XCTAssertEqual(whole.duration, 900, accuracy: 0.1)
            XCTAssertEqual(whole.breaks(), [])
            XCTAssertTrue(whole.steady)
        }
    }

    func testTwoBitratesAreNotSteady() throws {
        let found = try splices(ad(300) + ad(30, bitrate: 192) + ad(300))
        XCTAssertFalse(found.steady)
        check(found.breaks(), [(300, 330)])
    }

    func testAdsBetweenPartsOfAShow() throws {
        for bitrate in [128, 160, 192] {
            var show = Encoder(bitrate: bitrate)
            var data = show.frames(60)  // A cold open, as long as an ad.
            data += ad(30, bitrate: bitrate) + ad(45, bitrate: bitrate)
            data += show.frames(400)
            data += ad(60, bitrate: bitrate)
            data += show.frames(300)
            let found = try splices(data)
            XCTAssertEqual(found.roles(), [.show, .ad, .ad, .show, .ad, .show])
            check(found.breaks(), [(60, 135), (535, 595)])
        }
    }

    func testAdsAroundAShow() throws {
        var show = Encoder()
        var data = ad(30, flags: 0) + show.frames(500)
        data += ad(20, flags: 0) + show.frames(300)
        data += ad(30, flags: 0)
        check(try splices(data).breaks(), [(0, 30), (530, 550), (850, 880)])
    }

    func testEncodersThatNeverBorrowStillShowTheirJoins() throws {
        var show = Encoder(borrows: false)
        let data = show.frames(300) + ad(30, borrows: false) + ad(30, borrows: false) + show.frames(300)
        check(try splices(data).breaks(), [(300, 360)])
    }

    func testUnclearEndsAreLeftAlone() throws {
        // Nothing says whether the first piece is an ad or a cold open that was made on its own.
        let data = ad(97) + ad(1200)
        let found = try splices(data)
        XCTAssertEqual(found.roles(), [.unsure, .show])
        XCTAssertEqual(found.breaks(), [])
    }

    func testTheStatedLengthSettlesUnclearEnds() throws {
        let found = try splices(ad(97) + ad(57) + ad(1200) + ad(9))
        XCTAssertEqual(found.roles(), [.unsure, .unsure, .show, .unsure])
        // The long piece is the whole show.
        XCTAssertEqual(found.roles(stated: 1200), [.ad, .ad, .show, .ad])
        // A cold open makes up the difference.
        XCTAssertEqual(found.roles(stated: 1297), [.show, .ad, .show, .ad])
        check(found.breaks(stated: 1297), [(97, 154), (1354, 1363)])
        // Nothing adds up, so nothing gets skipped.
        XCTAssertEqual(found.breaks(stated: 1250), [])
    }

    func testShortSegmentsOfAShowAreKept() throws {
        // A news show built from separate recordings, with no ads in it at all.
        let found = try splices(ad(240) + ad(110) + ad(260) + ad(90) + ad(300))
        XCTAssertEqual(found.breaks(stated: 1000), [])
        // The same file, when the feed says the long pieces are all there is.
        check(found.breaks(stated: 800), [(240, 350), (610, 700)])
    }

    func testAFileAsLongAsTheShowHasNothingAdded() throws {
        // A cold open and a closing that were made with other settings.
        let data = ad(75, flags: 0) + ad(1800) + ad(40, flags: 0)
        check(try splices(data).breaks(), [(0, 75), (1875, 1915)])
        XCTAssertEqual(try splices(data).breaks(stated: 1915), [])
        check(try splices(data).breaks(stated: 1800), [(0, 75), (1875, 1915)])
        // The same answer before the end of it is here.
        let part = try splices(ad(75, flags: 0) + ad(200))
        XCTAssertEqual(part.length(of: 1915 * 16_000, read: 275 * 16_000), 1915, accuracy: 1)
    }

    func testPiecesAsLongAsAirtimeAreAds() throws {
        // The feed’s length fits neither way.
        let found = try splices(ad(2119) + ad(30))
        XCTAssertEqual(found.roles(stated: 2136), [.show, .ad])
        let findings = found.findings(stated: 2136)
        check(findings.ads, [(2119, 2149)])
        XCTAssertGreaterThan(findings.trusted, 2119)
        XCTAssertEqual(try splices(ad(1200) + ad(38)).roles(), [.show, .unsure])
    }

    func testTimesInTheNotesAreOnlyTrustedWhenNothingIsHidden() throws {
        XCTAssertEqual(try splices(ad(1845)).findings(stated: 1800).trusted, 0)
        XCTAssertEqual(try splices(ad(1800)).findings(stated: 1800).trusted, 1800, accuracy: 0.1)
        // No telling whether the first piece belongs to the show.
        XCTAssertEqual(try splices(ad(97) + ad(1200)).findings(stated: 1250).trusted, 0)
        XCTAssertEqual(try splices(ad(1800)).findings().trusted, 0)
        var show = Encoder()
        let data = show.frames(300) + ad(30) + show.frames(200)
        XCTAssertEqual(try splices(data).findings(whole: false, stated: 1800).trusted, 530, accuracy: 0.5)
    }

    func testSponsorsInTheNotes() {
        let notes = """
            <p>Timestamps</p><p>(00:00:00) Fascia<br>(00:01:33) Fascial Network<br>(00:07:00) Sponsors: David &amp; LMNT<br>
            (00:09:28) Fascia Anatomy</p><p>(00:24:21) Sponsor: AG1</p><p>(00:25:50) Tool: Stretch</p>
            <p>(01:53:04) Zero-Cost Support, YouTube, Sponsors</p>
            """
        XCTAssertEqual(HostReads.breaks(in: notes), [AdBreak(start: 420, end: 568), AdBreak(start: 1461, end: 1550)])
        XCTAssertEqual(
            HostReads.breaks(in: "Who gets it [2:00];\nSponsors [9:30];\nWhat helps [11:00]"),
            [AdBreak(start: 570, end: 660)])
        XCTAssertEqual(HostReads.breaks(in: "We talk about ads at 3:00. Back at 10:30."), [])
        for label in ["Sponsor: AG1", "SPONSORS: Helix", "Ad break", "Ads", "A word from our sponsors", "Today’s sponsor: Ritual"] {
            XCTAssertTrue(HostReads.isAd(label), label)
        }
        for label in ["Sponsors of terror", "Ads are everywhere", "Addiction", "How sponsors changed sport", "Ad hoc plans"] {
            XCTAssertFalse(HostReads.isAd(label), label)
        }
    }

    func testOnlyMP3sAreCopied() {
        XCTAssertFalse(EpisodeCopy.couldBeMP3(Data([0, 0, 0, 32] + Array("ftypM4A ".utf8) + [0, 0, 0, 0])))
        XCTAssertFalse(EpisodeCopy.couldBeMP3(Data([0xFF, 0xF1] + [UInt8](repeating: 0x50, count: 14))))
        XCTAssertTrue(EpisodeCopy.couldBeMP3(Data(Array("ID3".utf8) + [UInt8](repeating: 0, count: 13))))
        XCTAssertTrue(EpisodeCopy.couldBeMP3(ad(1).prefix(16)))
    }

    func testFileThatIsStillArriving() throws {
        var show = Encoder()
        let start = show.frames(200)
        let data = start + ad(30)
        let found = try splices(data)
        XCTAssertEqual(found.breaks(whole: false), [])
        check(try splices(data + show.frames(40)).breaks(whole: false), [(200, 230)])
    }

    func testTagsInTheMiddleMarkAJoin() throws {
        var show = Encoder()
        let tag = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 1, 0]) + Data(repeating: 0, count: 128)
        let data = tag + show.frames(300) + tag + ad(30) + tag + show.frames(300)
        check(try splices(data).breaks(), [(300, 330)])
    }

    func testOtherFilesAreNotRead() {
        XCTAssertNil(Splices.read(MP3Frame.all(in: Data(repeating: 0, count: 3_000_000))))
        XCTAssertNil(Splices.read(MP3Frame.all(in: Data([0, 0, 0, 32] + Array("ftypM4A ".utf8)) + Data(repeating: 9, count: 5000))))
    }
}
