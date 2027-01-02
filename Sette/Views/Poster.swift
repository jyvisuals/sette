import AVFoundation
import CryptoKit
import MediaPlayer
import SwiftUI

/// The tape in the deck as a picture, for the lock screen, the pill, the car and the watch. From iOS 26 on,
/// the lock screen shows it large, with reels that turn.
@MainActor final class Poster {
    enum Style: String, CaseIterable, Sendable {
        /// The front of the recorder, with the tape behind its glass.
        case deck
        /// No machine, just the tape from edge to edge.
        case tape
        /// The tape on its back, in the show’s color.
        case lying
    }

    static let style = Style.deck
    /// Three wide and four high, the way the lock screen wants it. Drawn at three times this size.
    nonisolated static let size = CGSize(width: 360, height: 480)

    let episode: String
    let progress: Double
    /// For the places with room for a square only.
    let square: UIImage
    /// The whole picture, before anything turns.
    let still: UIImage
    private let id: String
    private var moving: [Bool: Any] = [:]

    private init(_ tape: LoadedTape, square: UIImage, film: PosterFilm) {
        episode = tape.episode.id
        progress = tape.progress
        self.square = square
        still = film.still
        id = film.id
    }

    /// Whether this phone’s lock screen can show a picture that moves.
    static var moves: Bool {
        guard #available(iOS 26, *) else { return false }
        return MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork)
    }

    /// Takes a few breaths, so that nothing on the screen has to wait for it. The film is a lot to hold on to,
    /// so write it and let go.
    static func make(_ tape: LoadedTape, style: Style = Poster.style) async -> (poster: Poster, film: PosterFilm)? {
        if let image = tape.image { await CassettePrint.prepare(image, fill: tape.fill) }
        func draw(_ view: some View, _ size: CGSize, opaque: Bool) async -> UIImage? {
            await Task.yield()
            guard !Task.isCancelled else { return nil }
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            renderer.scale = 3
            renderer.isOpaque = opaque
            return renderer.uiImage
        }
        let layout = PosterLayout(style: style)
        guard let under = await draw(PosterScene(tape: tape, layout: layout, over: false), size, opaque: true),
            let over = await draw(PosterScene(tape: tape, layout: layout, over: true), size, opaque: false),
            let hub = await draw(Hub(capped: false), CGSize(width: layout.hub, height: layout.hub), opaque: false),
            let square = await draw(PosterSquare(tape: tape), CGSize(width: 280, height: 280), opaque: true)
        else { return nil }
        let words = [
            style.rawValue, tape.show.id, tape.show.artwork, tape.show.coverColor, tape.episode.id,
            tape.episode.displayTitle, tape.fill.map { "\($0)" } ?? "", "\(Int(tape.progress * 200))", "\(tape.show.speed)",
        ]
        let film = PosterFilm(
            id: words.joined(separator: "|"), under: under, over: over, hub: hub, layout: layout, progress: tape.progress,
            speed: tape.show.speed)
        return (Poster(tape, square: square, film: film), film)
    }

    /// The reels stand still when the tape does.
    @available(iOS 26, *)
    func artwork(turning: Bool) -> MPMediaItemAnimatedArtwork {
        if let made = moving[turning] as? MPMediaItemAnimatedArtwork { return made }
        let id = id
        let still = still
        let art = MPMediaItemAnimatedArtwork(
            artworkID: id + (turning ? "" : "|still"),
            previewImageRequestHandler: { _ in still },
            videoAssetFileURLRequestHandler: { _ in turning ? await PosterFilms.shared.file(id) : nil })
        moving[turning] = art
        return art
    }
}

/// Where things are on the poster, in its own points.
struct PosterLayout: Sendable {
    let style: Poster.Style
    /// The length of the tape’s long side.
    let length: CGFloat
    /// The corner of what it lies in: the deck, or nothing.
    let corner: CGPoint

    static let deckHeight: CGFloat = 386

    init(style: Poster.Style) {
        self.style = style
        switch style {
        case .deck:
            length = Self.deckHeight * 800 * 0.987 / 900
            corner = CGPoint(x: (Poster.size.width - Self.deckHeight * 528 / 900) / 2, y: 65)
        case .tape:
            length = 594
            corner = CGPoint(x: -7, y: 0)
        case .lying:
            length = 336
            corner = CGPoint(x: 12, y: 176)
        }
    }

    var hub: CGFloat { 120 * length / 800 }

    /// The middle of each reel. The one on the left of the tape feeds, and is at the top when it stands.
    var reels: [CGPoint] {
        let scale = length / 800
        return [228.5, 571.5].map { x in
            switch style {
            case .deck:
                // The deck stands on its end: its top edge is on the right.
                let unit = Self.deckHeight / 900
                return CGPoint(
                    x: corner.x + (528 - 33 - 247.5 * 0.987) * unit, y: corner.y + (55.2 + x * 0.987) * unit)
            case .tape: return CGPoint(x: corner.x + (505 - 247.5) * scale, y: corner.y + x * scale)
            case .lying: return CGPoint(x: corner.x + x * scale, y: corner.y + 247.5 * scale)
            }
        }
    }
}

