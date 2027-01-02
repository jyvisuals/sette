import Foundation

/// Copies an episode while it streams, so its ads can be found. A feed’s address can hand out
/// different ads every time, so the player and the copy share the address it leads to.
enum EpisodeCopy {
    enum News: Sendable {
        /// Where the feed’s address led.
        case address(URL, partial: URL)
        /// What’s in the part that has arrived.
        case soFar(Findings)
        /// Nothing to report when the file couldn’t be read.
        case whole(URL, Findings?)
    }

    private static let folder = URL.cachesDirectory.appendingPathComponent("Episodes", isDirectory: true)

    /// A finished copy, left from earlier. Using it again keeps the same ads in the same places.
    static func file(_ id: String) -> URL? {
        guard let name = name(id) else { return nil }
        let file = folder.appendingPathComponent(name + ".mp3")
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        if let head = try? handle.read(upToCount: 16), couldBeMP3(head) { return file }
        // Earlier versions copied every kind of file and called it an MP3.
        discard(file)
        return nil
    }

    /// Throw away a copy that won’t play. Leaves downloads and everything else alone.
    static func discard(_ file: URL) {
        guard file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: file)
    }

    /// Ads can only be found in MP3s, and a player goes by a file’s name, so nothing else should be copied.
    static func couldBeMP3(_ head: Data) -> Bool {
        let bytes = [UInt8](head.prefix(16))
        guard bytes.count >= 12 else { return true }
        func spells(_ text: String, at start: Int) -> Bool { Array(text.utf8) == Array(bytes[start..<start + text.utf8.count]) }
        if spells("ftyp", at: 4) || spells("RIFF", at: 0) || spells("OggS", at: 0) || spells("fLaC", at: 0)
            || spells("caff", at: 0) || spells("#EXT", at: 0)
        {
            return false
        }
        // Bare AAC starts almost like an MP3, but with no layer.
        return !(bytes[0] == 0xFF && bytes[1] & 0xF6 == 0xF0)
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

    static func look(in file: URL, stated: Double) async -> Findings? {
        await Task.detached(priority: .userInitiated) { Splices.read(file)?.findings(stated: stated) }.value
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
    /// Attempts since the last one that brought anything.
    private var tries = 0
    private var receivedBefore: Int64 = 0
    /// Names this exact file, so the rest can’t come from another one.
    private var tag: String?
    private var head = Data()
    private var over = false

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
        tell.onTermination = { _ in
            queue.addOperation {
                self.over = true
                session.invalidateAndCancel()
            }
        }
        session.dataTask(with: request(feed)).resume()
    }

    /// Ask for the rest, once there’s a connection to ask over.
    private func carryOn(_ rest: URLRequest, in session: URLSession, after seconds: Double) {
        let queue = session.delegateQueue
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            queue.addOperation {
                guard !self.over else { return }
                if Signal.shared.connected {
                    session.dataTask(with: rest).resume()
                } else {
                    self.carryOn(rest, in: session, after: 2)
                }
            }
        }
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
            // Picking up where a dropped connection left off. Only the rest of the same file will do.
            if http.statusCode != 206, http.statusCode < 500 { over = true }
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
        tag = http.value(forHTTPHeaderField: "ETag").flatMap { $0.hasPrefix("W/") ? nil : $0 }
        tell.yield(.address(url, partial: part))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if head.count < 12 {
            head.append(data.prefix(16))
            guard EpisodeCopy.couldBeMP3(head) else {
                over = true
                dataTask.cancel()
                return
            }
        }
        do { try handle?.write(contentsOf: data) } catch {
            // Out of room, most likely.
            over = true
            dataTask.cancel()
            return
        }
        received += Int64(data.count)
        guard received >= nextLook, expected < 0 || received < expected else { return }
        nextLook = received * 2
        guard let splices = Splices.read(part), splices.steady else { return }
        // Nothing was added to a file that’s no longer than the show.
        if stated > 0, expected > 0, splices.length(of: expected, read: received) < stated + 3 {
            tell.yield(.soFar(Findings(trusted: splices.duration)))
            return
        }
        let found = splices.findings(whole: false, stated: stated)
        if !found.ads.isEmpty || found.trusted > 0 { tell.yield(.soFar(found)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let arrived = error == nil && received > 0 && (expected < 0 || received == expected)
        if !arrived, !over, let address, received > 0 {
            tries = received > receivedBefore ? 1 : tries + 1
            receivedBefore = received
            if tries < 8 {
                // Keep what has arrived. A dropped connection seldom comes straight back.
                var rest = request(address)
                rest.setValue("bytes=\(received)-", forHTTPHeaderField: "Range")
                if let tag { rest.setValue(tag, forHTTPHeaderField: "If-Range") }
                carryOn(rest, in: session, after: min(30, pow(2, Double(tries - 1))))
                return
            }
        }
        try? handle?.close()
        handle = nil
        let files = FileManager.default
        if arrived {
            try? files.removeItem(at: whole)
            if (try? files.moveItem(at: part, to: whole)) != nil {
                tell.yield(.whole(whole, Splices.read(whole)?.findings(stated: stated)))
            }
        } else {
            try? files.removeItem(at: part)
        }
        tell.finish()
    }
}
