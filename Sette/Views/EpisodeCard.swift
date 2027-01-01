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
            .sensoryFeedback(.selection, trigger: selected(delta))
    }
}

enum CardSize { case lead, standard, slim }
enum Joint { case single, first, last }

struct EpisodeCard: View {
    @Environment(Session.self) private var model
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var interaction = CardGesture()
    let episode: Episode
    let show: Podcast
    var size: CardSize = .standard
    var joint: Joint = .single
    var extra = ""
    var showLink = true

    private var inQueue: Bool {
        model.shelf.next.contains(episode.id) || model.shelf.previousQueue.contains(episode.id)
    }
    private var selected: Bool { model.deck.currentID == episode.id }
    private var full: Bool { size == .lead }
    private var slim: Bool { size == .slim && !dynamicType.isAccessibilitySize }
    private var corner: CGFloat { full ? 9 : 6 }
    /// A show’s own page doesn’t repeat its cover, and large text needs the room.
    private var bare: Bool { !showLink || dynamicType.isAccessibilitySize }
    private var spine: CGFloat { bare ? 12 : (full ? 96 : 58) }
    /// Deep shows are colored at both ends.
    private var tail: CGFloat { show.deep ? 12 : 0 }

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
            content
                .padding(.horizontal, 12)
                .padding(.vertical, slim ? 5 : (full ? 14 : 10))
                .padding(.leading, spine).padding(.trailing, tail)
                .frame(maxWidth: .infinity, minHeight: slim ? 48 : (full ? 128 : 76), alignment: .leading)
                .background { backdrop }
                .overlay(alignment: .leading) {
                    if !bare && joint != .last { cover(full ? 72 : (slim ? 30 : 42)) }
                }
                .overlay(alignment: .top) {
                    if joint != .last { Color.white.opacity(0.1).frame(height: 1).allowsHitTesting(false) }
                }
                .overlay(alignment: .bottom) {
                    if joint != .first { Color.black.opacity(0.28).frame(height: 2).allowsHitTesting(false) }
                }
                .clipShape(shape)
                .overlay { if selected { shape.strokeBorder(Color.cream.opacity(0.63), lineWidth: 1.2) } }
                .opacity(episode.completed && !selected ? 0.59 : 1)
                .contentShape(Rectangle())
                .onTapGesture { playFromTap() }
                .contextMenu { menu }
        }
        .accessibilityElement(children: .contain)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: joint == .last ? 0 : corner,
            bottomLeadingRadius: joint == .first ? 0 : corner,
            bottomTrailingRadius: joint == .first ? 0 : corner,
            topTrailingRadius: joint == .last ? 0 : corner)
    }

    private var content: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: slim ? 1 : 2) {
                if slim {
                    Text(show.title).font(show.lettering(.subheadline, .bold)).foregroundStyle(Color.paper)
                        .lineLimit(1).accessibilityHidden(true)
                } else if joint != .last && showLink {
                    showName.lineLimit(dynamicType.isAccessibilitySize ? 3 : (full ? 2 : 1))
                }
                title.lineLimit(
                    slim ? 1 : (dynamicType.isAccessibilitySize ? nil : (full || !showLink ? 4 : 2))
                )
                .fixedSize(horizontal: false, vertical: true)
                if !slim { details }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if selected && model.deck.playing {
                Reels(playing: true).foregroundStyle(Color.cream)
            }
        }
    }

    private var details: some View {
        HStack(spacing: 7) {
            if episode.duration > 0 {
                Capsules(seconds: episode.duration, tint: show.capsule).fixedSize()
            }
            Text(metadata).font(.caption.weight(.medium)).foregroundStyle(Color.paper.opacity(0.73))
                .lineLimit(2)
            if model.downloads.saved.contains(episode.id) {
                Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(Color.cream)
                    .accessibilityLabel("Downloaded")
            }
            if model.downloads.queued.contains(episode.id) { ProgressView().controlSize(.mini) }
        }.padding(.top, 5)
    }

    private var metadata: String {
        var labels: [String] = []
        if episode.isRerun { labels.append("Rerun") }
        if episode.breakYears > 0 {
            labels.append("Back after \(episode.breakYears) \(episode.breakYears == 1 ? "year" : "years")")
        }
        labels.append(episode.dateLabel)
        if !extra.isEmpty { labels.append(extra) }
        return labels.joined(separator: ", ")
    }

    private func playFromTap() {
        guard interaction.acceptsTap else { return }
        model.choose(episode, show: show)
    }

    private func cover(_ dimension: CGFloat) -> some View {
        Button {
            guard interaction.acceptsTap else { return }
            if showLink { model.navigate(.show(show.id)) } else { playFromTap() }
        } label: {
            Cover(show: show, size: dimension, art: true)
                .frame(width: spine).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showLink ? "Open \(show.title)" : "Play \(episode.title)")
    }

    private var showName: some View {
        Button {
            if interaction.acceptsTap { model.navigate(.show(show.id)) }
        } label: {
            HStack(spacing: 4) {
                Text(show.title)
                    .font(
                        show.lettering(full ? .title3 : .headline, full || show.deep ? .heavy : .bold)
                    )
                    .foregroundStyle(Color.paper)
                    .multilineTextAlignment(.leading)
                if let trend = show.stats.trend {
                    Image(systemName: trend).font(.caption2.bold()).foregroundStyle(Color.quieter)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(show.title)")
        .accessibilityIdentifier("open.show")
    }

    private var title: some View {
        Button {
            playFromTap()
        } label: {
            GuestTitle(
                episode: episode, show: show, style: full || !showLink ? .body : (slim ? .footnote : .subheadline)
            )
            .foregroundStyle(Color.paper.opacity(full ? 0.94 : 0.85))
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

    private var backdrop: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Color.shell
                if !episode.completed && episode.fraction > 0 {
                    show.tint.opacity(0.24)
                        .frame(width: max(0, proxy.size.width - spine - tail) * episode.fraction)
                        .offset(x: spine)
                }
                if joint == .last {
                    VStack {
                        Color.separator.frame(height: 1)
                        Spacer()
                    }
                }
                show.tint.frame(width: spine)
                    .overlay(alignment: .trailing) { Color.black.opacity(0.2).frame(width: 2) }
                if tail > 0 {
                    show.tint.frame(width: tail)
                        .overlay(alignment: .leading) { Color.black.opacity(0.2).frame(width: 2) }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
}

struct GuestTitle: View {
    var episode: Episode
    var show: Podcast
    var style: Font.TextStyle
    var underline = false
    var body: some View {
        let title = episode.displayTitle
        let font = show.lettering(style, underline ? .semibold : .medium)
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
