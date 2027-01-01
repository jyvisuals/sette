import Foundation
import NaturalLanguage

enum People {
    /// Keep title analysis local. A feed's explicit guest tag takes precedence.
    static func guest(title: String, excluding author: String) async -> String {
        candidate(in: title, excluding: author)
    }

    static func candidate(in title: String, excluding author: String) -> String {
        guard !title.isEmpty else { return "" }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = title
        let ignored = author.lowercased()
        var best = ""
        tagger.enumerateTags(
            in: title.startIndex..<title.endIndex, unit: .word, scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            guard tag == .personalName else { return true }
            let name = String(title[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            let words = name.split(separator: " ")
            guard (2...5).contains(words.count), !ignored.contains(name.lowercased()) else { return true }
            best = name
            return false
        }
        return best
    }
}
