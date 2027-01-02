import Foundation

/// Ads that the host reads out. They’re part of the recording, so nothing in the file gives them away,
/// but many shows list them with the other times in their notes: “(07:00) Sponsors: …”.
enum HostReads {
    /// Each one lasts until the next time in the list. Times count from the top of the show.
    static func breaks(in notes: String) -> [AdBreak] {
        var entries: [(time: Double, label: String)] = []
        for line in Notes.plain(notes).components(separatedBy: .newlines) {
            guard let entry = entry(line), !entries.contains(where: { $0.time == entry.time }) else { continue }
            entries.append(entry)
        }
        // One or two times are a mention. A list goes through the whole show.
        guard entries.count > 2 else { return [] }
        entries.sort { $0.time < $1.time }
        var breaks: [AdBreak] = []
        for (ad, next) in zip(entries, entries.dropFirst()) where isAd(ad.label) {
            if let last = breaks.last, last.end == ad.time {
                breaks[breaks.count - 1].end = next.time
            } else {
                breaks.append(AdBreak(start: ad.time, end: next.time))
            }
        }
        // Longer than this, and the list just skips ahead.
        return breaks.filter { (8...720).contains($0.length) }
    }

    private static let clock = try! NSRegularExpression(
        pattern: #"(?<![\d:.])(?:(\d{1,2}):)?(\d{1,3}):([0-5]\d)(?![\d:])"#)

    /// A line’s first time, and what it says about it.
    private static func entry(_ line: String) -> (time: Double, label: String)? {
        let text = line as NSString
        guard let match = clock.firstMatch(in: line, range: NSRange(location: 0, length: text.length)) else { return nil }
        func number(_ group: Int) -> Double {
            let range = match.range(at: group)
            return range.location == NSNotFound ? 0 : Double(text.substring(with: range)) ?? 0
        }
        let label = text.replacingCharacters(in: match.range, with: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "()[]{}–—-:;•*|·.,")))
        return (number(1) * 3600 + number(2) * 60 + number(3), label)
    }

    private static let pattern = try! NSRegularExpression(
        pattern: """
            ^(?i:(?:(?:a |quick )?(?:word|message|break|thanks|thank you) (?:from|for|to) )?(?:our |the |today[’']s |this (?:week|episode)[’']s ))?\
            (?:[Ss]ponsors?(?: (?:break|read|message|segment|spot)s?)?(?=$|\\s*[:,&(#–—-]|\\s+[\\p{Lu}\\d])\
            |[Aa]ds?(?: ?-?(?:break|read|segment|spot)s?)?(?=$|\\s*[:(#–—-]|\\s+\\d)\
            |[Aa]dvert(?:isement)?s?(?=$|\\s*[:(#–—-]|\\s+\\d)\
            |[Mm]id-?[Rr]oll(?=$|\\s*[:(#–—-]|\\s+\\d))
            """)

    static func isAd(_ label: String) -> Bool {
        // “SPONSOR: …” is the same word.
        let shouted = label.first { $0.isLetter } != nil && label.prefix(7) == label.prefix(7).uppercased()
        let text = shouted ? label.prefix(1) + label.dropFirst().prefix(8).lowercased() + label.dropFirst(9) : label[...]
        let range = NSRange(text.startIndex..., in: text)
        return pattern.firstMatch(in: String(text), range: range) != nil
    }
}
