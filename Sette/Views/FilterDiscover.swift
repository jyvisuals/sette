import SwiftUI

struct FilterView: View {
    @Environment(Session.self) private var model
    @State private var options = ListeningFilter(minutes: 30, mood: .easy)
    @State private var phrase = "30 minutes, easy"
    @State private var start = 0
    @FocusState private var focused: Bool
    var body: some View {
        let answers = options.results(model.shelf)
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
                HStack(spacing: 7) {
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
                let summary = (options.minutes.map { "\($0) min or less" } ?? "Any length")
                Text(summary + (options.mood == .any ? "" : ", " + options.mood.rawValue.lowercased()))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.quieter).padding(.leading, 3)
                VStack(spacing: 8) {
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
                                : "Nothing fits yet. Try a longer time or another mood."
                        )
                        .font(.body).foregroundStyle(Color.quieter).padding(.vertical, 13)
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 18)
        }.scrollDismissesKeyboard(.interactively)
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
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Discover").font(.title.weight(.heavy)).tracking(-0.8)
                    .padding(.leading, 4).padding(.top, 7)
                Text("Try a single episode without following the show.")
                    .font(.subheadline).foregroundStyle(Color.quieter)
                    .padding(.horizontal, 4).padding(.bottom, 8)
                if model.loadingPicks && model.picks.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView().tint(Color.cream)
                        Text("Looking for fresh episodes…").font(.subheadline)
                    }.padding(.vertical, 50).frame(maxWidth: .infinity)
                }
                ForEach(model.picks) { pick in PickCard(pick: pick) }
                if model.triedDiscovery && !model.loadingPicks && model.picks.isEmpty {
                    Text("No more picks right now. Check your connection or come back later.")
                        .foregroundStyle(Color.quieter).padding(.vertical, 12)
                    Button("Look again") { Task { await model.discover(force: true) } }
                        .buttonStyle(SetteButton(wide: true))
                }
            }.padding(.horizontal, 12).padding(.bottom, 18)
        }
        .refreshable { await model.discover(force: true) }
        .task { await model.discover() }
    }
}

struct PickCard: View {
    @State private var interaction = CardGesture()
    @Environment(Session.self) var model
    let pick: Pick
    var body: some View {
        SwipeReveal(interaction: interaction, suggestion: true, action: { model.decide(pick, tryIt: $0 == .tryIt) }) {
            HStack(alignment: .top, spacing: 12) {
                Cover(show: pick.show, size: 39, art: true)
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        if interaction.acceptsTap { model.navigate(.preview(pick.id)) }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(pick.show.title).font(pick.show.lettering(.headline, .bold))
                            Text(pick.episode.title).font(pick.show.lettering(.subheadline, .medium)).lineLimit(3)
                        }.multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    Text(pick.reason).font(.subheadline).foregroundStyle(Color.quieter).lineSpacing(1)
                    Capsules(seconds: pick.episode.duration, tint: pick.show.capsule).padding(.vertical, 4)
                    PickActions(interaction: interaction, pick: pick)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(Color.backgroundInk)
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(
                    Color.cream.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .overlay(alignment: .leading) { pick.show.stripe.frame(width: 5) }
            .overlay(alignment: .trailing) { if pick.show.deep { pick.show.stripe.frame(width: 5) } }
            .clipShape(RoundedRectangle(cornerRadius: 15))
        }
    }
}

struct PickActions: View {
    var interaction: CardGesture? = nil
    @Environment(Session.self) var model
    let pick: Pick
    var body: some View {
        HStack(spacing: 9) {
            Button("Try it") { if interaction?.acceptsTap != false { model.decide(pick, tryIt: true) } }.buttonStyle(
                SetteButton(primary: true))
            Button("Skip") { if interaction?.acceptsTap != false { model.decide(pick, tryIt: false) } }.buttonStyle(
                SetteButton())
        }
    }
}

struct PreviewView: View {
    @Environment(Session.self) var model
    let id: String
    var body: some View {
        ScrollView {
            if let pick = model.picks.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Cover(show: pick.show, size: 58, art: true)
                        VStack(alignment: .leading) {
                            Text(pick.show.title).font(.title3.bold())
                            Text(pick.show.author).foregroundStyle(Color.quieter)
                        }
                    }
                    Text(pick.episode.title).font(pick.show.lettering(.title, .bold))
                    PickActions(pick: pick)
                    Text(Notes.plain(pick.episode.notes)).font(.body).lineSpacing(4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }.navigationTitle("Discover")
    }
}
