import SwiftUI
import UIKit

/// What a row can do from under its edge. A swipe to the right brings up the keys, a swipe to the left does one
/// thing right away.
enum SwipeChoice: String, Identifiable {
    case first = "+ 1st"
    case last = "+ last"
    case show = "Open show"
    case restore = "Restore"
    case remove = "Remove"
    case unqueue = "Out of Next"
    case skip = "Skip"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .first: "text.insert"
        case .last: "text.append"
        case .show: "rectangle.stack.fill"
        case .restore: "arrow.uturn.backward"
        default: "minus.circle"
        }
    }

    var color: Color {
        switch self {
        case .first: .tapeYellow
        case .last: Color(hex: "#F79A4B")
        case .show: .paper
        default: .cream
        }
    }

    /// What VoiceOver calls it.
    var spoken: String {
        switch self {
        case .first: "Play next"
        case .last: "Bottom of Next"
        default: rawValue
        }
    }
}

/// Where a swipe ends up, in parts of the row’s width.
enum SwipeStop: Equatable {
    case shut, open, all, away
    static let key: CGFloat = 76

    /// `from` is where the row was, and `speed` how fast the finger left it.
    static func place(_ offset: CGFloat, speed: CGFloat = 0, from: CGFloat = 0, keys: Int, width: CGFloat) -> Self {
        guard width > 0 else { return .shut }
        let room = CGFloat(keys) * key
        if offset <= -0.35 * width && from == 0 { return .away }
        if offset >= max(0.72 * width, room + 40) { return .all }
        // A flick goes where it points.
        if offset > 12, abs(speed) > 420 { return speed > 0 ? .open : .shut }
        return offset > (from > 0 ? room * 0.7 : room * 0.34) ? .open : .shut
    }
}

/// Only one row at a time shows its keys.
@MainActor @Observable final class OpenRow {
    static let shared = OpenRow()
    var id: UUID?
}

