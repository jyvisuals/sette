import Foundation

struct FeedDocument: Sendable {
    var show: Podcast
    var episodes: [Episode]
    var etag = ""
    var modified = ""
    /// Something in it can’t be read. These are the episodes that came before that.
    var partial = false
}

struct DirectoryResult: Identifiable, Codable, Sendable {
    let collectionId: Int
    let collectionName: String
    let artistName: String
    let feedUrl: String?
    let artworkUrl100: String?
    let primaryGenreName: String?
    var id: Int { collectionId }
}

enum PodcastNetwork {
    static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpAdditionalHeaders = ["User-Agent": "Sette/0.1 (iOS; +https://github.com/jyvisuals/sette)"]
        setup.timeoutIntervalForRequest = 18
        setup.timeoutIntervalForResource = 50
        setup.httpShouldSetCookies = false
        setup.urlCredentialStorage = nil
        setup.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: setup)
    }()

    static func search(_ text: String) async throws -> [DirectoryResult] {
        struct Response: Decodable { let results: [DirectoryResult] }
        var url = URLComponents(string: "https://itunes.apple.com/search")!
        url.queryItems = [
            URLQueryItem(name: "term", value: text),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "limit", value: "20"),
        ]
        guard let request = url.url else { return [] }
        let (data, response) = try await session.data(from: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Response.self, from: data).results.filter {
            URL.podcast($0.feedUrl ?? "") != nil
        }
    }

    static func fetch(_ feed: String, id: String = UUID().uuidString, etag: String = "", modified: String = "")
        async throws -> FeedDocument?
    {
        guard let url = URL.podcast(feed) else { throw LibraryError.invalidFeed }
        var request = URLRequest(url: url)
        if !etag.isEmpty { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if !modified.isEmpty { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }
        let (location, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: location) }
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 304 { return nil }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        let size = try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 32 * 1024 * 1024 else { throw LibraryError.oversized }
        let data = try Data(contentsOf: location, options: .mappedIfSafe)
        try Task.checkCancellation()
        var result = try RSSParser.read(data, feed: url.absoluteString, id: id)
        // Ask for a broken feed in full next time, in case it has been mended.
        if !result.partial {
            result.etag = http.value(forHTTPHeaderField: "ETag") ?? ""
            result.modified = http.value(forHTTPHeaderField: "Last-Modified") ?? ""
        }
        return result
    }
}

final class RSSParser: NSObject, XMLParserDelegate {
    private var show = Podcast(id: "", title: "")
    private var episodes: [Episode] = []
    private var item: Episode?
    private var stack: [(name: String, text: String)] = []
    private var stopped = false
    private var inImage = false

    /// One bad character can stop the parser. Mend the usual mistakes and try again, and if that doesn’t do it,
    /// keep what came before. The newest episodes come first.
    static func read(_ data: Data, feed: String, id: String) throws -> FeedDocument {
        let first = try? RSSParser().parse(data, feed: feed, id: id)
        if let first, !first.partial { return first }
        let second = try? RSSParser().parse(FeedRepair.mend(data), feed: feed, id: id)
        if let second, !second.partial || second.episodes.count > (first?.episodes.count ?? 0) { return second }
        guard let first else { throw LibraryError.invalidFeed }
        return first
    }

    func parse(_ data: Data, feed: String, id: String) throws -> FeedDocument {
        show = Podcast(id: id, title: "", feed: feed, added: Date.now.timeIntervalSince1970)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        // A feed that was cut off leaves some of its elements open.
        let whole = (parser.parse() && stack.isEmpty) || stopped
        guard !episodes.isEmpty, !show.title.isEmpty else { throw LibraryError.invalidFeed }
        fillInDates()
        episodes.sort { $0.published > $1.published }
        show.lastPublished = episodes.first?.published ?? 0
        return FeedDocument(show: show, episodes: episodes, partial: !whole)
    }