/// Everything but the hubs: what lies under them, or what’s in front.
private struct PosterScene: View {
    let tape: LoadedTape
    let layout: PosterLayout
    let over: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch layout.style {
            case .deck:
                let height = PosterLayout.deckHeight
                if !over {
                    tape.show.wash.blended(with: .black, amount: 0.5)
                    ShoeboxBody().frame(width: 366, height: 460).offset(x: -3, y: 49)
                }
                ZStack(alignment: .topLeading) {
                    if !over { DeckBay() }
                    // Its long edge runs on behind the chrome.
                    face.frame(height: 482 * height / 900, alignment: .top).clipped()
                        .offset(x: 55.2 * height / 900, y: 33 * height / 900)
                    if over { DeckWindow(open: 0) }
                }
                .frame(width: height, height: height * 528 / 900)
                .standing(height, height * 528 / 900)
                .offset(x: layout.corner.x, y: layout.corner.y)
            case .tape:
                if !over { Color.black }
                face.standing(layout.length, layout.length * 505 / 800)
                    .offset(x: layout.corner.x, y: layout.corner.y)
                if over {
                    // The clock sits up here.
                    LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 74)
                }
            case .lying:
                if !over {
                    RadialGradient(
                        colors: [tape.show.wash, tape.show.wash.blended(with: .black, amount: 0.66)],
                        center: UnitPoint(x: 0.5, y: 0.57), startRadius: 60, endRadius: 330)
                }
                face.shadow(color: .black.opacity(over ? 0 : 0.5), radius: 16, y: 12)
                    .offset(x: layout.corner.x, y: layout.corner.y)
            }
        }
        .frame(width: Poster.size.width, height: Poster.size.height, alignment: .topLeading)
        .clipped()
    }

    private var face: some View {
        let scale = layout.length / 800
        return ZStack(alignment: .topLeading) {
            if over {
                // The tops of the poles shine the same way while the cogs turn around them.
                ForEach([228.5, 571.5], id: \.self) { x in
                    PoleCap().frame(width: 120 * scale, height: 120 * scale)
                        .offset(x: (x - 60) * scale, y: (247.5 - 60) * scale)
                }
                RegisterMarks().frame(width: 478 * scale, height: 135 * scale)
                    .offset(x: 161 * scale, y: 180 * scale)
            } else {
                tape.face(strip: layout.style == .lying ? 0 : 1, reels: false)
                ReelPacks(progress: tape.progress).frame(width: 478 * scale, height: 135 * scale)
                    .clipShape(Capsule())
                    .offset(x: 161 * scale, y: 180 * scale)
            }
        }
        .frame(width: layout.length, height: layout.length * 505 / 800, alignment: .topLeading)
    }
}

private struct PosterSquare: View {
    let tape: LoadedTape

    var body: some View {
        ZStack {
            // Past its chrome edge the recorder is all leather.
            ShoeboxBody().frame(width: 320, height: 420).offset(y: 40)
            tape.face(strip: 0, reels: true).frame(width: 262)
                .shadow(color: .black.opacity(0.6), radius: 7, y: 5)
        }
        .frame(width: 280, height: 280)
        .clipped()
    }
}

extension View {
    /// Drawn lying down, and stood on its end.
    fileprivate func standing(_ width: CGFloat, _ height: CGFloat) -> some View {
        rotationEffect(.degrees(90)).frame(width: height, height: width)
    }
}

extension LoadedTape {
    fileprivate func face(strip: Double, reels: Bool) -> some View {
        CassetteFace(
            image: image, title: episode.displayTitle, tint: show.tint, progress: progress, playing: false,
            speed: 1, duration: episode.duration, showName: show.title, shell: TapeStyle.shell(show),
            hand: TapeStyle.hand(show), fill: fill, wear: TapeWear(show), stripOpacity: strip, showsReels: reels)
    }
}

/// A few seconds of turning reels that end the way they began, so they can go around forever.
struct PosterFilm: Sendable {
    struct Reel: Sendable {
        let center: CGPoint
        let turns: Int
    }

    let id: String
    let under: UIImage
    let over: UIImage
    let hub: UIImage
    let reels: [Reel]
    let frames: Int
    /// How the hubs lie when nothing turns.
    let rest: Double
    /// The first picture of the film.
    let still: UIImage
    static let rate = 30

