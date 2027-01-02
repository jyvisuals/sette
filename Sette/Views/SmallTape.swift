import CryptoKit
import SwiftUI

/// The print and shell are cached per show. The window belongs to the episode,
/// so seeking, pausing and changing playback speed never invalidate the artwork.
struct SmallTape: View {
    @Environment(Session.self) private var model: Session?
    @Environment(\.displayScale) private var scale
    let show: Podcast
    let episode: Episode
    let width: CGFloat
    @State private var picture: (key: String, image: UIImage)?

    private var fill: Double? { model?.coverFill(show) }
    private var key: String {
        Self.key(show, fill: fill, pixels: width * scale)
    }

    static func key(_ show: Podcast, fill: Double?, pixels: CGFloat) -> String {
        [
            show.title, show.artwork, show.tint.description, fill.map { "\($0)" } ?? "", "\(Int(pixels))",
            "\(TapeWear(show).stage)",
        ].joined(separator: "|")
    }

    var body: some View {
        let key = key
        ZStack {
            if let image = TapeShelf.cached(key) ?? (picture?.key == key ? picture?.image : nil) {
                Image(uiImage: image).resizable()
            } else {
                RoundedRectangle(cornerRadius: width * 0.032).fill(Color(hex: "#1B171E"))
                    .overlay {
                        RoundedRectangle(cornerRadius: width * 0.032).strokeBorder(.white.opacity(0.12), lineWidth: 1)
                    }
            }
        }
        .frame(width: width, height: width * 505 / 800)
        .overlay {
            CaseReels(episode: episode, scale: width / 800)
                .offset(y: -5 * width / 800)
        }
        .shadow(color: .black.opacity(0.5), radius: 2.5, y: 2)
        .accessibilityHidden(true)
        .task(id: key) {
            // Hold on to it. iOS empties the cache when Sette isn’t on the screen.
            if let image = TapeShelf.cached(key) {
                picture = (key, image)
                return
            }
            if let image = await TapeShelf.stored(key) {
                picture = (key, image)
                return
            }
            var cover: UIImage?
            if let url = URL.podcast(show.artwork) { cover = await Artwork.shared.thumbnail(url, pixels: 512) }
            guard !Task.isCancelled else { return }
            if let cover, show.coverColor.isEmpty { model?.learnColor(show.id, from: cover) }
            if let image = await TapeShelf.draw(show, cover: cover, fill: fill, pixels: width * scale, key: key),
                !Task.isCancelled
            {
                picture = (key, image)
            }
        }
    }
}

/// Only the current episode reads the playback clock. The other visible
/// rows use saved progress and do not install a display timer.
private struct CaseReels: View {
    @Environment(Session.self) private var model
    let episode: Episode
    let scale: CGFloat

    var body: some View {
        let deck = model.deck
        let current = deck.currentID == episode.id
        let item = current ? deck.episode ?? episode : episode
        let running = current && deck.playing && !deck.waiting && !model.playerVisible && model.returning == nil
        ReelsWindow(
            scale: scale, progress: item.fraction, playing: running, speed: current ? deck.speed : 1,
            duration: item.duration > 0 ? item.duration : 1800, staticPack: !current
        )
        .id(item.id)
    }
}

/// Small tapes that were drawn before, in memory and on disk.
@MainActor enum TapeShelf {
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()
    private nonisolated static let folder = URL.cachesDirectory.appendingPathComponent("Tapes", isDirectory: true)

    static func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    private nonisolated static func file(_ key: String) -> URL {
        // Count up when the drawing changes, so old pictures aren’t used again.
        let name = SHA256.hash(data: Data("4|\(key)".utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name).appendingPathExtension("png")
    }

    private static func keep(_ image: UIImage, _ key: String) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        memory.setObject(image, forKey: key as NSString, cost: Int(pixels * 4))
    }

    static func stored(_ key: String) async -> UIImage? {
        let image = await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: file(key).path).map { $0.preparingForDisplay() ?? $0 }
        }.value
        if let image { keep(image, key) }
        return image
    }

    static func draw(_ show: Podcast, cover: UIImage?, fill: Double?, pixels: CGFloat, key: String) async -> UIImage? {
        if let cover { await CassettePrint.prepare(cover, fill: fill) }
        guard !Task.isCancelled else { return nil }
        let face = CassetteFace(
            image: cover, title: "", tint: show.tint, progress: 0, playing: false, speed: 1, showName: show.title,
            shell: TapeStyle.shell(show), fill: fill, wear: TapeWear(show), stripOpacity: 0, showsReels: false)
        let renderer = ImageRenderer(content: face.frame(width: 400, height: 252.5))
        renderer.scale = pixels / 400
        guard let image = renderer.uiImage else { return nil }
        // Without its cover it isn’t finished, so don’t remember it.
        guard cover != nil || show.artwork.isEmpty else { return image }
        keep(image, key)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? image.pngData()?.write(to: file(key), options: .atomic)
        }
        return image
    }
}