    /// An episode without a date goes right after the one above it. With no dates at all they stay undated.
    private func fillInDates() {
        guard episodes.contains(where: { $0.published > 0 }) else { return }
        for n in episodes.indices where episodes[n].published == 0 {
            if n > 0 {
                episodes[n].published = episodes[n - 1].published - 1
            } else if let next = episodes.first(where: { $0.published > 0 }) {
                episodes[n].published = next.published + 1
            }
        }
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributesDict: [String: String] = [:]
    ) {
        guard stack.count < 64 else {
            parser.abortParsing()
            return
        }
        let name = elementName.lowercased()
        stack.append((name, ""))
        switch name {
        case "item", "entry":
            item = Episode(id: UUID().uuidString, showID: show.id, title: "", published: 0, duration: 0)
        case "enclosure", "media:content":
            let type = attributesDict["type"] ?? ""
            if item?.audio.isEmpty == true, !type.hasPrefix("image/"),
                let url = URL.podcast(attributesDict["url"] ?? "")
            {
                item?.audio = url.absoluteString
            }
        case "link":
            if let href = attributesDict["href"], item != nil {
                if attributesDict["rel"] == "enclosure" {
                    item?.audio = URL.podcast(href)?.absoluteString ?? ""
                } else if attributesDict["rel"] == "alternate" {
                    item?.link = href
                }
            }
        case "itunes:image" where item == nil: show.artwork = attributesDict["href"] ?? ""
        case "itunes:category" where item == nil && show.category.isEmpty: show.category = attributesDict["text"] ?? ""
        case "image" where item == nil: inImage = true
        case "podcast:person" where attributesDict["role"]?.lowercased() != "guest":
            stack[stack.count - 1].name = "otherPerson"
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard !stack.isEmpty, stack[stack.count - 1].text.utf8.count < 65_536 else { return }
        stack[stack.count - 1].text += String(string.prefix(65_536))
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock.prefix(65_536), encoding: .utf8) {
            self.parser(parser, foundCharacters: text)
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        guard let (name, content) = stack.popLast() else { return }
        let value = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if item != nil {
            switch name {
            case "title" where item?.title.isEmpty == true: item?.title = Self.words(value, limit: 2048)
            case "pubdate", "published", "dc:date", "updated":
                if item?.published == 0 { item?.published = FeedDate.read(value) ?? 0 }
            case "itunes:duration", "duration":
                let length = Self.duration(value)
                item?.duration = length
                item?.stated = length
            case "guid", "id": item?.guid = String(value.prefix(4096))
            case "description", "content:encoded", "itunes:summary", "summary", "content":
                if value.utf8.count > (item?.notes.utf8.count ?? 0) { item?.notes = String(value.prefix(65_536)) }
            case "link": if let url = URL.podcast(value) { item?.link = url.absoluteString }
            case "podcast:person": if item?.guest.isEmpty == true { item?.guest = String(value.prefix(150)) }
            case "item", "entry":
                if let episode = item, !episode.audio.isEmpty, !episode.title.isEmpty { episodes.append(episode) }
                item = nil
                if episodes.count >= 1500 {
                    stopped = true
                    parser.abortParsing()
                }
            default: break
            }
        } else {
            switch name {
            case "title" where !inImage && show.title.isEmpty: show.title = Self.words(value, limit: 500)
            case "itunes:author", "author": if show.author.isEmpty { show.author = Self.words(value, limit: 500) }
            case "image": inImage = false
            case "url" where inImage && show.artwork.isEmpty: show.artwork = value
            default: break
            }
        }
    }

    /// Some titles are encoded twice, and would show their codes.
    private static func words(_ value: String, limit: Int) -> String {
        let text = String(value.prefix(limit))
        return text.contains("&") && text.contains(";") ? Notes.plain(text) : text
    }

    static func duration(_ value: String) -> Double {
        let parts = value.split(separator: ":")
        guard !parts.isEmpty, parts.count < 4 else { return 0 }
        var seconds = 0.0
        for part in parts {
            guard let n = Double(part), n >= 0 else { return 0 }
            seconds = seconds * 60 + n
        }
        return seconds <= 604_800 ? seconds : 0
    }
}
