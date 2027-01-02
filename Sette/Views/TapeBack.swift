import SwiftUI

/// The other side of the tape, with the show notes written on its label. It’s dark card, easy on the eyes at night.
struct TapeBack: View {
    @Environment(Session.self) private var model
    let episode: Episode
    let show: Podcast
    let guest: String
    let loading: Bool
    let seek: (Double) -> Void
    let close: () -> Void
    @ScaledMetric(relativeTo: .body) private var writing = 19.0
    @ScaledMetric(relativeTo: .title2) private var heading = 1.0

    private var hand: TapeStyle.Hand { TapeStyle.hand(show) }

    var body: some View {
        BackShell(show: show) {
            VStack(spacing: 0) {
                TapeStripes().frame(height: 18)
                top
                notes
            }
            .background(Color.shell)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
    }

    private var top: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                let size = hand.size * (episode.displayTitle.count > 46 ? 0.54 : 0.66) * min(1.5, heading)
                PaperText(
                    key: "\(size) \(episode.displayTitle)",
                    text: { NoteWriting.title(episode.displayTitle, hand: hand, size: size) }
                )
                .accessibilityAddTraits(.isHeader)
                Button {
                    model.navigate(.show(show.id))
                } label: {
                    Text(show.title).underline().lineLimit(2).multilineTextAlignment(.leading)
                        .font(.custom("PatrickHand-Regular", fixedSize: writing))
                        .foregroundStyle(Color.ballpoint)
                        .frame(minHeight: 32, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(show.title)")
                .accessibilityIdentifier("player.show")
                HStack(spacing: 10) {
                    if episode.published > 0 {
                        Text(Date(timeIntervalSince1970: episode.published).formatted(.dateTime.month().day().year()))
                            .foregroundStyle(Color.quieter)
                    }
                    if loading { ProgressView().controlSize(.small).tint(Color.cream) }
                }
                .font(.custom("PatrickHand-Regular", fixedSize: writing * 0.9))
                if !guest.isEmpty {
                    Button {
                        model.navigate(.guest(guest))
                    } label: {
                        Text("More with \(guest)").underline().multilineTextAlignment(.leading)
                            .font(.custom("PatrickHand-Regular", fixedSize: writing))
                            .foregroundStyle(Color.ballpoint)
                            .frame(minHeight: 32, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Show other episodes with \(guest)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("B").font(.system(size: 18, weight: .heavy)).foregroundStyle(Color.shell)
                .frame(width: 29, height: 29)
                .background(Color.cream, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityHidden(true)
        }
        .padding(.leading, 14).padding(.trailing, 11).padding(.top, 10).padding(.bottom, 6)
    }

    private var notes: some View {
        let pitch = (writing * 1.42).rounded()
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if Notes.plain(episode.notes).isEmpty {
                    Text(loading ? "" : "No notes for this episode.")
                        .font(.custom("PatrickHand-Regular", fixedSize: writing))
                        .foregroundStyle(Color.quieter).frame(minHeight: pitch, alignment: .bottom)
                } else {
                    PaperText(
                        key: "\(writing) \(episode.duration) \(episode.notes)",
                        text: {
                            NoteWriting.attributed(
                                episode.notes, duration: episode.duration, size: writing, pitch: pitch)
                        }, seek: seek)
                }
                if let url = URL.podcast(episode.link) {
                    Link(destination: url) {
                        Text("Episode website").underline()
                            .font(.custom("PatrickHand-Regular", fixedSize: writing))
                            .foregroundStyle(Color.ballpoint)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 30)
            .frame(minHeight: 620, alignment: .top)
            .background { RuledLines(pitch: pitch) }
            .padding(.horizontal, 14)
        }
        .id(episode.id)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("player.notes.scroll")
    }
}

/// The plain side of the shell. Its label lies in a hollow, and when the tape tilts you see how deep that is.
struct BackShell<Label: View>: View {
    let show: Podcast
    @ViewBuilder let label: Label

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                TapeBody(shell: TapeStyle.shell(show))
                    .overlay { TapeWear(show) }
                    .frame(width: proxy.size.height, height: proxy.size.width)
                    .rotationEffect(.degrees(90))
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .accessibilityHidden(true)
                Hollow(depth: proxy.size.width * 0.018) { label }
                    .padding(.horizontal, proxy.size.width * 0.052)
                    .padding(.vertical, proxy.size.height * 0.038)
            }
        }
    }

    /// Apart, so that the writing isn’t laid out again for every step of a turn.
    private struct Hollow: View {
        @Environment(\.tapeLean) private var lean
        let depth: CGFloat
        @ViewBuilder let label: Label

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6)
            label
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.1)).allowsHitTesting(false) }
                .offset(x: lean.width * depth, y: lean.height * depth)
                .background(.black.opacity(0.62))
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: depth).allowsHitTesting(false)
                }
                .clipShape(shape)
                .overlay {
                    // Light falls in from above.
                    shape.stroke(
                        LinearGradient(
                            colors: [.black.opacity(0.6), .white.opacity(0.3)], startPoint: .top, endPoint: .bottom)
                    )
                    .allowsHitTesting(false)
                }
        }
    }
}

