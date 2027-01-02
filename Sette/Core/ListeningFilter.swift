import Foundation

enum Mood: String, CaseIterable, Identifiable {
    case any = "Any"
    case easy = "Easy"
    case deep = "Deep"
    var id: Self { self }
}

struct ListeningFilter: Equatable {
    var minutes: Int?
    var mood: Mood = .any
    /// Only what will play without a connection.
    var here = false

    init(minutes: Int? = nil, mood: Mood = .any) {
        self.minutes = minutes
        self.mood = mood
    }

    init(_ phrase: String) {
        var text = phrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let replaces = [
            "a quarter of an hour": "15 minutes", "half an hour": "30 minutes",
            "half hour": "30 minutes", "an hour and a half": "90 minutes", "an hour": "1 hour",
            "1h30": "90 minutes", "hour and a half": "90 minutes",
        ]
        for key in replaces.keys.sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: key, with: replaces[key]!)
        }
        let words = [
            "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "ten": 10, "fifteen": 15,
            "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90,
        ]
        for word in words.keys.sorted(by: { $0.count > $1.count }) {
            text = text.replacingOccurrences(of: "\\b\(word)\\b", with: "\(words[word]!)", options: .regularExpression)
        }
        let parts = text.split(whereSeparator: { !$0.isLetter })
        if parts.contains(where: { ["easy", "light", "fun", "funny", "relaxed", "comedy"].contains($0) }) {
            mood = .easy
        }
        if parts.contains(where: { ["deep", "thoughtful", "serious", "focus", "heavy"].contains($0) }) { mood = .deep }
        here = parts.contains { ["offline", "downloaded", "saved", "phone", "plane", "flight"].contains($0) }
        let expression = try! NSRegularExpression(
            pattern: #"(\d{1,3}(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?\b"#)
        var seconds = 0.0
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text), let number = Double(text[range]) else { continue }
            let hour = Range(match.range(at: 2), in: text).map { text[$0].first == "h" } ?? false
            seconds += number * (hour ? 3600 : 60)
        }
        minutes = seconds > 0 ? min(1440, max(1, Int((seconds / 60).rounded()))) : nil
    }

    var label: String {
        let length = minutes.map { "\($0) minutes" } ?? "Any length"
        return length + (mood == .any ? "" : ", \(mood.rawValue.lowercased())") + (here ? ", on this phone" : "")
    }

    func results(
        _ shelf: Shelf, now: Double = Date.now.timeIntervalSince1970, isHere: (Episode) -> Bool = { _ in true }
    ) -> [FeedEntry] {
        let target = Double(minutes ?? 0) * 60
        let entries = shelf.episodes.values.compactMap { episode -> FeedEntry? in
            guard !episode.completed, !episode.archived, !episode.removed, let show = shelf.shows[episode.showID],
                show.subscribed || episode.sample || shelf.followed.contains(episode.guest)
            else { return nil }
            guard !episode.nearlyFinished(speed: show.speed) else { return nil }
            guard mood == .any || show.deep == (mood == .deep) else { return nil }
            guard !here || isHere(episode) else { return nil }
            let remaining = episode.remaining(speed: show.speed)
            guard target == 0 || (remaining > 0 && remaining <= target + 300) else { return nil }
            return FeedEntry(episode: episode, show: show)
        }.sorted { lhs, rhs in
            let a = lhs.show.asleep(at: now)
            let b = rhs.show.asleep(at: now)
            if a != b { return !a }
            if target > 0 {
                let x = abs(lhs.episode.remaining(speed: lhs.show.speed) - target)
                let y = abs(rhs.episode.remaining(speed: rhs.show.speed) - target)
                if x != y { return x < y }
            }
            if lhs.show.id != rhs.show.id { return lhs.show.outranks(rhs.show) }
            if lhs.episode.published != rhs.episode.published { return lhs.episode.published > rhs.episode.published }
            return lhs.id < rhs.id
        }
        var seen = Set<String>()
        return entries.filter { seen.insert($0.show.id).inserted }
    }
}

