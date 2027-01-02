import Foundation

/// Saves episodes to the phone. iOS carries on with them by itself when Sette is closed or the phone is locked.
@MainActor @Observable
final class Downloads {
    static let setting = "saveNext"
    /// How much of Next is kept on the phone.
    static let ahead = 5

    private(set) var queued: Set<String> = []
    private(set) var saved: Set<String> = []
    /// Saved because they were next. These are cleared once they have been heard.
    private(set) var automatic: Set<String> {
        didSet { UserDefaults.standard.set(Array(automatic), forKey: "automaticDownloads") }
    }
    /// Words for whoever asked for a download.
    @ObservationIgnored var tell: ((String) -> Void)?
    @ObservationIgnored private var asked: Set<String> = []
    /// What a broken download already had.
    @ObservationIgnored private var leftovers: [String: Data] = [:]
    @ObservationIgnored private var failures: [String: Int] = [:]
    @ObservationIgnored private var courier: Courier?

    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Audio", isDirectory: true)

    init() {
        automatic = Set(UserDefaults.standard.stringArray(forKey: "automaticDownloads") ?? [])
        look()
    }

    private func look() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        saved = Set(contents.map { $0.deletingPathExtension().lastPathComponent })
    }

    /// Hear what iOS did while Sette was away.
    func connect() {
        guard courier == nil else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var path = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? path.setResourceValues(values)
        let courier = Courier(folder: folder) { [weak self] id, outcome in
            Task { @MainActor in self?.arrived(id, outcome) }
        }
        self.courier = courier
        Task {
            queued.formUnion(await courier.waiting())
            look()
        }
    }

    func url(for episode: Episode) -> URL? { file(for: episode) ?? URL.podcast(episode.audio) }

    /// The saved episode, if it’s on the phone.
    func file(for episode: Episode) -> URL? {
        guard saved.contains(episode.id), let file = fileURL(episode),
            FileManager.default.fileExists(atPath: file.path)
        else { return nil }
        return file
    }

    private func fileURL(_ episode: Episode) -> URL? {
        guard !episode.id.isEmpty, episode.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        let suffix = URL.podcast(episode.audio)?.pathExtension.lowercased() ?? ""
        let ext = ["m4a", "aac", "mp4", "wav", "caf", "mp3"].contains(suffix) ? suffix : "mp3"
        return folder.appendingPathComponent(episode.id).appendingPathExtension(ext)
    }

    func toggle(_ episode: Episode) {
        let id = episode.id
        if saved.contains(id) {
            if !remove(id) { tell?("Couldn’t remove this download.") }
        } else if queued.contains(id) {
            cancel(id)
        } else {
            failures[id] = nil
            save(episode, byHand: true)
        }
    }

    private func save(_ episode: Episode, byHand: Bool) {
        let id = episode.id
        guard let destination = fileURL(episode), let source = URL.podcast(episode.audio) else {
            if byHand { tell?("This episode has no audio link.") }
            return
        }
        connect()
        // It may have come in already, while it was playing.
        if destination.pathExtension == "mp3", let copy = EpisodeCopy.file(id),
            (try? FileManager.default.copyItem(at: copy, to: destination)) != nil
        {
            saved.insert(id)
            if byHand { tell?("Saved for offline listening") }
            return
        }
        queued.insert(id)
        if byHand { asked.insert(id) }
        courier?.start(
            destination.lastPathComponent, from: source, rest: leftovers.removeValue(forKey: id), sparing: !byHand)
    }

    private func cancel(_ id: String) {
        queued.remove(id)
        asked.remove(id)
        automatic.remove(id)
        courier?.cancel(id)
    }

    @discardableResult private func remove(_ id: String) -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in contents where file.deletingPathExtension().lastPathComponent == id {
            guard (try? FileManager.default.removeItem(at: file)) != nil else { return false }
        }
        saved.remove(id)
        automatic.remove(id)
        return true
    }

    private func arrived(_ id: String, _ outcome: Courier.Outcome) {
        let wasAsked = asked.remove(id) != nil
        queued.remove(id)
        switch outcome {
        case .saved:
            saved.insert(id)
            failures[id] = nil
            if wasAsked { tell?("Saved for offline listening") }
        case .failed(let rest):
            leftovers[id] = rest
            failures[id, default: 0] += 1
            automatic.remove(id)
            if wasAsked { tell?("Download failed. Try again on a better connection.") }
        case .cancelled: break
        }
    }

    /// Keep the next few tapes on the phone, and clear the ones that have been heard. `playing` is in the deck.
    func stock(_ next: [Episode], playing: String?) {
        let on = UserDefaults.standard.object(forKey: Self.setting) as? Bool ?? true
        let wanted = on ? Array(next.prefix(Self.ahead)) : []
        for id in automatic.subtracting(wanted.map(\.id)) where id != playing {
            if queued.contains(id) { cancel(id) } else { remove(id) }
        }
        guard Signal.shared.free else { return }
        for episode in wanted
        where !saved.contains(episode.id) && !queued.contains(episode.id) && failures[episode.id, default: 0] < 3 {
            automatic.insert(episode.id)
            save(episode, byHand: false)
        }
    }
}

