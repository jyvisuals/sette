import SwiftUI

/// Show notes, written on the insert of a clear cassette case.
struct NotesCase: View {
    @Environment(Session.self) private var model
    let episode: Episode
    let show: Podcast
    let guest: String
    let image: UIImage?
    let loading: Bool
    let seek: (Double) -> Void
    let close: () -> Void
    @GestureState private var pull: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var writing = 19.0
    @ScaledMetric(relativeTo: .title2) private var heading = 1.0

    private var hand: TapeStyle.Hand { TapeStyle.hand(show) }
    private static let ink = Color(hex: "#2B2735")
    private static let red = Color(hex: "#A32A60")

    var body: some View {
        HStack(spacing: 0) {
            spine
            VStack(spacing: 0) {
                TapeStripes().frame(height: 20)
                top
                notes
            }
            .background(Color(hex: "#FFF6DF"))
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        .padding(EdgeInsets(top: 9, leading: 15, bottom: 9, trailing: 9))
        .background { CaseShell() }
        .overlay { CaseShine().allowsHitTesting(false) }
        .offset(y: max(0, pull))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, close)
    }

    private var dismiss: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($pull) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                if value.translation.height > 80 || value.predictedEndTranslation.height > 260 { close() }
            }
    }

    private var spine: some View {
        // A button would also fire at the end of a swipe down.
        GeometryReader { proxy in
            Text(show.title)
                .font(.system(size: 17, weight: .heavy)).lineLimit(1).truncationMode(.tail)
                .foregroundStyle(Color(hex: "#FFF6E3"))
                .frame(width: max(0, proxy.size.height - 70), height: proxy.size.width, alignment: .leading)
                .rotationEffect(.degrees(90), anchor: .topLeading)
                .offset(x: proxy.size.width, y: 14)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 3))
                    .position(x: proxy.size.width / 2, y: proxy.size.height - 26)
            }
        }
        .frame(width: 46)
        .background {
            TapeStyle.matte(show.tint).blended(with: .black, amount: 0.18)
            LinearGradient(
                colors: [.white.opacity(0.1), .clear, .clear, .black.opacity(0.34)],
                startPoint: .leading, endPoint: .trailing)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.navigate(.show(show.id)) }
        .gesture(dismiss)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Open \(show.title)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.navigate(.show(show.id)) }
        .accessibilityIdentifier("notes.show")
    }

    private var top: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                let size = hand.size * (episode.displayTitle.count > 46 ? 0.56 : 0.68) * min(1.5, heading)
                PaperText(
                    key: "\(size) \(episode.displayTitle)",
                    text: { NoteWriting.title(episode.displayTitle, hand: hand, size: size) }
                )
                .accessibilityAddTraits(.isHeader)
                HStack(spacing: 10) {
                    if episode.published > 0 {
                        Text(Date(timeIntervalSince1970: episode.published).formatted(.dateTime.month().day().year()))
                            .foregroundStyle(Self.ink.opacity(0.72))
                    }
                    if loading { ProgressView().controlSize(.small).tint(Self.ink) }
                }
                .font(.custom("PatrickHand-Regular", fixedSize: writing * 0.9))
                if !guest.isEmpty {
                    Button {
                        model.navigate(.guest(guest))
                    } label: {
                        Text("More with \(guest)").underline().multilineTextAlignment(.leading)
                            .font(.custom("PatrickHand-Regular", fixedSize: writing))
                            .foregroundStyle(Color(hex: "#1D3A86"))
                            .frame(minHeight: 32, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Show other episodes with \(guest)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Chevron().stroke(Self.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 20, height: 8)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Put the notes away")
            .accessibilityIdentifier("notes.close")
        }
        .padding(.leading, 16).padding(.trailing, 2).padding(.top, 8).padding(.bottom, 6)
        .contentShape(Rectangle())
        .gesture(dismiss)
    }

    private var notes: some View {
        let pitch = (writing * 1.42).rounded()
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if Notes.plain(episode.notes).isEmpty {
                    Text(loading ? "" : "No notes for this episode.")
                        .font(.custom("PatrickHand-Regular", fixedSize: writing))
                        .foregroundStyle(Self.ink.opacity(0.75)).frame(minHeight: pitch, alignment: .bottom)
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
                            .foregroundStyle(Color(hex: "#1D3A86"))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 30)
            .frame(minHeight: 620, alignment: .top)
            .background { RuledLines(pitch: pitch) }
            .padding(.horizontal, 16)
        }
        .id(episode.id)
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("player.notes.scroll")
    }
}

struct Chevron: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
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
            context.fill(lines, with: .color(Color(hex: "#46689A").opacity(0.3)))
        }
        .accessibilityHidden(true)
    }
}

private struct CaseShell: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        ZStack {
            shape.fill(Color(hex: "#2C2633").opacity(0.62))
            shape.fill(
                LinearGradient(
                    colors: [.white.opacity(0.24), .white.opacity(0.07), .white.opacity(0.15)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.strokeBorder(.white.opacity(0.5), lineWidth: 1.3)
            shape.inset(by: 5).strokeBorder(.white.opacity(0.18), lineWidth: 1)
            VStack {
                pivot
                Spacer()
                pivot
            }
            .padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 3)
        }
        .shadow(color: .black.opacity(0.55), radius: 18, y: 12)
    }

    private var pivot: some View {
        Circle().fill(Color(hex: "#2A2430")).frame(width: 9, height: 9)
            .overlay { Circle().strokeBorder(Color(hex: "#9B9199"), lineWidth: 1.6) }
    }
}

/// Reflections lie on the plastic, above the paper.
private struct CaseShine: View {
    var body: some View {
        Canvas { context, size in
            func band(_ from: CGFloat, _ to: CGFloat, _ opacity: Double) {
                let lean = size.width * 0.52
                var path = Path()
                path.move(to: CGPoint(x: size.width * from + lean, y: 0))
                path.addLine(to: CGPoint(x: size.width * to + lean, y: 0))
                path.addLine(to: CGPoint(x: size.width * to - lean, y: size.height))
                path.addLine(to: CGPoint(x: size.width * from - lean, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(.white.opacity(opacity)))
            }
            band(0.05, 0.27, 0.13)
            band(0.35, 0.41, 0.08)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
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
                .paragraphStyle: paragraph, .foregroundColor: UIColor(hand.ink),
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
        let blue = UIColor(Color(hex: "#1D3A86"))
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = pitch
        paragraph.maximumLineHeight = pitch
        let font = UIFont(name: "PatrickHand-Regular", size: size) ?? .systemFont(ofSize: size)
        let result = NSMutableAttributedString(
            string: text,
            attributes: [.font: font, .paragraphStyle: paragraph, .foregroundColor: UIColor(Color(hex: "#2B2735"))])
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
                    [.link: url, .foregroundColor: UIColor(Color(hex: "#A32A60"))], range: range)
            }
        }
        return result
    }
}
