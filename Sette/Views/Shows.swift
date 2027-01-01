import SwiftUI

struct ShowsView: View {
    @Environment(Session.self) private var model
    @State private var search = ""
    @State private var reorder = false
    @State private var quiet = false
    @State private var unfolded: Set<String> = []
    @State private var now = Date.now.timeIntervalSince1970

    var body: some View {
        let all = model.shelf.subscriptions
        let trying = all.filter { $0.trying(at: now) && !$0.favorite }
        let awake = all.filter { !$0.asleep(at: now) && (!$0.trying(at: now) || $0.favorite) }
        let sleeping = all.filter { $0.asleep(at: now) }
        let maxHours = max(1, all.map(\.stats.hours).max() ?? 1)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    SearchField(prompt: "Find a show", text: $search)
                    Menu {
                        Button("Add a show", systemImage: "plus") { model.addingShow = true }
                        Button("Import history", systemImage: "square.and.arrow.down") { model.showImporter = true }
                        Button("Downloads", systemImage: "arrow.down.circle") { model.navigate(.downloads) }
                        Button("Refresh all feeds", systemImage: "arrow.clockwise") {
                            Task { await model.refresh(all) }
                        }
                        .disabled(model.refreshing)
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                    }
                    .foregroundStyle(Color.cream).accessibilityLabel("Manage library")
                }.padding(.vertical, 6)
                if search.isEmpty {
                    if !model.unlinkedShows.isEmpty { LinkPanel(listsLeftovers: true) }
                    if !trying.isEmpty {
                        SectionLabel("Trying out")
                        ForEach(trying) { show in ShowRow(show: show, maxHours: maxHours, trial: true) }
                    }
                    if !awake.isEmpty {
                        SectionLabel("Your shows")
                        HStack {
                            Text("Last 3 months of listening").font(.footnote).foregroundStyle(Color.quieter)
                            Spacer()
                            Button("Reorder") { reorder = true }.font(.subheadline.bold()).foregroundStyle(Color.cream)
                                .frame(minHeight: 44)
                        }.padding(.horizontal, 7)
                        ForEach(awake) { show in ShowRow(show: show, maxHours: maxHours) }
                    }
                    if !sleeping.isEmpty {
                        Fold(label: "\(sleeping.count) shows you don’t play", expanded: quiet) { quiet.toggle() }
                            .padding(.top, 6)
                        if quiet {
                            let year = now - 365 * .day
                            group(
                                "No new episode in a year", shows: sleeping.filter { $0.lastPublished < year },
                                maxHours: maxHours)
                            group(
                                "Never played",
                                shows: sleeping.filter { $0.lastPublished >= year && $0.stats.lastPlayed == 0 },
                                maxHours: maxHours)
                            group(
                                "Not played in six months",
                                shows: sleeping.filter { $0.lastPublished >= year && $0.stats.lastPlayed > 0 },
                                maxHours: maxHours)
                        }
                    }
                } else {
                    let matches = all.filter {
                        $0.title.localizedCaseInsensitiveContains(search)
                            || $0.author.localizedCaseInsensitiveContains(search)
                    }
                    ForEach(matches) { show in ShowRow(show: show, maxHours: maxHours) }
                    if matches.isEmpty {
                        Text("No matching shows in your library.").foregroundStyle(Color.quieter).padding(.vertical, 16)
                    }
                }
                HStack {
                    Button("Add a show", systemImage: "plus") { model.addingShow = true }.buttonStyle(
                        SetteButton(wide: true))
                    Button("Import history") { model.showImporter = true }.buttonStyle(SetteButton(wide: true))
                }.padding(.top, 14)
                Text("\(all.count) shows · \(model.shelf.total.formatted()) episodes")
                    .font(.footnote).foregroundStyle(Color.quieter)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }.padding(.horizontal, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .sheet(isPresented: $reorder) { ReorderView(shows: awake) }
    }

    @ViewBuilder private func group(_ title: String, shows: [Podcast], maxHours: Double) -> some View {
        if !shows.isEmpty {
            Fold(label: "\(title) · \(shows.count)", expanded: unfolded.contains(title)) {
                if unfolded.contains(title) { unfolded.remove(title) } else { unfolded.insert(title) }
            }
            if unfolded.contains(title) {
                ForEach(shows) { show in ShowRow(show: show, maxHours: maxHours) }
            }
        }
    }
}

/// Imported shows arrive without feed addresses and get nothing new until they have one.
struct LinkPanel: View {
    @Environment(Session.self) private var model
    var listsLeftovers = false
    @State private var open = false

