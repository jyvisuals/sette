import Foundation

/// A stretch of ads in an episode.
struct AdBreak: Hashable, Sendable {
    var start: Double
    var end: Double
    var length: Double { end - start }
}

extension Splices {
    enum Role { case show, ad, unsure }

    /// What each piece is, going by how the file was put together, and by how long the feed
    /// says the show is. The last piece of a file that is still arriving can’t be judged yet.
    func roles(whole: Bool = true, stated: Double = 0) -> [Role] {
        var roles = Array(repeating: Role.unsure, count: pieces.count)
        guard let longest = pieces.max(by: { $0.length < $1.length }), longest.length >= 180 else { return roles }
        let main = longest.maker
        // Ads are short. A short piece belongs to the show if it was cut from the same recording.
        for (n, piece) in pieces.enumerated() where piece.length >= 180 || (piece.cut && piece.maker == main) {
            roles[n] = .show
        }
        guard let first = roles.firstIndex(of: .show), let last = roles.lastIndex(of: .show) else { return roles }

        // A host that slices one recording to fit ads in leaves no other reason for a fresh piece.
        let sliced = pieces.contains { $0.cut && $0.maker == main }
        func added(_ piece: Piece, upTo length: Double) -> Role {
            piece.maker != main || (sliced && piece.length < length) ? .ad : .unsure
        }
        for n in first...last where roles[n] == .unsure { roles[n] = added(pieces[n], upTo: 125) }
        if pieces[first].cut {
            // The show began before this, so one of the earlier pieces is its opening.
            let same = (0..<first).filter { pieces[$0].maker == pieces[first].maker }
            let opening = same.count == 1 ? same.first : pieces[first].fits.first { $0 < first }
            if let opening {
                for n in 0..<first { roles[n] = n == opening ? .show : .ad }
            }
        } else {
            for n in 0..<first { roles[n] = added(pieces[n], upTo: 95) }
        }
        for n in pieces.indices.dropFirst(last + 1) { roles[n] = whole ? added(pieces[n], upTo: 95) : .unsure }

        if whole && stated > 0 {
            settle(&roles, stated: stated)
        } else {
            // Without a length to go by, a short piece in the middle of a show is most likely an ad.
            for n in first...last where roles[n] == .unsure && pieces[n].length < 125 { roles[n] = .ad }
        }
        return roles
    }

    /// Feeds mostly give the length of a show without its ads. Deal out the unsure pieces so that it adds up.
    private func settle(_ roles: inout [Role], stated: Double) {
        let open = pieces.indices.filter { roles[$0] == .unsure }
        guard (1...12).contains(open.count) else { return }
        let show = pieces.indices.filter { roles[$0] == .show }.reduce(0) { $0 + pieces[$1].length }
        if show > stated - 2 {
            // It’s all there already.
            for n in open { roles[n] = .ad }
            return
        }
        for choice in 1..<(1 << open.count) {
            let kept = open.indices.filter { choice >> $0 & 1 == 1 }.map { open[$0] }
            guard abs(show + kept.reduce(0) { $0 + pieces[$1].length } - stated) < 1.5 else { continue }
            for n in open { roles[n] = kept.contains(n) ? .show : .ad }
            return
        }
    }

    func breaks(whole: Bool = true, stated: Double = 0) -> [AdBreak] {
        var breaks: [AdBreak] = []
        for (piece, role) in zip(pieces, roles(whole: whole, stated: stated)) where role == .ad {
            if let last = breaks.last, piece.start - last.end < 1 {
                breaks[breaks.count - 1].end = piece.end
            } else {
                breaks.append(AdBreak(start: piece.start, end: piece.end))
            }
        }
        // More ads than show means this got it backwards.
        guard breaks.reduce(0, { $0 + $1.length }) < duration / 2 else { return [] }
        return breaks.filter { $0.length >= 5 }
    }
}
