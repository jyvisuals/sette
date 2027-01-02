import Foundation

/// Where an MP3 was cut and joined. Ad servers build an episode by laying separately made MP3s
/// end to end, and each join leaves marks in the frame headers. Reading them is quick, because
/// no sound gets decoded.
struct Splices: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        var start: Double
        var end: Double
        /// Pieces made with the same encoder and settings share a number.
        var maker: Int
        /// Taken from the middle of a longer recording. Nobody does that to an ad.
        var cut: Bool
        /// Earlier pieces it could go on from, going by how the two ends fit.
        var fits: [Int] = []
        var length: Double { end - start }
    }

    var duration: Double
    var pieces: [Piece]
    /// One bitrate from start to end, so a player gets the times right even in a stream.
    var steady: Bool
    /// In thousands of bits a second. Zero when it isn’t steady.
    var bitrate = 0

    /// How long a file is going to be, from the part that’s here.
    func length(of bytes: Int64, read: Int64) -> Double {
        bitrate > 0 ? duration + Double(max(0, bytes - read)) / Double(bitrate * 125) : duration
    }

    /// Nil when the file isn’t an MP3, or is too short to say.
    static func read(_ file: URL) -> Splices? {
        guard let data = try? Data(contentsOf: file, options: .alwaysMapped) else { return nil }
        return read(MP3Frame.all(in: data))
    }

    static func read(_ frames: [MP3Frame]) -> Splices? {
        guard frames.count > 400, let last = frames.last else { return nil }
        let joins = joins(frames)
        var starts = [0] + joins.map(\.index)
        let duration = last.time + last.length
        var makers: [Maker] = []
        var pieces: [Piece] = []
        for n in starts.indices {
            let start = starts[n]
            let end = n + 1 < starts.count ? starts[n + 1] : frames.count
            let maker = Maker(frames[start..<end])
            let known = makers.firstIndex(of: maker) ?? makers.count
            if known == makers.count { makers.append(maker) }
            var piece = Piece(start: 0, end: 0, maker: known, cut: false)
            let opening = Rhythm(frames[start..<end].prefix(150))
            if n > 0, frames[start].borrowed > 0 || opening.startsFresh == false {
                piece.cut = true
                var late = 0
                if !joins[n - 1].sure {
                    // The rhythm of the show can match the ad’s for half a second before they part.
                    // Shows mostly pick up in a pause, so look for one. If there’s none, play it safe.
                    late = opening.reach(before: frames[starts[n - 1]..<start])
                    let pause = (1...max(1, late)).first { back in
                        frames[start - back].used <= 8 && frames[start - back - 1].used > 8
                    }
                    if let pause, frames[(start - pause)..<start].allSatisfy({ $0.used <= 8 }) {
                        starts[n] -= pause
                        late = 0
                    } else {
                        starts[n] -= late
                    }
                }
                let moved = Rhythm(frames[starts[n]..<end].prefix(150))
                piece.fits = pieces.indices.filter { earlier in
                    pieces[earlier].maker == known
                        && moved.goesOn(
                            from: Rhythm(frames[starts[earlier]..<starts[earlier + 1]].suffix(150)), late: late)
                }
            }
            pieces.append(piece)
        }
        for n in pieces.indices {
            pieces[n].start = frames[starts[n]].time
            pieces[n].end = n + 1 < starts.count ? frames[starts[n + 1]].time : duration
        }
        let steady = makers.allSatisfy { $0.bitrate > 0 && $0.bitrate == makers[0].bitrate }
        return Splices(duration: duration, pieces: pieces, steady: steady, bitrate: steady ? makers[0].bitrate : 0)
    }

    private struct Maker: Equatable {
        var kind: Int
        var rate: Int
        /// Zero when it changes along the way.
        var bitrate: Int
        var borrows: Bool

        init(_ frames: ArraySlice<MP3Frame>) {
            let middle = frames[frames.startIndex + frames.count / 2]
            kind = middle.kind
            rate = middle.rate
            bitrate = frames.allSatisfy { $0.bitrate == middle.bitrate } ? middle.bitrate : 0
            borrows = frames.filter { $0.borrowed > 0 }.count * 2 > frames.count
        }
    }

    private struct Clue {
        var index: Int
        var weight: Int
    }

    /// The frames that begin a new piece. Unsure ones may be up to half a second late.
    static func joins(_ frames: [MP3Frame]) -> [(index: Int, sure: Bool)] {
        let count = frames.count
        guard count > 2 else { return [] }
        var clues = rateChanges(frames).map { Clue(index: $0, weight: 3) }
        var wasted: [Int] = []
        var orphans: [Int] = []
        for i in 1..<count {
            let a = frames[i - 1]
            let b = frames[i]
            if b.opensFile || a.kind != b.kind || a.rate != b.rate { clues.append(Clue(index: i, weight: 3)) }
            // It needs sound data that isn’t there, so what came before it was cut away.
            if b.borrowed > a.left { orphans.append(i) }
            // The encoder was saving space for a next frame that never came.
            if b.borrowed == 0, a.left > 0 { wasted.append(i) }
        }
        // Silence, and encoders that never save space, do these things on every frame.
        clues += alone(orphans, within: 50).map { Clue(index: $0, weight: 2) }
        // One that falls quiet may just be a pause in the show, so it needs a second opinion.
        clues += alone(wasted, within: 50).map { Clue(index: $0, weight: frames[$0].used > 8 ? 2 : 0) }
        clues += alone(rhythmBreaks(frames), within: 120).map { Clue(index: $0, weight: 1) }
        clues.sort { ($0.index, -$0.weight) < ($1.index, -$1.weight) }

        // Several marks usually sit within a second of the same join. The surest one places it.
        // A broken rhythm shows up a little late, so an earlier mark beats it.
        var joins: [(index: Int, sure: Bool)] = []
        var group: [Clue] = []
        func close() {
            let best = group.map(\.weight).max() ?? 0
            if best > 0, let first = group.first(where: { best == 1 || $0.weight == best }) {
                joins.append((first.index, first.weight != 1))
            }
            group = []
        }
        for clue in clues {
            if let first = group.first, clue.index - first.index > 40 { close() }
            group.append(clue)
        }
        close()
        return joins
    }

    /// The marks with at most one other close by. In a crowd they mean nothing.
    private static func alone(_ marks: [Int], within reach: Int) -> [Int] {
        marks.indices.filter { n in
            let crowded = (n >= 2 && marks[n] - marks[n - 2] <= reach)
                || (n + 2 < marks.count && marks[n + 2] - marks[n] <= reach)
                || (n >= 1 && n + 1 < marks.count && marks[n + 1] - marks[n - 1] <= reach)
            return !crowded
        }.map { marks[$0] }
    }

    /// Frames where one steady bitrate gives way to another.
    private static func rateChanges(_ frames: [MP3Frame]) -> [Int] {
        var runs: [Range<Int>] = []
        var start = 0
        for i in 1...frames.count where i == frames.count || frames[i].bitrate != frames[start].bitrate {
            runs.append(start..<i)
            start = i
        }
        return zip(runs, runs.dropFirst()).filter { $0.count >= 80 && $1.count >= 80 }.map { $1.lowerBound }
    }

    /// At a steady bitrate, frames don’t divide evenly into bytes, so encoders add a spare byte to
    /// most of them in a fixed rhythm. A join starts the rhythm over.
    private static func rhythmBreaks(_ frames: [MP3Frame]) -> [Int] {
        var breaks: [Int] = []
        var rhythm = Rhythm()
        for (i, frame) in frames.enumerated() {
            if i > 0, frame.bitrate != frames[i - 1].bitrate || frame.kind != frames[i - 1].kind { rhythm = Rhythm() }
            if !rhythm.hear(frame) {
                breaks.append(i)
                rhythm = Rhythm()
                _ = rhythm.hear(frame)
            }
        }
        return breaks
    }

    /// Follows the spare bytes of a steady-bitrate encoder. Each frame adds a fraction of a byte to a
    /// running total, and every time the total passes a whole byte, the frame gets a spare one.
    struct Rhythm {
        private var step = 0
        private var whole = 1
        private var heard = 0
        private var spare = 0
        /// What the total was before the first frame: at least `low`, less than `high`.
        private var low = Int.min
        private var high = Int.max

        init() {}

        init(_ frames: ArraySlice<MP3Frame>) {
            for frame in frames where !hear(frame) { return }
        }

        /// False when this frame doesn’t fit what came before.
        mutating func hear(_ frame: MP3Frame) -> Bool {
            if heard == 0 {
                whole = frame.rate
                step = frame.slots % frame.rate
            }
            heard += 1
            guard step > 0 else { return true }
            if frame.padded { spare += 1 }
            low = max(low, spare * whole - heard * step)
            high = min(high, spare * whole - heard * step + whole)
            return low < high
        }

        /// Some rates divide evenly and have no rhythm. Otherwise this needs two seconds to be sure.
        private var telling: Bool { step > 0 && heard >= 75 && low < high }

        /// Whether the rhythm starts the way it does at the top of a file. Nil when there’s no telling.
        var startsFresh: Bool? {
            guard telling else { return nil }
            // The total starts at nothing, or a hair short of the first spare byte. The join may be a frame off.
            return [0, whole - 1 - step].contains { fresh in
                [0, step, -step].contains { holds(fresh + $0) }
            }
        }

        /// Whether it picks up where the other left off, give or take the few frames a cut can lose.
        /// This one may really have started up to `late` frames after its first.
        func goesOn(from other: Rhythm, late: Int = 0) -> Bool {
            guard telling, other.telling, step == other.step, whole == other.whole else { return false }
            return (-1 - late...3).contains { holds(other.middle + (other.heard + $0) * step) }
        }

        /// How many of the frames right before these keep the same time.
        func reach(before: ArraySlice<MP3Frame>) -> Int {
            guard telling else { return 0 }
            var total = middle
            var count = 0
            for frame in before.reversed().prefix(30) {
                total = ((total - step) % whole + whole) % whole
                guard frame.padded == (total + step >= whole) else { break }
                count += 1
            }
            return count
        }

        private var middle: Int { low + (high - low) / 2 }

        private func holds(_ total: Int) -> Bool {
            let total = ((total % whole) + whole) % whole
            return low <= total && total < high
        }
    }
}