/// Talks to the system’s own downloader. Its answers can come long after the app that asked is gone.
private final class Courier: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Outcome: Sendable {
        case saved, cancelled
        case failed(rest: Data?)
    }

    private let folder: URL
    private let tell: @Sendable (String, Outcome) -> Void
    private let lock = NSLock()
    private var kept: Set<Int> = []
    private var session: URLSession?

    init(folder: URL, tell: @escaping @Sendable (String, Outcome) -> Void) {
        self.folder = folder
        self.tell = tell
        super.init()
        let setup = URLSessionConfiguration.background(withIdentifier: "com.jyvisuals.sette.downloads")
        // Nobody has to be woken up for it. Sette looks when it’s opened next.
        setup.sessionSendsLaunchEvents = false
        setup.httpAdditionalHeaders = ["User-Agent": "Sette/0.1 (iOS; +https://github.com/jyvisuals/sette)"]
        setup.httpMaximumConnectionsPerHost = 3
        setup.timeoutIntervalForResource = 3 * 86_400
        session = URLSession(configuration: setup, delegate: self, delegateQueue: nil)
    }

    private static func id(_ task: URLSessionTask) -> String? {
        task.taskDescription.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
    }

    func waiting() async -> [String] {
        await session?.allTasks.filter { $0.state == .running || $0.state == .suspended }.compactMap(Self.id) ?? []
    }

    /// `sparing` leaves it to Wi-Fi, and not in Low Data Mode.
    func start(_ name: String, from url: URL, rest: Data?, sparing: Bool) {
        var request = URLRequest(url: url)
        request.allowsExpensiveNetworkAccess = !sparing
        request.allowsConstrainedNetworkAccess = !sparing
        let task = rest.map { session?.downloadTask(withResumeData: $0) } ?? session?.downloadTask(with: request)
        task?.taskDescription = name
        task?.resume()
    }

    func cancel(_ id: String) {
        session?.getAllTasks { tasks in
            for task in tasks where Self.id(task) == id { task.cancel() }
        }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        // The file is gone as soon as this returns.
        guard let name = downloadTask.taskDescription, name == URL(fileURLWithPath: name).lastPathComponent,
            let http = downloadTask.response as? HTTPURLResponse, [200, 206].contains(http.statusCode),
            http.mimeType?.hasPrefix("text/") != true
        else { return }
        let destination = folder.appendingPathComponent(name)
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        try? files.removeItem(at: destination)
        guard (try? files.moveItem(at: location, to: destination)) != nil else { return }
        // Readable with the phone locked, when it’s this tape’s turn.
        try? files.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
        _ = lock.withLock { kept.insert(downloadTask.taskIdentifier) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = Self.id(task) else { return }
        if lock.withLock({ kept.remove(task.taskIdentifier) }) != nil { return tell(id, .saved) }
        let problem = error as NSError?
        if problem?.domain == NSURLErrorDomain, problem?.code == NSURLErrorCancelled { return tell(id, .cancelled) }
        tell(id, .failed(rest: problem?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data))
    }
}
