import Foundation

@MainActor @Observable
final class Downloads {
    private(set) var queued: Set<String> = []
    private(set) var saved: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]

    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Audio", isDirectory: true)

    init() {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        saved = Set(contents.map { $0.deletingPathExtension().lastPathComponent })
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

    func toggle(_ episode: Episode, alert: @escaping (String) -> Void) {
        let id = episode.id
        guard let destination = fileURL(episode) else {
            alert("Couldn’t save this episode.")
            return
        }
        if saved.contains(id) {
            do {
                try FileManager.default.removeItem(at: destination)
                saved.remove(id)
            } catch { alert("Couldn’t remove this download.") }
            return
        }
        if let task = tasks[id] {
            task.cancel()
            return
        }
        guard let source = URL.podcast(episode.audio) else {
            alert("This episode has no audio link.")
            return
        }
        queued.insert(id)
        tasks[id] = Task {
            defer {
                self.tasks[id] = nil
                self.queued.remove(id)
            }
            do {
                var path = folder
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try path.setResourceValues(values)
                let (local, response) = try await URLSession.shared.download(from: source)
                defer { try? FileManager.default.removeItem(at: local) }
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                    http.mimeType?.hasPrefix("text/") != true
                else { throw URLError(.badServerResponse) }
                try FileManager.default.moveItem(at: local, to: destination)
                saved.insert(id)
                alert("Saved for offline listening")
            } catch {
                if !Task.isCancelled { alert("Download failed. Try again on a better connection.") }
            }
        }
    }
}