    var body: some View {
        let waiting = model.showsToLink
        VStack(alignment: .leading, spacing: 10) {
            if model.linking {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Color.cream)
                    Text(model.linkStatus).font(.subheadline.bold()).monospacedDigit()
                }
                Text("You can keep listening. The shows you play go first.")
                    .font(.footnote).foregroundStyle(Color.quieter)
            } else if !waiting.isEmpty {
                Text("\(waiting.count) \(waiting.count == 1 ? "show isn’t" : "shows aren’t") getting new episodes")
                    .font(.headline)
                Text("Sette needs to find their feeds. This sends the show names to Apple Podcasts.")
                    .font(.footnote).foregroundStyle(Color.quieter)
                Button("Find feeds") { Task { await model.linkFeeds() } }
                    .buttonStyle(SetteButton(primary: true, wide: true))
            } else if listsLeftovers {
                let left = model.unlinkedShows
                Fold(label: "\(left.count) \(left.count == 1 ? "show" : "shows") without a feed", expanded: open) {
                    open.toggle()
                }
                if open {
                    ForEach(left) { show in
                        Button(show.title) { model.navigate(.show(show.id)) }
                            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    Button("Try again") { Task { await model.linkFeeds(retry: true) } }
                        .buttonStyle(SetteButton(wide: true))
                }
            }
        }
        .foregroundStyle(Color.paper)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Color.shell, in: RoundedRectangle(cornerRadius: 13))
        .padding(.vertical, 6)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(Color.quieter)
            TextField(prompt, text: $text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.quieter)
                }
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Color.shell, in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct ShowRow: View {
    @Environment(Session.self) private var model
    let show: Podcast
    let maxHours: Double
    var trial = false
    var body: some View {
        HStack(spacing: 4) {
            Button {
                model.navigate(.show(show.id))
            } label: {
                HStack(spacing: 11) {
                    Cover(show: show, size: 54, art: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(show.title).font(show.lettering(.headline, show.deep ? .heavy : .bold))
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if !trial && show.stats.starts > 0 {
                            GeometryReader { proxy in
                                Capsule().foregroundStyle(Color.white.opacity(0.14))
                                Capsule().foregroundStyle(show.capsule)
                                    .frame(width: max(3, proxy.size.width * show.stats.hours / maxHours))
                            }.frame(height: 7)
                            HStack(spacing: 5) {
                                Text(
                                    show.stats.hours.formatted(.number.precision(.fractionLength(0...1)))
                                        + " hrs, finish "
                                        + show.stats.finishRate.formatted(.percent.precision(.fractionLength(0))))
                                if let trend = show.stats.trend { Image(systemName: trend) }
                            }.font(.footnote).foregroundStyle(Color.quieter)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(.leading, 14).padding(.vertical, trial ? 5 : 9)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shows.row")
            if trial {
                ListenRing(listens: show.stats.listens).frame(width: 44, height: 44)
                    .onTapGesture { model.navigate(.show(show.id)) }
            } else {
                Button {
                    model.adjustShow(show) { $0.favorite.toggle() }
                } label: {
                    Image(systemName: show.favorite ? "star.fill" : "star")
                        .font(.headline).foregroundStyle(show.favorite ? Color(hex: "#FFCA59") : .quieter)
                        .frame(width: 46, height: 46)
                }.buttonStyle(.plain).accessibilityLabel(show.favorite ? "Unstar \(show.title)" : "Star \(show.title)")
            }
        }
        .padding(.trailing, 5).background(Color.shell)
        .overlay(alignment: .leading) { show.tint.frame(width: 5) }
        .overlay(alignment: .trailing) { if show.deep { show.tint.frame(width: 5) } }
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .contextMenu {
            Button(show.deep ? "Make easy" : "Make deep") { model.adjustShow(show) { $0.deep.toggle() } }
            Button(show.favorite ? "Unstar" : "Star") { model.adjustShow(show) { $0.favorite.toggle() } }
        }
    }
}

private struct ReorderView: View {
    @Environment(Session.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var shows: [Podcast]
    var body: some View {
        NavigationStack {
            List {
                ForEach(shows) { show in
                    HStack {
                        Cover(show: show, size: 46, art: true)
                        Text(show.title).lineLimit(1)
                        if show.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    }
                }
                .onMove { indices, destination in shows.move(fromOffsets: indices, toOffset: destination) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Your shows").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Use scores") { save([]) } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(shows.map(\.id)) } }
            }
        }
    }
    private func save(_ ids: [String]) {
        model.enqueue { try await $0.reorder(ids) }
        dismiss()
    }
}

struct ShowView: View {
    @Environment(Session.self) var model
    let id: String
    @State private var items: [Episode] = []
    @State private var search = ""
    @State private var limit = 60
    @State private var removed = false
    @State private var removedCount = 0
    @State private var loading = true
    @State private var adjusting = false
    private var show: Podcast? { model.shelf.shows[id] }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if let show {
                    HStack(alignment: .center, spacing: 14) {
                        Cover(show: show, size: 96, art: true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(show.title).font(show.lettering(.title2, .heavy)).accessibilityAddTraits(.isHeader)
                            Text(show.author).font(.subheadline).foregroundStyle(Color.quieter).lineLimit(3)
                        }
                        Spacer(minLength: 2)
                    }.padding(.horizontal, 4).padding(.bottom, 10).accessibilityIdentifier("show.header")
                    if show.feed.isEmpty {
                        Button("Link an RSS feed", systemImage: "link") {
                            model.linkingShow = show
                            model.addingShow = true
                        }.buttonStyle(SetteButton(wide: true))
                    }
                    SearchField(prompt: "Find an episode", text: $search).padding(.bottom, 5)
                    if removed {
                        Button("Back to episodes") { removed = false }.buttonStyle(SetteButton(wide: true))
                    }
                    ForEach(items) { episode in
                        EpisodeCard(episode: episode, show: show, showLink: false)
                    }
                    if items.count >= limit {
                        ProgressView().frame(maxWidth: .infinity).onAppear { limit += 60 }
                    }
                    if items.isEmpty && !loading {
                        Text(search.isEmpty ? "No episodes here yet." : "No episodes match that search.")
                            .foregroundStyle(Color.quieter).padding(.vertical, 16)
                    }
                    if removedCount > 0 && !removed {
                        Fold(label: "\(removedCount) removed", expanded: false) {
                            removed = true
                            search = ""
                        }.padding(.top, 8)
                    }
                    if show.subscribed {
                        Button("Remove show") { model.toggleSubscription(show) }
                            .buttonStyle(SetteButton(wide: true)).padding(.vertical, 20)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, 13).padding(.bottom, 25)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let show {
                    Menu {
                        Button(show.subscribed ? "Remove show" : "Follow show") { follow(show) }
                        Button(show.favorite ? "Unstar" : "Star") { model.adjustShow(show) { $0.favorite.toggle() } }
                        Button(show.deep ? "Make easy" : "Make deep") { model.adjustShow(show) { $0.deep.toggle() } }
                        if !show.artwork.isEmpty { Button("Adjust tape art") { adjusting = true } }
                        if !show.feed.isEmpty {
                            Button("Refresh episodes") { Task { await model.refresh([show]) } }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }.accessibilityLabel("Show options")
                }
            }
        }
        .sheet(isPresented: $adjusting) { if let show { AdjustTapeView(show: show) } }
        .refreshable { if let show { await model.refresh([show]) } }
        .task(id: "\(model.revision)-\(search)-\(limit)-\(removed)") { await load() }
    }

    private func follow(_ show: Podcast) {
        model.toggleSubscription(show)
        if !show.subscribed { Task { await model.refresh([show]) } }
    }

    private func load() async {
        if !search.isEmpty { try? await Task.sleep(for: .milliseconds(160)) }
        guard !Task.isCancelled else { return }
        do {
            let result = try await model.library.episodes(show: id, removed: removed, search: search, limit: limit)
            let count = try await model.library.removedCount(show: id)
            guard !Task.isCancelled else { return }
            items = result
            removedCount = count
        } catch { model.notify(error.localizedDescription) }
        loading = false
    }
}

struct GuestView: View {
    @Environment(Session.self) var model
    let person: String
    @State private var items: [Episode] = []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(person).font(.title.bold())
                    Spacer()
                    let followed = model.shelf.followed.contains(person)
                    Button(followed ? "Following" : "Follow") { model.follow(person) }
                        .buttonStyle(SetteButton(primary: !followed))
                }.padding(.vertical, 10)
                ForEach(items) { item in
                    if let show = model.shelf.shows[item.showID] { EpisodeCard(episode: item, show: show) }
                }
            }.padding(.horizontal, 12)
        }
        .task(id: model.revision) { items = (try? await model.library.appearances(person)) ?? [] }
    }
}

struct DownloadsView: View {
    @Environment(Session.self) var model
    @State private var saved: [Episode] = []
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(saved) { item in
                    if let show = model.shelf.shows[item.showID] { EpisodeCard(episode: item, show: show) }
                }
                if saved.isEmpty {
                    ContentUnavailableView(
                        "No downloads", systemImage: "arrow.down.circle",
                        description: Text("Touch and hold an episode to save it offline."))
                }
            }.padding(.horizontal, 12)
        }
        .navigationTitle("Downloads")
        .task(id: model.downloads.saved) {
            var items: [Episode] = []
            for id in model.downloads.saved {
                if let episode = try? await model.library.episode(id) { items.append(episode) }
            }
            saved = items.sorted { $0.published > $1.published }
        }
    }
}