extension View {
    /// A list that starts to scroll puts away the keys under its rows.
    @ViewBuilder func shutsRows() -> some View {
        if #available(iOS 18.0, *) {
            onScrollPhaseChange { _, phase in
                if phase == .interacting { OpenRow.shared.id = nil }
            }
        } else {
            self
        }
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
struct CardPan: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    /// How far it went and how fast it left. Nil when something else took over.
    var ended: (CGPoint?, CGFloat) -> Void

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
        case .ended: ended(motion, pan.velocity(in: pan.view).x)
        case .failed, .cancelled: ended(nil, 0)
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
    /// From left to right. All the way does the first one.
    let keys: [SwipeChoice]
    let away: SwipeChoice
    var action: (SwipeChoice) -> Void
    @ViewBuilder var content: () -> Content
    @State private var id = UUID()
    @State private var width: CGFloat = 0
    @State private var offset: CGFloat = 0
    /// Where the row lies when nobody touches it.
    @State private var rest: CGFloat = 0
    @GestureState private var legacyOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) var reduced

    private var room: CGFloat { CGFloat(keys.count) * SwipeStop.key }

    private func follow(_ motion: CGFloat) {
        interaction.dragging()
        if OpenRow.shared.id != id { OpenRow.shared.id = rest > 0 ? id : nil }
        // An open row closes first. Going on to the left would remove it.
        offset = rest > 0 ? max(0, rest + motion) : motion
    }

    private func finish(_ motion: CGPoint?, _ speed: CGFloat) {
        interaction.dragging()
        guard let motion, SwipeDirection.horizontal(motion) || rest > 0 else { return shut() }
        let stop = SwipeStop.place(
            rest > 0 ? max(0, rest + motion.x) : motion.x, speed: speed, from: rest, keys: keys.count, width: width)
        switch stop {
        case .shut: shut()
        case .open:
            withAnimation(reduced ? nil : Motion.release) {
                rest = room
                offset = room
            }
            OpenRow.shared.id = id
        case .all: choose(keys[0])
        case .away: choose(away)
        }
    }

    private func shut() {
        withAnimation(reduced ? nil : Motion.release) {
            rest = 0
            offset = 0
        }
        if OpenRow.shared.id == id { OpenRow.shared.id = nil }
    }

    private func choose(_ choice: SwipeChoice) {
        // The case flies from where the row is now.
        action(choice)
        shut()
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                card(offset)
                    .gesture(CardPan(changed: follow, ended: finish))
            } else {
                // iOS 17 supports simultaneous drags with the enclosing ScrollView.
                card(rest > 0 ? max(0, rest + legacyOffset) : legacyOffset)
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
                                let speed = value.velocity.width
                                if SwipeDirection.horizontal(motion) { finish(motion, speed) }
                            }
                    )
            }
        }
        .onChange(of: OpenRow.shared.id) { _, open in
            if open != id && rest > 0 { shut() }
        }
    }

    private func stop(_ delta: CGFloat) -> SwipeStop {
        SwipeStop.place(delta, from: rest, keys: keys.count, width: width)
    }

    private func card(_ delta: CGFloat) -> some View {
        content()
            .environment(\.casePull, CasePull.amount(delta, reduced: reduced))
            .overlay {
                // With its keys showing, a tap on the row only puts them away.
                if rest > 0 { Color.clear.contentShape(Rectangle()).onTapGesture(perform: shut) }
            }
            .offset(x: delta)
            .background {
                if delta > 2 {
                    keyboard(delta)
                } else if delta < -2 {
                    Text(away.rawValue)
                        .font(.subheadline.bold()).foregroundStyle(Color.paper)
                        .lineLimit(2).frame(maxWidth: min(124, max(10, -delta - 12)))
                        .multilineTextAlignment(.center).opacity(delta > -50 ? 0 : 1)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .background(Color(hex: "#A53940"))
                        .opacity(stop(delta) == .away ? 1 : 0.64)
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
            .sensoryFeedback(trigger: stop(delta)) { old, next in
                guard next != .shut, DeckFeel.enabled else { return nil }
                return old == .shut ? .impact(flexibility: .rigid, intensity: 0.55) : .selection
            }
    }

    /// The keys share the room that the row has made for them. Near the end the first one takes it all.
    private func keyboard(_ delta: CGFloat) -> some View {
        let all = stop(delta) == .all
        return HStack(spacing: 0) {
            ForEach(keys) { key in
                let mine = all ? (key == keys[0] ? delta : 0) : delta / CGFloat(keys.count)
                Button {
                    choose(key)
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: key.symbol).font(.system(size: 18, weight: .semibold)).frame(height: 20)
                        Text(key.rawValue).font(.system(size: 12.5, weight: .bold)).lineLimit(1)
                    }
                    .fixedSize()
                    .foregroundStyle(Color.keyInk)
                    .opacity(min(1, max(0, (mine - 26) / 30)))
                    .frame(width: max(0, mine))
                    .frame(maxHeight: .infinity)
                    .background(key.color)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clipped()
                .accessibilityLabel(key.spoken)
                .accessibilityIdentifier("swipe." + key.spoken)
                .overlay(alignment: .leading) {
                    if key != keys[0] { Color.keyInk.opacity(0.22).frame(width: 1) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: all)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(rest > 0)
        .accessibilityHidden(rest == 0)
    }
}

enum CardSize { case lead, standard, slim }

/// A tape case, the podcast and the title. On a show’s own page, the title and when it came out.
/// A tap anywhere plays it. The show is a long press away.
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
    /// On its own page there’s no show to open.
    private var keys: [SwipeChoice] {
        if episode.removed { return [.restore] }
        return showLink ? [.first, .last, .show] : [.first, .last]
    }
    private var full: Bool { size == .lead }
    private var slim: Bool { size == .slim && !dynamicType.isAccessibilitySize }
    /// Large text needs the room.
    private var taped: Bool { showLink && !dynamicType.isAccessibilitySize }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: full ? 9 : 7) }

    var body: some View {
        SwipeReveal(
            interaction: interaction, keys: keys,
            away: episode.removed ? .restore : (inQueue ? .unqueue : .remove),
            action: { choice in
                switch choice {
                case .first: model.act(episode, .first, from: source)
                case .last: model.act(episode, .last, from: source)
                case .show: model.navigate(.show(show.id))
                case .restore: model.act(episode, .restore)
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
        if selected && model.deck.playing {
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
            TapeCase(show: show, width: slim ? 62 : (full ? 142 : 98))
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
            Text(show.title)
                .font(show.lettering(full ? .subheadline : .footnote, .bold))
                .foregroundStyle(TapeStyle.matte(show.tint).blended(with: .white, amount: 0.62))
                .lineLimit(dynamicType.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)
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
            Button("Play next", systemImage: "text.insert") { model.act(episode, .first, from: source) }
            Button("Bottom of Next", systemImage: "text.append") { model.act(episode, .last, from: source) }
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
