import Foundation

/// A stretch of ads in an episode.
struct AdBreak: Hashable, Sendable {
    var start: Double
    var end: Double
    var length: Double { end - start }
}

extension Splices {
    enum Role { case show, ad, unsure }

    /// What each piece is, going only by how the file was put together.
    /// The last piece of a file that is still arriving can’t be judged yet.
    func roles(whole: Bool = true) -> [Role] {
        var roles = Array(repeating: Role.unsure, count: pieces.count)
        guard let longest = pieces.max(by: { $0.length < $1.length }), longest.length >= 180 else { return roles }
        let main = longest.maker
        // Ads are short. A short piece belongs to the show if it was cut from the same recording.
        for (n, piece) in pieces.enumerated() where piece.length >= 180 || (piece.cut && piece.maker == main) {
            roles[n] = .show
        }
        guard let first = roles.firstIndex(of: .show), let last = roles.lastIndex(of: .show) else { return roles }
        for n in first...last where roles[n] == .unsure { roles[n] = .ad }

        // A host that slices one recording to fit ads in leaves no other reason for a fresh piece.
        let sliced = pieces.contains { $0.cut && $0.maker == main }
        func added(_ piece: Piece) -> Role {
            piece.maker != main || (sliced && piece.length < 95) ? .ad : .unsure
        }
        if pieces[first].cut {
            // The show began before this, so one of the earlier pieces is its opening.
            let same = (0..<first).filter { pieces[$0].maker == pieces[first].maker }
            let opening = same.count == 1 ? same.first : pieces[first].fits.first { $0 < first }
            if let opening {
                for n in 0..<first { roles[n] = n == opening ? .show : .ad }
            }
        } else {
            for n in 0..<first { roles[n] = added(pieces[n]) }
        }
        for n in pieces.indices.dropFirst(last + 1) where whole { roles[n] = added(pieces[n]) }
        return roles
    }

    func breaks(whole: Bool = true) -> [AdBreak] {
        var breaks: [AdBreak] = []
        for (piece, role) in zip(pieces, roles(whole: whole)) where role == .ad {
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
