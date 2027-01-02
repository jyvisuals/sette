import SwiftUI

struct FilterView: View {
    @Environment(Session.self) private var model
    @State private var options = ListeningFilter(minutes: 30, mood: .easy)
    @State private var phrase = "30 minutes, easy"
    @State private var start = 0
    @FocusState private var focused: Bool
    var body: some View {
        let answers = options.results(model.shelf, isHere: model.isHere)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("What are you in the mood for?")
                    .font(.title.weight(.heavy)).tracking(-0.75).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4).padding(.top, 7)
                TextField(
                    "Try “an hour, deep”",
                    text: Binding(
                        get: { phrase },
                        set: {
                            phrase = $0
                            options = ListeningFilter($0)
                            start = 0
                        })
                )
                .font(.headline.weight(.medium)).foregroundStyle(Color.paper)
                .padding(.horizontal, 14).frame(minHeight: 51)
                .background(Color.shell, in: RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Color.cream.opacity(focused ? 0.73 : 0.3)) }
                .submitLabel(.done).focused($focused)
                LengthControl(minutes: options.minutes) { length in
                    focused = false
                    options.minutes = length
                    phrase = options.label
                    start = 0
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        moods
                        hereButton
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 7) { moods }
                        hereButton
                    }
                }
                let summary = (options.minutes.map { "\($0) min or less" } ?? "Any length")
                Text(
                    summary + (options.mood == .any ? "" : ", " + options.mood.rawValue.lowercased())
                        + (options.here ? ", on this phone" : "")
                )
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.quieter).padding(.leading, 3)
                VStack(spacing: 3) {
                    let offset = start < answers.count ? start : 0
                    ForEach(Array(answers.dropFirst(offset).prefix(3).enumerated()), id: \.element.id) { index, item in
                        EpisodeCard(episode: item.episode, show: item.show, size: index == 0 ? .lead : .standard)
                    }
                    if answers.count > 3 {
                        Button(offset + 3 < answers.count ? "Three more" : "Start over") {
                            start = offset + 3 < answers.count ? offset + 3 : 0
                        }.buttonStyle(SetteButton(wide: true))
                    } else if answers.isEmpty {
                        Text(
                            model.shelf.isEmpty
                                ? "Import your library or add a show in Feed."
                                : options.here
                                    ? "Nothing on this phone fits. What’s in Next gets saved over Wi-Fi, and you can touch and hold an episode to download it."
                                    : "Nothing fits yet. Try a longer time or another mood."
                        )
                        .font(.body).foregroundStyle(Color.quieter).padding(.vertical, 13)
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 18)
        }
        .scrollDismissesKeyboard(.interactively)
        .shutsRows()
        .onChange(of: model.offline, initial: true) { _, offline in
            guard offline, !options.here else { return }
            options = ListeningFilter()
            setHere(true)
        }
    }

    private var moods: some View {
        ForEach(Mood.allCases) { mood in
            let selected = options.mood == mood
            Button(mood.rawValue) {
                focused = false
                options.mood = mood
                phrase = options.label
                start = 0
            }
            .buttonStyle(SetteButton(primary: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private var hereButton: some View {
        Button("On this phone") { setHere(!options.here) }
            .buttonStyle(SetteButton(primary: options.here))
            .fixedSize()
            .accessibilityAddTraits(options.here ? .isSelected : [])
            .accessibilityHint("Only episodes that play without a connection")
            .accessibilityIdentifier("filter.here")
    }

    private func setHere(_ on: Bool) {
        focused = false
        options.here = on
        phrase = options.label
        start = 0
    }
}

private struct LengthControl: View {
    let minutes: Int?
    var update: (Int?) -> Void
    var fraction: CGFloat { minutes.map { min(1, CGFloat($0) / 120) } ?? 1 }
    private func set(_ value: Int) { update(value >= 120 ? nil : max(5, value)) }

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - 16)
            ZStack(alignment: .leading) {
                HStack(spacing: 5) {
                    ForEach(0..<4) { index in
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color.white.opacity(0.21))
                            .overlay(alignment: .leading) {
                                Color.paper.opacity(0.75)
                                    .frame(
                                        width: max(0, (width - 15) / 4 * min(1, max(0, 4 * fraction - CGFloat(index)))))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }.frame(width: width, height: 25).padding(.leading, 8)
                RoundedRectangle(cornerRadius: 7).fill(Color.paper)
                    .frame(width: 17, height: 35)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .offset(x: width * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    let x = max(0, min(1, (value.location.x - 8) / width))
                    set(Int((x * 24).rounded()) * 5)
                })
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time available")
        .accessibilityValue(minutes.map { "\($0) minutes" } ?? "Any length")
        .accessibilityAdjustableAction { set((minutes ?? 120) + ($0 == .increment ? 5 : -5)) }
        .sensoryFeedback(.selection, trigger: minutes)
    }
}

struct DiscoverView: View {
    @Environment(Session.self) private var model
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Discover").font(.title.weight(.heavy)).tracking(-0.8)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !model.picks.isEmpty || model.remixing { RemixButton() }
                }
                .padding(.leading, 4).padding(.top, 7)
                if model.triedDiscovery && !model.loadingPicks && !model.remixing && model.picks.isEmpty {
                    Text("No more picks right now. Check your connection or come back later.")
                        .foregroundStyle(Color.quieter).padding(.vertical, 12)
                    Button("Look again") { Task { await model.discover(force: true) } }
                        .buttonStyle(SetteButton(wide: true))
                } else {
                    Mixtape(picks: model.remixing ? [] : model.picks, remixing: model.remixing)
                }
            }.padding(.horizontal, 12).padding(.bottom, 18)
        }
        .shutsRows()
        .refreshable { await model.discover(force: true) }
        .task { await model.discover() }
    }
}

