#if targetEnvironment(simulator)
    import AVFoundation
    import Foundation

    /// Isolated UI-test library. Nothing here is compiled into a phone archive.
    enum SimulatorFixtures {
        static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-sample-library") }
        static let folder = URL.temporaryDirectory.appendingPathComponent("SetteUITests", isDirectory: true)

        static func silence() throws -> URL {
            let url = folder.appendingPathComponent("silence.wav")
            if FileManager.default.fileExists(atPath: url.path) { return url }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1),
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)
            else { throw LibraryError.missingURL }
            buffer.frameLength = 8000
            buffer.floatChannelData?[0].initialize(repeating: 0, count: 8000)
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            for _ in 0..<720 { try file.write(from: buffer) }
            return url
        }

        static func load(_ library: Library) async throws -> URL {
            let instant = Date.now.timeIntervalSince1970
            let inputs: [(String, String, String, String, Bool)] = [
                ("Sounding Lines", "A night aboard the last lightship", "#CD7164", "#51292A", true),
                ("Common Ground", "What happens after the tide goes out?", "#99BD8B", "#233C39", false),
                ("Paper Route", "The printers who made a city", "#F3BC56", "#55322F", false),
                ("Between Floors", "A short history of doorbells", "#827ACA", "#29273C", false),
                ("Station Twelve", "A walk in the winter garden", "#ED8B5C", "#4F332E", true),
                ("Circuit Break", "A very small transistor", "#8AB8DD", "#193F5E", false),
                ("The Fifth Window", "An orbit in the afternoon", "#E2C574", "#484443", false),
                ("Public Space", "Who owns the sidewalk?", "#AB78D9", "#312244", true),
            ]
            let notes = """
                A few miles from shore, a floating lighthouse once kept ships off the rocks. Tonight we meet the people who stayed up to keep it lit.

                The deck creaks, the bell swings, and the keeper reads the weather. Each sound is a clue to how the ship worked.

                """
            for (index, tuple) in inputs.enumerated() {
                let id = "sample-show-\(index)"
                let show = Podcast(
                    id: id, title: tuple.0, author: "North Cape Radio", category: "Society", color: tuple.2,
                    background: tuple.3, added: instant - 40 * .day, deep: tuple.4, lastPublished: instant)
                try await library.insertShow(show)
                let episode = Episode(
                    id: "sample-\(index)", showID: id, title: tuple.1, published: instant - .day * Double(index) / 2,
                    duration: index == 0 ? 720 : Double(1050 + index * 125),
                    position: index < 4 ? Double(120 + index * 25) : 0,
                    played: index < 4 ? instant - Double(index + 1) * 3600 : 0,
                    notes: String(repeating: notes, count: 8))
                try await library.insertEpisode(episode)
                if ProcessInfo.processInfo.arguments.contains("-long-feed") {
                    for day in [5, 9, 15, 32, 45] {
                        try await library.insertEpisode(
                            Episode(
                                id: "extra-\(index)-\(day)", showID: id, title: "Dispatch \(day)",
                                published: instant - Double(day) * .day, duration: 1440))
                    }
                }
                for history in 1...4 {
                    let old = Episode(
                        id: "past-\(index)-\(history)", showID: id, title: "A previous story, part \(history)",
                        published: instant - Double(10 + history) * .day, duration: Double(3900 - index * 180),
                        played: instant - Double(history) * .day, completed: true, archived: true)
                    try await library.insertEpisode(old)
                }
            }
            return try silence()
        }

        static func picks() -> [Pick] {
            ["After the Storm", "Ink and Water", "The Telescope"].enumerated().map { n, title in
                let show = Podcast(
                    id: "pick-show-\(n)", title: title, color: "#B68DD0", subscribed: false, deep: n == 1)
                let episode = Episode(
                    id: "pick-\(n)", showID: show.id,
                    title: ["The disappearing dunes", "A print made from rain", "The long way home"][n],
                    published: Date.now.timeIntervalSince1970, duration: 2200, sample: true)
                return Pick(
                    id: String(n), show: show, episode: episode,
                    why: [
                        "Because you finished 4 of Sounding Lines lately", "More about rain, after “The flood year”",
                        "A wild card. You don’t follow any comedy shows",
                    ][n])
            }
        }
    }
#endif
