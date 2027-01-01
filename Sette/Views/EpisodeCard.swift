import SwiftUI
import UIKit

enum SwipeChoice: String {
    case remove = "Remove"
    case unqueue = "Out of Next"
    case first = "Play next"
    case top = "Top of Next"
    case last = "Bottom of Next"
    case tryIt = "Try it"
    case skip = "Skip"

    static func choice(distance: CGFloat, queued: Bool, empty: Bool, suggestion: Bool) -> Self? {
        if distance <= -0.35 { return suggestion ? .skip : (queued ? .unqueue : .remove) }
        if distance >= 0.25 {
            if suggestion { return .tryIt }
            if empty { return .first }
            return distance > 0.55 ? .last : .top
        }
        return nil
    }
}

/// A pan that starts vertically belongs to the scroll view. Filtering in onChanged
/// is too late: the row may have already prevented the list from recognizing it.
enum SwipeDirection {
    static func horizontal(_ motion: CGPoint) -> Bool {
        abs(motion.x) > abs(motion.y) * 1.4
    }
}

@available(iOS 18.0, *)
private struct CardPan: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (CGPoint?) -> Void

    final class DirectionGate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let motion = pan.translation(in: pan.view)
            return SwipeDirection.horizontal(motion == .zero ? pan.velocity(in: pan.view) : motion)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> DirectionGate { DirectionGate() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let motion = pan.translation(in: pan.view)
        switch pan.state {
        case .began, .changed: changed(motion.x)
        case .ended: ended(motion)
        case .failed, .cancelled: ended(nil)
        default: break
        }
    }
}

/// While a card moves, the button underneath the finger moves too. SwiftUI can
/// still deliver its release as a tap. Remember this on the card, not globally.
final class CardGesture {
    private var lastDrag = ContinuousClock.now - .seconds(1)
    var acceptsTap: Bool { lastDrag.duration(to: .now) > .milliseconds(180) }
    func dragging() { lastDrag = .now }
}

private struct CasePullKey: EnvironmentKey {
    static let defaultValue = CGFloat.zero
}

extension EnvironmentValues {
    var casePull: CGFloat {
        get { self[CasePullKey.self] }
        set { self[CasePullKey.self] = newValue }
    }
}

enum CasePull {
    /// Take up the play in the plastic before pulling the tape out.
    static func amount(_ distance: CGFloat, reduced: Bool) -> CGFloat {
        guard !reduced else { return 0 }
        let pull = max(0, abs(distance) - 4)
        return (distance < 0 ? -1 : 1) * pull / (pull + 32)
    }
}