    init(
        id: String, under: UIImage, over: UIImage, hub: UIImage, layout: PosterLayout, progress: Double, speed: Double
    ) {
        self.id = id
        self.under = under
        self.over = over
        self.hub = hub
        rest = layout.style == .lying ? 0 : .pi / 2
        // Tape passes at one pace, so a full reel turns slower than an empty one. Look for a length in which
        // both come around, as close to their own pace as possible.
        let paces = [1 - progress, progress].map { (fill: Double) -> Double in
            let radius = TapeReel.radius(fill: fill, hub: 68, full: 149)
            return 172 / radius * max(0.5, min(3, speed)) / (2 * .pi)
        }
        func turns(_ frames: Int) -> [Int] {
            paces.map { max(1, Int(($0 * Double(frames) / Double(Self.rate)).rounded())) }
        }
        func fault(_ frames: Int) -> Double {
            var sum = 0.0
            for (turns, pace) in zip(turns(frames), paces) {
                sum += abs(Double(turns) * Double(Self.rate) / Double(frames) / pace - 1)
            }
            return sum
        }
        let length = (5 * Self.rate...9 * Self.rate).min { fault($0) < fault($1) } ?? 6 * Self.rate
        frames = length
        let found = zip(layout.reels, turns(length)).map { Reel(center: $0, turns: $1) }
        reels = found
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let turn = rest
        still = UIGraphicsImageRenderer(size: Poster.size, format: format).image { context in
            Self.paint(
                context.cgContext, under: under, over: over, hub: hub, at: found.map { ($0.center, turn) }, whole: true)
        }
    }

    /// Into the current UIKit context. Only the hubs change from one frame to the next.
    private static func paint(
        _ context: CGContext, under: UIImage, over: UIImage, hub: UIImage, at hubs: [(CGPoint, Double)], whole: Bool
    ) {
        let all = CGRect(origin: .zero, size: Poster.size)
        let side = hub.size.width
        context.saveGState()
        if !whole {
            context.clip(
                to: hubs.map { CGRect(x: $0.0.x - side / 2, y: $0.0.y - side / 2, width: side, height: side).integral })
        }
        under.draw(in: all)
        for (center, angle) in hubs {
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: angle)
            hub.draw(in: CGRect(x: -side / 2, y: -side / 2, width: side, height: side))
            context.restoreGState()
        }
        over.draw(in: all)
        context.restoreGState()
    }

    private func hubs(_ frame: Int) -> [(CGPoint, Double)] {
        reels.map { ($0.center, rest - 2 * .pi * Double($0.turns) * Double(frame) / Double(frames)) }
    }

    func write(to file: URL) async throws {
        let width = Int(Poster.size.width) * 3
        let height = Int(Poster.size.height) * 3
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        // The same brightness as the still picture.
        var curve = AVVideoTransferFunction_ITU_R_709_2
        if #available(iOS 18, *) { curve = AVVideoTransferFunction_IEC_sRGB }
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_500_000],
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: curve,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ])
        writer.add(input)
        let failed = CocoaError(.fileWriteUnknown)
        guard writer.startWriting() else { throw writer.error ?? failed }
        writer.startSession(atSourceTime: .zero)
        func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(Self.rate)) }
        for frame in 0..<frames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? failed }
                try await Task.sleep(for: .milliseconds(3))
            }
            let added = autoreleasepool {
                var made: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made,
                    draw(frame, into: buffer)
                else { return false }
                return adaptor.append(buffer, withPresentationTime: time(frame))
            }
            guard added else { throw writer.error ?? failed }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: time(frames))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? failed }
    }

    private func draw(_ frame: Int, into buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return false }
        // UIKit draws from the top down.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: 3, y: -3)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        still.draw(in: CGRect(origin: .zero, size: Poster.size))
        Self.paint(context, under: under, over: over, hub: hub, at: hubs(frame), whole: false)
        return true
    }
}

/// Films made before. They take a second or two to make, and can be thrown away at any time.
@MainActor final class PosterFilms {
    static let shared = PosterFilms()
    private let folder: URL
    private var jobs: [String: Task<URL?, Never>] = [:]

    init(folder: URL = URL.cachesDirectory.appendingPathComponent("Posters", isDirectory: true)) {
        self.folder = folder
    }

    private func place(_ id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name).appendingPathExtension("mp4")
    }

    /// Nil when there’s none. Waits for one that’s being made.
    func file(_ id: String) async -> URL? {
        if let job = jobs[id] { return await job.value }
        let file = place(id)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func make(_ film: PosterFilm) {
        let id = film.id
        let file = place(id)
        guard jobs[id] == nil, !FileManager.default.fileExists(atPath: file.path) else { return }
        let folder = folder
        let job = Task.detached(priority: .utility) { () -> URL? in
            let draft = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await film.write(to: draft)
                try FileManager.default.moveItem(at: draft, to: file)
                Self.tidy(folder)
                return file
            } catch {
                try? FileManager.default.removeItem(at: draft)
                return nil
            }
        }
        jobs[id] = job
        Task {
            _ = await job.value
            jobs[id] = nil
        }
    }

    /// The last few are enough.
    private nonisolated static func tidy(_ folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        for old in files.sorted(by: { date($0) > date($1) }).dropFirst(8) {
            try? FileManager.default.removeItem(at: old)
        }
    }
}