extension URL {
    /// RSS enclosures from older exports sometimes use HTTP. Try TLS without an ATS exemption.
    static func podcast(_ value: String) -> URL? {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil
        else { return nil }
        parts.scheme = "https"
        return parts.url
    }
}

enum Notes {
    /// Marks around a link’s address and its words, so a reader can show just the words.
    static let linkMarks: (open: Character, middle: Character, close: Character) = ("\u{E000}", "\u{E001}", "\u{E002}")

    static func plain(_ source: String, markingLinks: Bool = false) -> String {
        let link = markingLinks ? "\(linkMarks.open)$1\(linkMarks.middle)$2\(linkMarks.close)" : "$2 $1"
        var result = String(source.prefix(65_536))
        for (pattern, replacement) in [
            (#"(?is)<(script|style)\b.*?</\1>"#, ""),
            (#"(?is)<a\b[^>]*\bhref\s*=\s*["'](https?://[^"']+)["'][^>]*>(.*?)</a>"#, link),
            (#"(?i)<(?:br\b[^>]*|/p|/li|/div|/h\d)\s*/?>"#, "\n"),
            (#"(?i)<li\b[^>]*>"#, "• "),
            (#"<[^<>]{1,4096}>"#, ""),
            (#"[ \t]+\n"#, "\n"),
            (#"\n{3,}"#, "\n\n"),
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (key, value) in [
            ("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&lt;", "<"),
            ("&gt;", ">"), ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&mdash;", "—"), ("&ndash;", "–"), ("&amp;", "&"),
        ] {
            result = result.replacingOccurrences(of: key, with: value)
        }
        guard result.contains("&") else { return result.trimmingCharacters(in: .whitespacesAndNewlines) }
        let regex = try! NSRegularExpression(pattern: #"&(?:#(x[0-9a-fA-F]{1,6}|[0-9]{1,7})|([a-zA-Z]{2,8}));"#)
        let original = result as NSString
        let output = NSMutableString(string: result)
        for match in regex.matches(in: result, range: NSRange(location: 0, length: original.length)).reversed() {
            guard match.range(at: 1).location != NSNotFound else {
                if let letter = letters[original.substring(with: match.range(at: 2))] {
                    output.replaceCharacters(in: match.range, with: letter)
                }
                continue
            }
            let s = original.substring(with: match.range(at: 1))
            let code = s.hasPrefix("x") ? UInt32(s.dropFirst(), radix: 16) : UInt32(s)
            if let code, code > 31, let scalar = Unicode.Scalar(code) {
                output.replaceCharacters(in: match.range, with: String(scalar))
            }
        }
        return (output as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Letters that still get written by name in titles and notes.
    private static let letters: [String: String] = {
        let names = """
            hellip … ldquo “ rdquo ” sbquo ‚ bdquo „ laquo « raquo » bull • middot · copy © reg ® trade ™ deg ° \
            euro € pound £ cent ¢ yen ¥ sect § times × frac12 ½ iexcl ¡ iquest ¿ shy \u{AD} \
            aacute á agrave à acirc â auml ä aring å atilde ã aelig æ ccedil ç eacute é egrave è ecirc ê euml ë \
            iacute í igrave ì icirc î iuml ï ntilde ñ oacute ó ograve ò ocirc ô ouml ö otilde õ oslash ø oelig œ \
            uacute ú ugrave ù ucirc û uuml ü szlig ß yacute ý \
            Aacute Á Agrave À Acirc Â Auml Ä Aring Å Atilde Ã AElig Æ Ccedil Ç Eacute É Egrave È Ecirc Ê Euml Ë \
            Iacute Í Ntilde Ñ Oacute Ó Ouml Ö Oslash Ø Uacute Ú Uuml Ü
            """.split(separator: " ").map(String.init)
        return Dictionary(uniqueKeysWithValues: stride(from: 0, to: names.count - 1, by: 2).map { (names[$0], names[$0 + 1]) })
    }()
}