struct SwipeReveal<Content: View>: View {
    let interaction: CardGesture
    var queued = false
    var empty = false
    var suggestion = false
    var action: (SwipeChoice) -> Void
    @ViewBuilder var content: () -> Content
    @State private var width: CGFloat = 0
    @State private var offset: CGFloat = 0
    @GestureState private var legacyOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) var reduced

    private func selected(_ x: CGFloat) -> SwipeChoice? {
        guard width > 0 else { return nil }
        return .choice(distance: x / width, queued: queued, empty: empty, suggestion: suggestion)
    }

    private func finish(_ motion: CGPoint?) {
        interaction.dragging()
        withAnimation(reduced ? nil : Motion.release) {
            offset = 0
            guard let motion, SwipeDirection.horizontal(motion), let result = selected(motion.x) else { return }
            action(result)
        }
    }

    var body: some View {
        if #available(iOS 18.0, *) {
            card(offset)
                .gesture(
                    CardPan(
                        changed: { x in
                            interaction.dragging()
                            offset = x
                        }, ended: finish))
        } else {
            // iOS 17 supports simultaneous drags with the enclosing ScrollView.
            card(legacyOffset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 22, coordinateSpace: .global)
                        .updating($legacyOffset) { value, state, _ in
                            let motion = CGPoint(x: value.translation.width, y: value.translation.height)
                            guard SwipeDirection.horizontal(motion) else { return }
                            interaction.dragging()
                            state = motion.x
                        }
                        .onEnded { value in
                            let motion = CGPoint(x: value.translation.width, y: value.translation.height)
                            if SwipeDirection.horizontal(motion) { finish(motion) }
                        }
                )
        }
    }

    private func card(_ delta: CGFloat) -> some View {
        let hint =
            selected(delta)
            ?? (delta > 0
                ? (suggestion ? .tryIt : (empty ? .first : .top))
                : (suggestion ? .skip : (queued ? .unqueue : .remove)))
        let engaged = selected(delta) != nil
        return content()
            .environment(\.casePull, CasePull.amount(delta, reduced: reduced))
            .offset(x: delta)
            .background {
                if abs(delta) > 2 {
                    HStack {
                        if delta < 0 { Spacer() }
                        Text(hint.rawValue)
                            .font(.subheadline.bold()).foregroundStyle(delta > 0 ? Color.keyInk : .paper)
                            .lineLimit(2).frame(maxWidth: min(124, max(10, abs(delta) - 12)))
                            .multilineTextAlignment(.center).opacity(abs(delta) < 50 ? 0 : 1)
                        if delta > 0 { Spacer() }
                    }
                    .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(delta < 0 ? Color(hex: "#A53940") : Color.cream)
                    .opacity(engaged ? 1 : 0.64)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
            .clipped()
            .sensoryFeedback(trigger: selected(delta)) { old, next in
                guard next != nil, DeckFeel.enabled else { return nil }
                return old == nil ? .impact(flexibility: .rigid, intensity: 0.55) : .selection
            }
    }
}

enum CardSize { case lead, standard, slim }

/// A tape, the podcast and the title. On a show’s own page, the title and when it came out.
struct EpisodeCard: View {
    @Environment(Session.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var interaction = CardGesture()
    @State private var source = TapeSource()
    let episode: Episode
    let show: Podcast
    var size: CardSize = .standard
    var showLink = true

    private var inQueue: Bool {
        model.shelf.next.contains(episode.id) || model.shelf.previousQueue.contains(episode.id)
    }
    private var selected: Bool { model.deck.currentID == episode.id }
    private var full: Bool { size == .lead }
    private var slim: Bool { size == .slim && !dynamicType.isAccessibilitySize }
    /// Large text needs the room.
    private var taped: Bool { showLink && !dynamicType.isAccessibilitySize }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: full ? 9 : 7) }

    var body: some View {
        SwipeReveal(
            interaction: interaction, queued: inQueue, empty: model.shelf.next.isEmpty,
            action: { choice in
                if episode.removed {
                    model.act(episode, .restore)
                    return
                }
                switch choice {
                case .first, .top: model.act(episode, .first)
                case .last: model.act(episode, .last)
                default: model.act(episode, .remove)
                }
            }
        ) {
            HStack(spacing: full ? 14 : 13) {
                if taped { tape }
                words
            }
            .padding(.vertical, slim ? 6 : 8)
            .padding(.leading, taped ? 10 : 14).padding(.trailing, 13)
            .frame(maxWidth: .infinity, minHeight: slim ? 52 : (full ? 116 : 78), alignment: .leading)
            .background(Color.shell)
            .overlay(alignment: .top) { Color.white.opacity(0.1).frame(height: 1).allowsHitTesting(false) }
            .overlay(alignment: .bottom) { heard }
            .clipShape(shape)
            .overlay { if selected { shape.strokeBorder(Color.cream.opacity(0.63), lineWidth: 1.2) } }
            .opacity(episode.completed && !selected ? 0.59 : 1)
            .contentShape(Rectangle())
            .onTapGesture { playFromTap() }
            .contextMenu { menu }
        }
        .accessibilityElement(children: .contain)
    }

    /// How far along it is.
    @ViewBuilder private var heard: some View {
        if !episode.completed && episode.fraction > 0 {
            GeometryReader { proxy in
                Color.black.opacity(0.4)
                Color.tapeYellow.frame(width: max(4, proxy.size.width * episode.fraction))
            }
            .frame(height: slim ? 3 : 4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: slim ? 1 : 3) {
            if showLink { name }
            title
                .lineLimit(slim ? 1 : (dynamicType.isAccessibilitySize ? nil : (full || !showLink ? 4 : 3)))
                .fixedSize(horizontal: false, vertical: true)
            if !showLink { details }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var details: some View {
        HStack(spacing: 7) {
            if episode.duration > 0 {
                Capsules(seconds: episode.duration, tint: show.capsule).fixedSize()
            }
            Text(metadata).font(.caption.weight(.medium)).foregroundStyle(Color.paper.opacity(0.73))
                .lineLimit(2)
            status
        }.padding(.top, 5)
    }

    /// The two things worth knowing at a glance: whether it’s saved, and whether it’s playing.
    @ViewBuilder private var status: some View {
        if model.downloads.saved.contains(episode.id) {
            Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Color.cream)
                .accessibilityLabel("Downloaded")
        }
        if model.downloads.queued.contains(episode.id) { ProgressView().controlSize(.mini) }
        if !taped && selected && model.deck.playing {
            Reels(playing: true).foregroundStyle(Color.cream).scaleEffect(0.8).frame(height: 14)
        }
    }

    private var metadata: String {
        var labels: [String] = []
        if episode.isRerun { labels.append("Rerun") }
        if episode.breakYears > 0 {
            labels.append("Back after \(episode.breakYears) \(episode.breakYears == 1 ? "year" : "years")")
        }
        labels.append(episode.dateLabel)
        return labels.joined(separator: ", ")
    }

    private func playFromTap() {
        guard interaction.acceptsTap else { return }
        model.playFromShelf(episode, show: show, source: source)
    }

    private var tape: some View {
        Button(action: playFromTap) {
            HorizontalCase(show: show, episode: episode, width: slim ? 62 : (full ? 142 : 98))
                .caseSlot(for: episode.id)
                .background { TapeSource.Marker(source: source) }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(episode.displayTitle)")
        .accessibilityIdentifier("play.case")
    }

    private var name: some View {
        HStack(spacing: 6) {
            Button {
                if interaction.acceptsTap { model.navigate(.show(show.id)) }
            } label: {
                Text(show.title)
                    .font(show.lettering(full ? .subheadline : .footnote, .bold))
                    .foregroundStyle(TapeStyle.matte(show.tint).blended(with: .white, amount: 0.62))
                    .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                    .multilineTextAlignment(.leading)
                    // Small words, but a full-size place to tap.
                    .padding(.vertical, 9).padding(.trailing, 12).contentShape(Rectangle()).padding(.vertical, -9)
                    .padding(.trailing, -12)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(show.title)")
            .accessibilityIdentifier("open.show")
            Spacer(minLength: 0)
            status
        }
    }

    private var title: some View {
        Button {
            playFromTap()
        } label: {
            GuestTitle(
                episode: episode, show: show,
                style: full ? .title3 : (slim ? .footnote : (showLink ? .callout : .body)),
                weight: showLink ? .semibold : .medium
            )
            .foregroundStyle(Color.paper.opacity(showLink ? 1 : 0.9))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(episode.displayTitle), \(show.deep ? "deep" : "easy"), \(Int(episode.fraction * 100)) percent played"
        )
        .accessibilityHint(selected ? "Open player" : "Play episode")
        .accessibilityIdentifier("play.episode")
        .accessibilityActions { menu }
    }

    @ViewBuilder private var menu: some View {
        if episode.removed {
            Button("Restore episode", systemImage: "arrow.uturn.backward") { model.act(episode, .restore) }
        } else {
            Button("Play next", systemImage: "text.insert") { model.act(episode, .first) }
            Button("Bottom of Next", systemImage: "text.append") { model.act(episode, .last) }
            if !episode.completed {
                Button("Mark as played", systemImage: "checkmark.circle") { model.finish(episode) }
            }
            Button(
                model.downloads.saved.contains(episode.id)
                    ? "Remove download"
                    : (model.downloads.queued.contains(episode.id) ? "Cancel download" : "Download"),
                systemImage: "arrow.down.circle"
            ) { model.download(episode) }
            if showLink { Button("Open show", systemImage: "rectangle.stack") { model.navigate(.show(show.id)) } }
            Button(show.deep ? "Make show easy" : "Make show deep", systemImage: "textformat") {
                model.adjustShow(show) { $0.deep.toggle() }
            }
            Button(inQueue ? "Out of Next" : "Remove", systemImage: "minus.circle", role: .destructive) {
                model.act(episode, .remove)
            }
        }
    }
}

struct GuestTitle: View {
    var episode: Episode
    var show: Podcast
    var style: Font.TextStyle
    var weight = Font.Weight.medium
    var underline = false
    var body: some View {
        let title = episode.displayTitle
        let font = show.lettering(style, underline ? .semibold : weight)
        if !episode.guest.isEmpty, let range = title.range(of: episode.guest, options: .caseInsensitive) {
            let before = String(title[..<range.lowerBound])
            let guest = Text(String(title[range])).font(show.lettering(style, .heavy)).underline(underline)
            let after = String(title[range.upperBound...])
            Text("\(before)\(guest)\(after)").font(font)
        } else {
            Text(title).font(font)
        }
    }
}