private struct RuledLines: View {
    let pitch: CGFloat
    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for y in stride(from: pitch - 1, to: size.height, by: pitch) {
                lines.addRect(CGRect(x: 0, y: y, width: size.width, height: 0.8))
            }
            context.fill(lines, with: .color(Color.ballpoint.opacity(0.17)))
        }
        .accessibilityHidden(true)
    }
}

/// UIKit keeps every line the same height, so the writing stays on the rules even with emoji in it.
private struct PaperText: UIViewRepresentable {
    /// Changes when the writing does.
    let key: String
    let text: () -> NSAttributedString
    var seek: (Double) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.seek = seek
        guard context.coordinator.key != key else { return }
        context.coordinator.key = key
        view.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue]
        view.attributedText = text()
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fit.height))
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var key = ""
        var seek: (Double) -> Void = { _ in }

        func textView(
            _ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction
        ) -> UIAction? {
            guard case .link(let url) = textItem.content, let time = NoteWriting.time(in: url) else {
                return defaultAction
            }
            return UIAction { [weak self] _ in self?.seek(time) }
        }
    }
}

enum NoteWriting {
    private static let scheme = "sette-time"
    private static let clock = try! NSRegularExpression(pattern: #"(?<![\d:.])(?:(\d{1,2}):)?(\d{1,2}):([0-5]\d)(?![\d:])"#)

    static func time(in url: URL) -> Double? {
        url.scheme == scheme ? Double(url.absoluteString.dropFirst(scheme.count + 1)) : nil
    }

    /// Times in the notes that fall inside the episode, in seconds.
    static func times(in text: String, duration: Double) -> [(range: NSRange, seconds: Double)] {
        let source = text as NSString
        return clock.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap { match in
            func part(_ i: Int) -> Double? {
                let range = match.range(at: i)
                return range.location == NSNotFound ? nil : Double(source.substring(with: range))
            }
            guard let minutes = part(2), let seconds = part(3), part(1) == nil || minutes < 60 else { return nil }
            let total = (part(1) ?? 0) * 3600 + minutes * 60 + seconds
            return duration > 0 && total < duration ? (match.range, total) : nil
        }
    }

    static func title(_ text: String, hand: TapeStyle.Hand, size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size * (hand.leading + 0.04)
        paragraph.maximumLineHeight = size * (hand.leading + 0.04)
        return NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont(name: hand.font, size: size) ?? .systemFont(ofSize: size, weight: .bold),
                .paragraphStyle: paragraph, .foregroundColor: UIColor(hand.gel),
            ])
    }

    /// Split a link’s words from its address.
    static func links(in source: String) -> (text: String, links: [(range: NSRange, url: URL)]) {
        let marks = Notes.linkMarks
        var text = ""
        var links: [(range: NSRange, url: URL)] = []
        var address: String?
        var start: Int?
        for character in Notes.plain(source, markingLinks: true) {
            switch character {
            case marks.open: address = ""
            case marks.middle: start = text.utf16.count
            case marks.close:
                if let address, let start, let url = URL.podcast(address), text.utf16.count > start {
                    links.append((NSRange(location: start, length: text.utf16.count - start), url))
                }
                address = nil
                start = nil
            default:
                if address != nil && start == nil { address?.append(character) } else { text.append(character) }
            }
        }
        return (text, links)
    }

    static func attributed(_ source: String, duration: Double, size: CGFloat, pitch: CGFloat) -> NSAttributedString {
        let (text, links) = links(in: source)
        let blue = UIColor(Color.ballpoint)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = pitch
        paragraph.maximumLineHeight = pitch
        let font = UIFont(name: "PatrickHand-Regular", size: size) ?? .systemFont(ofSize: size)
        let result = NSMutableAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: UIColor(Color.paper)])
        let all = NSRange(location: 0, length: result.length)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: all) {
                if let value = match.url?.absoluteString, let url = URL.podcast(value) {
                    result.addAttributes([.link: url, .foregroundColor: blue], range: match.range)
                }
            }
        }
        for (range, url) in links { result.addAttributes([.link: url, .foregroundColor: blue], range: range) }
        for (range, seconds) in times(in: text, duration: duration)
        where result.attribute(.link, at: range.location, effectiveRange: nil) == nil {
            if let url = URL(string: "\(scheme):\(Int(seconds))") {
                result.addAttributes(
                    [.link: url, .foregroundColor: UIColor(Color.tapeYellow)], range: range)
            }
        }
        return result
    }
}