/// Winds back and records a new mix over the old one.
private struct RemixButton: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var turns = 0.0

    var body: some View {
        Button {
            DeckSounds.shared.play(.rewind)
            withAnimation(reduced ? nil : .easeInOut(duration: 0.9)) { turns -= 360 }
            Task { await model.remix() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.counterclockwise").font(.footnote.weight(.heavy))
                    .rotationEffect(.degrees(turns))
                Text("Remix").font(.subheadline.bold())
            }
            .padding(.horizontal, 14).frame(minHeight: 38)
            .foregroundStyle(Color.paper)
            .background(Color.buttonFill, in: RoundedRectangle(cornerRadius: 11))
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.remixing || model.loadingPicks)
        .opacity(model.remixing ? 0.6 : 1)
        .accessibilityHint("Makes a new mix")
        .accessibilityIdentifier("discover.remix")
    }
}

extension Font {
    /// The handwriting belongs to the mixtape and nowhere else.
    static func handwritten(_ size: CGFloat, _ style: Font.TextStyle) -> Font {
        .custom("CaveatBrush-Regular", size: size, relativeTo: style)
    }
}

/// The day’s picks, written on a cassette insert. It’s dark card, so the page doesn’t light up a room.
private struct Mixtape: View {
    let picks: [Pick]
    var remixing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("A mix for Jon").font(.handwritten(35, .largeTitle)).foregroundStyle(Color.cream)
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 9)
            TapeStripes().frame(height: 20)
            if picks.isEmpty {
                ForEach(0..<5) { _ in
                    Color.separator.frame(height: 1).padding(.top, 70).padding(.horizontal, 16)
                }
                Text(remixing ? "Recording over it…" : "Looking for fresh episodes…")
                    .font(.handwritten(20, .body)).padding(16)
            } else {
                ForEach(picks) { pick in
                    MixRow(pick: pick)
                    if pick.id != picks.last?.id { Color.separator.frame(height: 1) }
                }
            }
        }
        .foregroundStyle(Color.paper)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.shell)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.08)) }
    }
}

extension Session {
    /// The keys under a pick.
    func choose(_ choice: SwipeChoice, for pick: Pick, from source: TapeSource) {
        switch choice {
        case .first: take(pick, .first, from: source)
        case .last: take(pick, .last, from: source)
        case .show: navigate(.show(pick.show.id))
        default: skip(pick)
        }
    }
}

private struct MixRow: View {
    @State private var interaction = CardGesture()
    @State private var source = TapeSource()
    @Environment(Session.self) private var model
    let pick: Pick

    private func open() { if interaction.acceptsTap { model.navigate(.preview(pick.id)) } }

    var body: some View {
        let taken = model.taken.contains(pick.id)
        SwipeReveal(
            interaction: interaction, keys: [.first, .last, .show], away: .skip,
            action: { model.choose($0, for: pick, from: source) }
        ) {
            HStack(alignment: .center, spacing: 11) {
                PlayPick(pick: pick, width: 54, interaction: interaction, source: source)
                    .opacity(taken ? 0.3 : 1)
                    .frame(maxHeight: .infinity, alignment: .top)
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pick.show.title).font(.handwritten(22, .title3)).foregroundStyle(Color.cream)
                        Text(pick.episode.displayTitle).font(.subheadline.bold()).lineLimit(3)
                        // A note from whoever made the tape.
                        Text(pick.why).font(.handwritten(18, .callout)).foregroundStyle(Color.ballpoint)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("discover.why")
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Read about this episode")
                .accessibilityActions { Button("Skip") { model.skip(pick) } }
                Button {
                    if interaction.acceptsTap { model.take(pick, from: source) }
                } label: {
                    Image(systemName: taken ? "checkmark" : "plus").font(.headline.bold())
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(taken ? Color.keyInk : .cream)
                        .frame(width: 44, height: 44).background(taken ? Color.tapeYellow : .buttonFill, in: Circle())
                        .animation(.easeOut(duration: 0.18), value: taken)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Try \(pick.show.title)")
                .accessibilityIdentifier("Try it")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Color.shell)
            .contextMenu {
                Button("Play next", systemImage: "text.insert") { model.take(pick, .first, from: source) }
                Button("Bottom of Next", systemImage: "text.append") { model.take(pick, .last, from: source) }
                Button("Skip", systemImage: "xmark") { model.skip(pick) }
            }
        }
    }
}

