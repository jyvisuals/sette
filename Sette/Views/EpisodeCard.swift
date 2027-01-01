import SwiftUI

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
    @State private var width: CGFloat = 1
    @GestureState private var delta: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) var reduced

    private func selected(_ x: CGFloat) -> SwipeChoice? {
        .choice(distance: x / max(1, width), queued: queued, empty: empty, suggestion: suggestion)
    }
    var body: some View {
        let hint =
            selected(delta)
            ?? (delta > 0
                ? (suggestion ? .tryIt : (empty ? .first : .top))
                : (suggestion ? .skip : (queued ? .unqueue : .remove)))
        let engaged = selected(delta) != nil
        content()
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
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
                }
            }
            .background(
                GeometryReader { proxy in
                    Color.clear.onAppear { width = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, w in width = w }
                }
            )
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .updating($delta) { value, state, _ in
                        if abs(value.translation.width) > abs(value.translation.height) * 1.4 {
                            state = value.translation.width
                        }
                    }
                    .onChanged { value in
                        if abs(value.translation.width) > 10 { interaction.dragging() }
                    }
                    .onEnded { value in
                        if abs(value.translation.width) > 10 { interaction.dragging() }
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.4,
                            let result = selected(value.translation.width)
                        else { return }
                        withAnimation(reduced ? nil : Motion.release) { action(result) }
                    }
            )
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
    private var selected: Bool { model.deck.episode?.id == episode.id }
    private var full: Bool { size == .lead }
    private var slim: Bool { size == .slim && !dynamicType.isAccessibilitySize }
    private var corner: CGFloat { full ? 18 : (slim ? 11 : 13) }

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
                .padding(.horizontal, full ? 17 : 14)
                .padding(.vertical, full ? 19 : (slim ? 0 : 9))
                .frame(maxWidth: .infinity, minHeight: slim ? 46 : (full ? 115 : 78), alignment: .leading)
                .background { backdrop }
                .overlay(alignment: .leading) { show.stripe.frame(width: slim ? 3 : 5) }
                .overlay(alignment: .trailing) { if show.deep { show.stripe.frame(width: slim ? 3 : 5) } }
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

    @ViewBuilder private var content: some View {
        if slim {
            HStack(spacing: 8) {
                cover(23)
                showName.lineLimit(1).layoutPriority(1)
                title.lineLimit(1)
                Capsules(seconds: episode.duration, tint: show.capsule, compact: true).fixedSize()
            }.frame(minHeight: 44)
        } else {
            HStack(alignment: .center, spacing: full ? 13 : 10) {
                if showLink && joint != .last && !dynamicType.isAccessibilitySize {
                    cover(full ? 67 : 38)
                } else if joint == .last && !dynamicType.isAccessibilitySize {
                    Color.clear.frame(width: 38, height: 1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if joint != .last && showLink {
                        showName.lineLimit(full || dynamicType.isAccessibilitySize ? 3 : 1)
                    }
                    title.lineLimit(dynamicType.isAccessibilitySize ? nil : (full || !showLink ? 4 : 2))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 7) {
                        if episode.duration > 0 {
                            Capsules(seconds: episode.duration, tint: full ? .paper : show.capsule).fixedSize()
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
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected && model.deck.playing {
                    Image(systemName: "waveform").font(.caption.weight(.bold)).foregroundStyle(Color.cream)
                        .accessibilityLabel("Now playing")
                }
            }
        }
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
            Cover(show: show, size: dimension)
                .frame(minWidth: dimension, minHeight: 44).contentShape(Rectangle())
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
                        show.lettering(
                            full ? .title3 : (slim ? .subheadline : .headline), full || show.deep ? .heavy : .bold)
                    )
                    .foregroundStyle(Color.paper)
                    .multilineTextAlignment(.leading)
                if let trend = show.stats.trend, !slim {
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
                episode: episode, show: show, style: full || !showLink ? .body : (slim ? .caption : .subheadline)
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
                if full {
                    LinearGradient(
                        colors: [
                            show.wash.blended(with: .shell, amount: 0.35),
                            show.wash.blended(with: .shell, amount: 0.73),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    Color.shell
                }
                if !episode.completed && episode.fraction > 0 {
                    show.capsule.opacity(full ? 0.22 : 0.27)
                        .frame(width: proxy.size.width * episode.fraction)
                }
                if joint == .last {
                    VStack {
                        Color.separator.frame(height: 1)
                        Spacer()
                    }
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
