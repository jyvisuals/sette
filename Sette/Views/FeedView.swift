import SwiftUI

struct FeedView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded: Set<SectionKind> = []
    @State private var oldQueue = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            let header =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5)) : AnyLayout(HStackLayout())
            header {
                Text("Feed").font(.title.weight(.heavy)).tracking(-0.8).accessibilityAddTraits(.isHeader)
                if !typeSize.isAccessibilitySize { Spacer() }
                if !model.shelf.isEmpty {
                    HStack(spacing: 1) {
                        mode("Episodes", shows: false)
                        mode("Shows", shows: true)
                    }
                    .padding(3).background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
                }
            }
            .padding(.horizontal, 17).padding(.top, 7).padding(.bottom, 5)
            FeedRefreshStatus()
            if model.shelf.isEmpty { EmptyLibrary() } else if model.showsMode { ShowsView() } else { episodes }
        }
    }

    private func mode(_ label: String, shows: Bool) -> some View {
        let selected = model.showsMode == shows
        return Button {
            withAnimation(reduceMotion ? nil : Motion.change) { model.showsMode = shows }
        } label: {
            Text(label).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.55)
                .padding(.horizontal, 13)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 38)
                .foregroundStyle(selected ? Color.backgroundInk : .paper)
                .background(selected ? Color.paper : .clear, in: RoundedRectangle(cornerRadius: 10))
                .frame(minHeight: 40).contentShape(Rectangle().inset(by: -2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var episodes: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                if model.linking || !model.showsToLink.isEmpty { LinkPanel() }
                if !model.shelf.previousQueue.isEmpty && !model.feed.contains(where: { $0.id == .next }) {
                    priorQueue
                }
                ForEach(model.feed) { section in
                    if section.visible.isEmpty && section.folded.isEmpty {
                        EmptyView()
                    } else {
                        SectionLabel(section.id.rawValue)
                        ForEach(Array(section.visible.enumerated()), id: \.element.id) { index, entry in
                            let lead = model.feed.first(where: { !$0.visible.isEmpty })?.visible.first?.id == entry.id
                            EpisodeCard(episode: entry.episode, show: entry.show, size: lead ? .lead : .standard)
                                .padding(.bottom, lead ? 2 : 0)
                            if section.id == .week, index == 5, let pick = model.picks.first { PickCard(pick: pick) }
                        }
                        if section.id == .next && !model.shelf.previousQueue.isEmpty { priorQueue }
                        if !section.folded.isEmpty { folded(section) }
                    }
                }
                if model.feed.isEmpty && model.shelf.previousQueue.isEmpty {
                    VStack(spacing: 18) {
                        Text("All caught up").font(.title2.bold())
                        Text("Pull down for new episodes, or pick something from your shows.")
                            .foregroundStyle(Color.quieter).multilineTextAlignment(.center)
                        Button("Browse shows") { model.showsMode = true }.buttonStyle(SetteButton())
                    }
                    .padding(.top, 100).padding(.horizontal, 20)
                    .frame(maxWidth: .infinity)
                }
                Color.clear.frame(height: 20)
            }
            .padding(.horizontal, 12)
            .animation(reduceMotion ? nil : Motion.travel, value: model.shelf.next)
        }
        .scrollIndicators(.hidden)
        .transformAnchorPreference(key: CaseTargets.self, value: .bounds) { targets, bounds in
            if model.returning != nil { targets.viewport = bounds }
        }
        .refreshable {
            let shows = model.awakeShows
            // Release the pull control immediately. The header tracks the session’s
            // progress while the listener continues scrolling through the feed.
            Task { await model.refresh(shows) }
        }
    }

    @ViewBuilder private var priorQueue: some View {
        Fold(label: "\(model.shelf.previousQueue.count) from your old queue", expanded: oldQueue) {
            withAnimation(reduceMotion ? nil : Motion.open) { oldQueue.toggle() }
        }.padding(.top, 6)
        if oldQueue {
            ForEach(model.shelf.previousQueue, id: \.self) { id in
                if let item = model.shelf.episodes[id], let show = model.shelf.shows[item.showID] {
                    EpisodeCard(episode: item, show: show, size: .slim)
                }
            }
        }
    }

    @ViewBuilder private func folded(_ section: EpisodeGroup) -> some View {
        let isOpen = expanded.contains(section.id)
        let label =
            section.id == .resume
            ? "\(section.folded.count) more half heard" : "\(section.folded.count) more from shows you don’t play"
        Fold(label: isOpen ? "Show less" : label, expanded: isOpen) {
            withAnimation(reduceMotion ? nil : Motion.open) {
                if isOpen { expanded.remove(section.id) } else { expanded.insert(section.id) }
            }
        }.padding(.vertical, 3)
        if isOpen {
            ForEach(section.folded) { entry in EpisodeCard(episode: entry.episode, show: entry.show, size: .slim) }
        }
    }
}

/// Keep progress changes local so the list and its in-flight refresh stay mounted.
private struct FeedRefreshStatus: View {
    @Environment(Session.self) var model

    var body: some View {
        if model.refreshing && !model.quietRefresh {
            HStack {
                ProgressView().controlSize(.mini)
                Text(model.refreshStatus).font(.caption).foregroundStyle(Color.quieter)
            }.padding(.vertical, 6)
        }
    }
}

struct EmptyLibrary: View {
    @Environment(Session.self) private var model
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 30).fill(Color.shell).frame(width: 102, height: 102)
                    CassetteGlyph().scaleEffect(2.6).foregroundStyle(Color.cream)
                }.padding(.top, 74).padding(.bottom, 7)
                Text("Bring your shows along").font(.title2.weight(.bold)).multilineTextAlignment(.center)
                Text(
                    "Open a Sette library or a Pocket Casts export ZIP to bring in your shows, queue, and listening progress."
                )
                .font(.body).foregroundStyle(Color.quieter).lineSpacing(3)
                .multilineTextAlignment(.center)
                Button("Import history", systemImage: "square.and.arrow.down") {
                    model.showImporter = true
                }
                .buttonStyle(SetteButton(primary: true, wide: true)).padding(.top, 14)
                Button("Add a show", systemImage: "plus") { model.addingShow = true }
                    .buttonStyle(SetteButton(wide: true))
                Text("Your history stays on this device.")
                    .font(.footnote).foregroundStyle(Color.quieter)
            }.padding(.horizontal, 30).frame(maxWidth: 450)
        }
    }
}
