import Foundation

/// Copies an episode while it streams, so its ads can be found. A feed’s address can hand out
/// different ads every time, so the player and the copy share the address it leads to.
enum EpisodeCopy {
    enum News: Sendable {
        /// Where the feed’s address led.
        case address(URL)
        /// Ads in the part that has arrived.
        case soFar([AdBreak])
        case whole(URL, [AdBreak], length: Double?)
    }

    private static let folder = URL.cachesDirectory.appendingPathComponent("Episodes", isDirectory: true)

    /// A finished copy, left from earlier. Using it again keeps the same ads in the same places.
    static func file(_ id: String) -> URL? {
        guard let name = name(id) else { return nil }
        let file = folder.appendingPathComponent(name + ".mp3")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Stops when whoever is listening for news does.
    static func make(from feed: URL, id: String, stated: Double) -> AsyncStream<News> {
        AsyncStream { tell in
            guard let name = name(id) else { return tell.finish() }
            prune()
            Fetch(
                part: folder.appendingPathComponent(name + "-" + UUID().uuidString.prefix(6) + ".part"),
                whole: folder.appendingPathComponent(name + ".mp3"), stated: stated, tell: tell
            ).start(feed)
        }
    }

    static func ads(in file: URL, stated: Double) async -> (breaks: [AdBreak], length: Double)? {
        await Task.detached(priority: .userInitiated) {
            Splices.read(file).map { ($0.breaks(stated: stated), $0.duration) }
        }.value
    }

    private static func name(_ id: String) -> String? {
        !id.isEmpty && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } ? id : nil
    }

    /// Keep the last three. The system clears the rest of this folder when it needs the room.
    private static func prune() {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let all = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        func age(_ file: URL) -> Date {
            (try? file.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
        }
        for file in all.sorted(by: { age($0) > age($1) }).dropFirst(2) { try? files.removeItem(at: file) }
    }
}

/// Writes an episode to disk as it arrives, looking for ads along the way.
private final class Fetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    // Everything that changes is only touched on the session’s own queue.
    private let part: URL
    private let whole: URL
    private let stated: Double
    private let tell: AsyncStream<EpisodeCopy.News>.Continuation
    private var handle: FileHandle?
    private var address: URL?
    private var received: Int64 = 0
    private var expected: Int64 = -1
    private var nextLook: Int64 = 3_000_000
    private var tries = 0

    init(part: URL, whole: URL, stated: Double, tell: AsyncStream<EpisodeCopy.News>.Continuation) {
        self.part = part
        self.whole = whole
        self.stated = stated
        self.tell = tell
    }

    func start(_ feed: URL) {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: queue)
        tell.onTermination = { _ in queue.addOperation { session.invalidateAndCancel() } }
        session.dataTask(with: request(feed)).resume()
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        // In Low Data Mode, one stream is enough.
        request.allowsConstrainedNetworkAccess = false
        return request
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse, let url = http.url else { return completionHandler(.cancel) }
        if address != nil {
            // Picking up where a dropped connection left off.
            completionHandler(http.statusCode == 206 ? .allow : .cancel)
            return
        }
        guard http.statusCode == 200, http.mimeType?.hasPrefix("text/") != true,
            FileManager.default.createFile(atPath: part.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: part)
        else { return completionHandler(.cancel) }
        self.handle = handle
        address = url
        expected = http.expectedContentLength
        tell.yield(.address(url))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch {
            // Out of room, most likely.
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        guard received >= nextLook, expected < 0 || received < expected else { return }
        nextLook = received * 2
        guard let splices = Splices.read(part), splices.steady else { return }
        let found = splices.breaks(whole: false)
        if !found.isEmpty { tell.yield(.soFar(found)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let arrived = error == nil && received > 0 && (expected < 0 || received == expected)
        let stopped = (error as? URLError)?.code == .cancelled
        if !arrived, !stopped, let address, tries < 3, received > 0 {
            tries += 1
            var rest = request(address)
            rest.setValue("bytes=\(received)-", forHTTPHeaderField: "Range")
            session.dataTask(with: rest).resume()
            return
        }
        try? handle?.close()
        handle = nil
        let files = FileManager.default
        if arrived {
            try? files.removeItem(at: whole)
            if (try? files.moveItem(at: part, to: whole)) != nil {
                let splices = Splices.read(whole)
                tell.yield(.whole(whole, splices?.breaks(stated: stated) ?? [], length: splices?.duration))
            }
        } else {
            try? files.removeItem(at: part)
        }
        tell.finish()
    }
}