/// The feed’s one new pick: a tape like the others, with a dashed outline.
struct PickCard: View {
    @State private var interaction = CardGesture()
    @Environment(Session.self) var model
    @Environment(\.dynamicTypeSize) private var dynamicType
    let pick: Pick

    @State private var source = TapeSource()
    private var taped: Bool { !dynamicType.isAccessibilitySize }
    private func play() {
        if interaction.acceptsTap { model.playFromShelf(pick.episode, show: pick.show, source: source) }
    }

    var body: some View {
        SwipeReveal(
            interaction: interaction, keys: [.first, .last, .show], away: .skip,
            action: { model.choose($0, for: pick, from: source) }
        ) {
            HStack(spacing: 13) {
                if taped {
                    PlayPick(pick: pick, width: 98, interaction: interaction, source: source)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Button(action: play) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pick.show.title).font(pick.show.lettering(.footnote, .bold))
                                .foregroundStyle(TapeStyle.matte(pick.show.tint).blended(with: .white, amount: 0.62))
                            Text(pick.episode.displayTitle).font(pick.show.lettering(.callout, .semibold)).lineLimit(3)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Something new: \(pick.show.title), \(pick.episode.displayTitle)")
                    .accessibilityHint("Play episode")
                    .accessibilityActions { Button("Read about it") { model.navigate(.preview(pick.id)) } }
                    PickActions(interaction: interaction, pick: pick, source: source)
                }
            }
            .padding(.vertical, 10).padding(.leading, taped ? 10 : 14).padding(.trailing, 13)
            .background(Color.shell)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(
                    Color.cream.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: play)
            .contextMenu {
                Button("Read about it", systemImage: "text.alignleft") { model.navigate(.preview(pick.id)) }
                Button("Play next", systemImage: "text.insert") { model.take(pick, .first, from: source) }
                Button("Bottom of Next", systemImage: "text.append") { model.take(pick, .last, from: source) }
                Button("Skip", systemImage: "xmark") { model.skip(pick) }
            }
        }
    }
}

struct PickActions: View {
    var interaction: CardGesture? = nil
    @Environment(Session.self) var model
    let pick: Pick
    /// Its case on the screen.
    var source: TapeSource?
    var body: some View {
        HStack(spacing: 9) {
            Button(model.taken.contains(pick.id) ? "In Next" : "Try it") {
                if interaction?.acceptsTap != false { model.take(pick, from: source) }
            }
            .buttonStyle(SetteButton(primary: true))
            Button("Skip") { if interaction?.acceptsTap != false { model.skip(pick) } }.buttonStyle(SetteButton())
        }
    }
}

/// Listening to a recommendation does not add it to Feed or mark it skipped.
private struct PlayPick: View {
    @Environment(Session.self) private var model
    let pick: Pick
    let width: CGFloat
    var interaction: CardGesture?
    @State private var own = TapeSource()
    /// A card that plays wherever it’s tapped shares this, so its case opens either way.
    var source: TapeSource?

    var body: some View {
        Button {
            guard interaction?.acceptsTap != false else { return }
            model.playFromShelf(pick.episode, show: pick.show, source: source ?? own)
        } label: {
            TapeCase(show: pick.show, width: width)
                .caseSlot(for: pick.episode.id)
                .background { TapeSource.Marker(source: source ?? own) }
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(pick.episode.displayTitle)")
        .accessibilityIdentifier("discover.play")
    }
}

struct PreviewView: View {
    @Environment(Session.self) var model
    let id: String
    @State private var source = TapeSource()
    var body: some View {
        ScrollView {
            if let pick = model.picks.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        PlayPick(pick: pick, width: 88, source: source)
                        Button { model.navigate(.show(pick.show.id)) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(pick.show.title).font(.title3.bold())
                                    Text(pick.show.author).foregroundStyle(Color.quieter)
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.quieter)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Open show")
                    }
                    Text(pick.episode.displayTitle).font(pick.show.lettering(.title, .bold))
                    Text(pick.why).font(.handwritten(21, .title3)).foregroundStyle(Color.cream)
                    PickActions(pick: pick, source: source)
                    Text(notes(of: pick)).font(.body).lineSpacing(4).tint(Color.cream)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }.navigationTitle("Discover")
    }

    /// The words of a link, without its address.
    private func notes(of pick: Pick) -> AttributedString {
        let (text, links) = NoteWriting.links(in: pick.episode.notes)
        let notes = NSMutableAttributedString(string: text)
        for (range, url) in links { notes.addAttribute(.link, value: url, range: range) }
        return AttributedString(notes)
    }
}