/// The parts of an MP3 frame header that give joins away.
struct MP3Frame: Sendable {
    var time: Double
    var length: Double
    /// Bytes of its sound data that were stored in earlier frames.
    var borrowed: Int
    /// Bytes it has for sound data.
    var room: Int
    /// Bytes its sound takes.
    var used: Int
    var padded: Bool
    /// Kilobits a second.
    var bitrate: Int
    /// Samples a second.
    var rate: Int
    /// Frame size times the sample rate, before rounding.
    var slots: Int
    /// Settings that an encoder never changes halfway.
    var kind: Int
    /// The start of another file: a tag, an information frame, or stray bytes came first.
    var opensFile: Bool

    /// Bytes still free for the next frame.
    var left: Int { max(0, borrowed + room - used) }

    private static let rates1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    private static let rates2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]

    private struct Header {
        var first: Bool
        var bitrate: Int
        var rate: Int
        var slots: Int
        var size: Int
        var padded: Bool
        var mono: Bool
        var guarded: Bool
        var kind: Int
    }

    private static func header(_ b: UnsafeRawBufferPointer, _ i: Int) -> Header? {
        guard i >= 0, i + 4 <= b.count, b[i] == 0xFF, b[i + 1] & 0xE0 == 0xE0, (b[i + 1] >> 1) & 3 == 1 else { return nil }
        let version = Int(b[i + 1] >> 3) & 3
        let level = Int(b[i + 2] >> 4)
        let step = Int(b[i + 2] >> 2) & 3
        guard version != 1, level > 0, level < 15, step < 3 else { return nil }
        let first = version == 3
        let bitrate = first ? rates1[level] : rates2[level]
        let rate = [44_100, 48_000, 32_000][step] / (first ? 1 : version == 2 ? 2 : 4)
        let slots = (first ? 144_000 : 72_000) * bitrate
        let padded = (b[i + 2] >> 1) & 1 == 1
        let mono = b[i + 3] >> 6 == 3
        let size = slots / rate + (padded ? 1 : 0)
        guard size > 40 else { return nil }
        return Header(
            first: first, bitrate: bitrate, rate: rate, slots: slots, size: size, padded: padded, mono: mono,
            guarded: b[i + 1] & 1 == 0,
            // Version, error check, mono, and the copyright and emphasis bits.
            kind: Int(b[i + 1] & 0x1F) << 8 | (mono ? 0x80 : 0) | Int(b[i + 3] & 0x0F))
    }

    private static func bits(_ b: UnsafeRawBufferPointer, _ byte: Int, _ bit: Int, _ count: Int) -> Int {
        var value = 0
        for n in bit..<bit + count {
            value = value << 1 | Int(b[byte + n >> 3] >> UInt8(7 - n & 7)) & 1
        }
        return value
    }

    static func all(in data: Data) -> [MP3Frame] {
        data.withUnsafeBytes { b in
            var frames: [MP3Frame] = []
            frames.reserveCapacity(b.count / 380)
            var i = 0
            var time = 0.0
            var inStep = false
            var fresh = false
            while i + 44 < b.count {
                // A tag can sit at the front of every file that was joined.
                if b[i] == 0x49, b[i + 1] == 0x44, b[i + 2] == 0x33, b[i + 6] | b[i + 7] | b[i + 8] | b[i + 9] < 0x80 {
                    i += 10 + (Int(b[i + 6]) << 21 | Int(b[i + 7]) << 14 | Int(b[i + 8]) << 7 | Int(b[i + 9]))
                    fresh = true
                    continue
                }
                guard let h = header(b, i), inStep || follows(b, i + h.size) else {
                    i += 1
                    inStep = false
                    fresh = true
                    continue
                }
                let side = i + 4 + (h.guarded ? 2 : 0)
                let sideSize = h.first ? (h.mono ? 17 : 32) : (h.mono ? 9 : 17)
                let channels = h.mono ? 1 : 2
                let parts = h.first ? channels * 2 : channels
                let stride = h.first ? 59 : 63
                var at = h.first ? 9 + (h.mono ? 5 : 3) + 4 * channels : 8 + channels
                var used = 0
                for _ in 0..<parts {
                    used += bits(b, side, at, 12)
                    at += stride
                }
                let tag = side + sideSize
                let info = tag + 4 <= b.count
                    && (b[tag] == 0x58 && b[tag + 1] == 0x69 && b[tag + 2] == 0x6E && b[tag + 3] == 0x67  // Xing
                        || b[tag] == 0x49 && b[tag + 1] == 0x6E && b[tag + 2] == 0x66 && b[tag + 3] == 0x6F)  // Info
                let length = Double(h.first ? 1152 : 576) / Double(h.rate)
                if info && frames.isEmpty {
                    // Players read this one and don’t play it.
                    i += h.size
                    inStep = true
                    continue
                }
                frames.append(
                    MP3Frame(
                        time: time, length: length, borrowed: bits(b, side, 0, h.first ? 9 : 8),
                        room: max(0, h.size - 4 - (h.guarded ? 2 : 0) - sideSize), used: (used + 7) / 8, padded: h.padded,
                        bitrate: h.bitrate, rate: h.rate, slots: h.slots, kind: h.kind,
                        opensFile: (fresh || info) && !frames.isEmpty))
                fresh = false
                inStep = true
                time += length
                i += h.size
            }
            return frames
        }
    }

    /// Two headers in a row are no accident.
    private static func follows(_ b: UnsafeRawBufferPointer, _ i: Int) -> Bool {
        i + 4 > b.count || header(b, i) != nil || b[i] == 0x49 && b[i + 1] == 0x44 && b[i + 2] == 0x33
    }
}
