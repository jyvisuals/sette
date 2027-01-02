import SwiftUI

struct ShowsView: View {
    @Environment(Session.self) private var model
    @AppStorage("showsAsSpines") private var spines = true
    @Environment(\.dynamicTypeSize) private var typeSize
    private var shelved: Bool { spines && !typeSize.isAccessibilitySize }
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
            LazyVStack(alignment: .leading, spacing: shelved ? 3 : 6) {
                HStack(spacing: 8) {
                    SearchField(prompt: "Find a show", text: $search)
                    if !typeSize.isAccessibilitySize {
                        Button {
                            spines.toggle()
                        } label: {
                            Image(systemName: spines ? "list.bullet" : "square.stack.3d.up")
                                .font(.title3.weight(.medium)).frame(width: 44, height: 44)
                        }
                        .foregroundStyle(Color.cream)
                        .accessibilityLabel(spines ? "Show as list" : "Show cassette shelf")
                        .accessibilityIdentifier("shows.layout")
                    }
                    Menu {
                        Button("Add a show", systemImage: "plus") { model.addingShow = true }
                        Button("Import history", systemImage: "square.and.arrow.down") { model.showImporter = true }
                        Button("Save a copy", systemImage: "square.and.arrow.up") { Task { await model.saveCopy() } }
                        Button("Downloads", systemImage: "arrow.down.circle") { model.navigate(.downloads) }
                        Button("Refresh all feeds", systemImage: "arrow.clockwise") {
                            Task { await model.refresh(all) }
                        }
                        .disabled(model.refreshing)
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title2)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: 44)
                    }
                    .foregroundStyle(Color.cream).accessibilityLabel("Manage library")
                }.padding(.vertical, 6)
                if search.isEmpty {
                    if !model.unlinkedShows.isEmpty { LinkPanel(listsLeftovers: true) }
                    if !trying.isEmpty {
                        SectionLabel("Trying out")
                        ForEach(trying) { show in
                            ShowRow(show: show, maxHours: maxHours, shelved: shelved, trial: true)
                        }
                    }
                    if !awake.isEmpty {
                        SectionLabel("Your shows")
                        HStack {
                            Text("Last 3 months of listening").font(.footnote).foregroundStyle(Color.quieter)
                            Spacer()
                            Button("Reorder") { reorder = true }.font(.subheadline.bold()).foregroundStyle(Color.cream)
                                .frame(minHeight: 44)
                        }.padding(.horizontal, 7)
                        ForEach(awake) { show in ShowRow(show: show, maxHours: maxHours, shelved: shelved) }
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
                    ForEach(matches) { show in ShowRow(show: show, maxHours: maxHours, shelved: shelved) }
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
                ForEach(shows) { show in ShowRow(show: show, maxHours: maxHours, shelved: shelved) }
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) private var model
    let show: Podcast
    let maxHours: Double
    var shelved: Bool
    var trial = false
    var body: some View {
        Group {
            if shelved {
                ShowSpine(show: show, trial: trial)
            } else {
                listRow
            }
        }
        .contextMenu {
            Button(show.deep ? "Make easy" : "Make deep") { model.adjustShow(show) { $0.deep.toggle() } }
            Button(show.favorite ? "Unstar" : "Star") { model.adjustShow(show) { $0.favorite.toggle() } }
        }
    }

    private var listRow: some View {
        HStack(spacing: 4) {
            Button {
                model.navigate(.show(show.id))
            } label: {
                HStack(spacing: 11) {
                    Cover(show: show, size: 54, art: true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(show.title).font(show.lettering(.headline, show.deep ? .heavy : .bold))
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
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
    }
}

/// The folded edge of the paper insert, behind the case's polished lip.
private struct ShowSpine: View {
    @Environment(Session.self) private var model
    let show: Podcast
    let trial: Bool
    @State private var stamp: UIImage?
    @State private var source = TapeSource()

    private var edition: UInt32 { TapeStyle.number(show.title) >> 6 }
    private var accent: Color { TapeStyle.matte(show.tint) }
    private var dark: Bool { edition % 4 == 0 }
    private var paper: Color {
        switch edition % 4 {
        case 0: return accent.blended(with: .keyInk, amount: 0.72)
        case 1: return accent.blended(with: .insert, amount: 0.55)
        default: return Color.insert.blended(with: accent, amount: 0.12)
        }
    }
    private var ink: Color { dark ? .insert : .keyInk }
    private var face: Font {
        let hand = TapeStyle.hand(show)
        switch edition % 3 {
        case 0: return .system(.headline, design: .serif, weight: .black).italic()
        case 1: return .system(.headline, design: .default, weight: .heavy).width(.condensed)
        default: return .custom(hand.font, size: hand.size * 0.61, relativeTo: .headline)
        }
    }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 5)
        HStack(spacing: 0) {
            Button {
                model.pullOut(show, from: source)
            } label: {
                HStack(spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 2) {
                        Text(show.title).font(face)
                            .lineLimit(2).minimumScaleFactor(0.78)
                            .fixedSize(horizontal: false, vertical: true)
                        if !trial && show.stats.starts > 0 {
                            HStack(spacing: 4) {
                                Text(show.stats.hours.formatted(.number.precision(.fractionLength(0...1))) + " hrs")
                                Text("·")
                                Text(
                                    show.stats.finishRate.formatted(.percent.precision(.fractionLength(0)))
                                        + " finished")
                                if let trend = show.stats.trend { Image(systemName: trend) }
                            }
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(ink.opacity(0.78)).lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    bands
                }
                .foregroundStyle(ink)
                .padding(.leading, 5).padding(.vertical, 5)
                .frame(minHeight: 54)
                .background(paper)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shows.row")
            if trial {
                Button {
                    model.pullOut(show, from: source)
                } label: {
                    ListenRing(listens: show.stats.listens).frame(width: 44, height: 48)
                }.buttonStyle(.plain)
            } else {
                Button {
                    model.adjustShow(show) { $0.favorite.toggle() }
                } label: {
                    Image(systemName: show.favorite ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(show.favorite ? Color.tapeYellow : Color.quieter)
                        .frame(width: 44, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(show.favorite ? "Unstar \(show.title)" : "Star \(show.title)")
            }
        }
        .padding(.leading, 5).padding(.vertical, 3)
        .background(Color(hex: "#19181D"))
        .overlay { plastic.allowsHitTesting(false) }
        .clipShape(outline)
        .overlay { outline.strokeBorder(.white.opacity(0.24), lineWidth: 0.8).allowsHitTesting(false) }
        .background { TapeSource.Marker(source: source) }
        .shadow(color: .black.opacity(0.65), radius: 1.5, y: 2)
        // Its place in the rack stays empty until it’s back.
        .opacity(model.rack?.show.id == show.id ? 0 : 1)
    }

    private var cover: some View {
        ZStack {
            show.tile
            if let stamp {
                Image(uiImage: stamp).resizable().scaledToFill()
            } else {
                Text(show.shortName).font(.headline.weight(.heavy)).foregroundStyle(show.monogram)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.black.opacity(0.28)) }
        .accessibilityHidden(true)
        .task(id: show.artwork) {
            stamp = nil
            guard let url = URL.podcast(show.artwork),
                let image = await Artwork.shared.thumbnail(url, pixels: 160), !Task.isCancelled
            else { return }
            stamp = image
            if show.coverColor.isEmpty { model.learnColor(show.id, from: image) }
        }
    }

    private var bands: some View {
        HStack(spacing: 2) {
            ink.frame(width: 2)
            accent.frame(width: 4)
            show.tint.frame(width: 8)
        }
        .frame(width: 14, height: 44)
        .scaleEffect(x: 1, y: 2)
        .rotationEffect(.degrees(edition % 2 == 0 ? 0 : 12))
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }

    private var plastic: some View {
        ZStack {
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.32), location: 0.045),
                    .init(color: .white.opacity(0.22), location: 0.08),
                    .init(color: .clear, location: 0.21),
                    .init(color: .clear, location: 0.77),
                    .init(color: .black.opacity(0.2), location: 0.91),
                    .init(color: .white.opacity(0.32), location: 0.94),
                    .init(color: .black.opacity(0.66), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            HStack(spacing: 1.5) {
                Color.white.opacity(0.25).frame(width: 1)
                Spacer()
                ForEach(0..<3) { _ in Color.white.opacity(0.16).frame(width: 1) }
                    .padding(.vertical, 8)
            }
            .padding(.horizontal, 3)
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
    /// The page comes up while its case is still on the way.
    @State private var risen = false
    private var show: Podcast? { model.shelf.shows[id] }
    private var arriving: Bool { !risen && model.rack?.opens == true && model.rack?.show.id == id }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if let show {
                    HStack(alignment: .center, spacing: 14) {
                        Cover(show: show, size: 96, art: true)
                            .opacity(model.rack?.show.id == id ? 0 : 1)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                model.landed(at: $0, for: id)
                            }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(show.title).font(show.lettering(.title2, .heavy)).accessibilityAddTraits(.isHeader)
                            Text(show.author).font(.subheadline).foregroundStyle(Color.quieter).lineLimit(3)
                        }
                        .opacity(arriving ? 0 : 1).offset(x: arriving ? 14 : 0)
                        Spacer(minLength: 2)
                    }.padding(.horizontal, 4).padding(.bottom, 10).accessibilityIdentifier("show.header")
                    Group {
                        if let silence = model.silence(of: show) {
                            HStack(spacing: 8) {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash").font(.footnote)
                                Text(silence).font(.footnote.weight(.semibold))
                                Spacer(minLength: 4)
                                Button("Try again") { Task { await model.refresh([show]) } }
                                    .font(.footnote.bold()).frame(minHeight: 44).disabled(model.refreshing)
                            }
                            .foregroundStyle(Color.cream)
                            .padding(.horizontal, 13)
                            .background(Color.shell, in: RoundedRectangle(cornerRadius: 9))
                            .padding(.bottom, 8)
                            .accessibilityIdentifier("show.silence")
                        }
                        if !show.subscribed {
                            Button("Follow show") { follow(show) }
                                .buttonStyle(SetteButton(primary: true, wide: true)).padding(.bottom, 8)
                                .accessibilityIdentifier("show.follow")
                        }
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
                        if model.fetching.contains(id) {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                        } else if items.isEmpty && !loading {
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
                    }
                    .opacity(arriving ? 0 : 1).offset(y: arriving ? 70 : 0)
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
        .background { BackAction(action: model.wayBack(from: id)).accessibilityHidden(true) }
        .onAppear {
            withAnimation(.smooth(duration: 0.4).delay(0.24)) { risen = true }
        }
        .shutsRows()
        .sheet(isPresented: $adjusting) { if let show { AdjustTapeView(show: show) } }
        .refreshable { if let show { await model.refresh([show]) } }
        .task { await model.fill(id) }
        .task(id: "\(model.revision)-\(search)-\(limit)-\(removed)") { await load() }
    }

    private func follow(_ show: Podcast) {
        model.toggleSubscription(show)
        // Its page may just have done that.
        guard !show.subscribed, show.refreshed < Date.now.timeIntervalSince1970 - 3600 else { return }
        Task { await model.refresh([show]) }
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
    @AppStorage(Downloads.setting) private var saveNext = true
    @State private var saved: [Episode] = []
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                Toggle(isOn: $saveNext) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Save what’s in Next").font(.subheadline.bold())
                        Text("The first \(Downloads.ahead), over Wi-Fi. They’re cleared once you’ve heard them.")
                            .font(.footnote).foregroundStyle(Color.quieter)
                    }
                }
                .tint(Color.tapeYellow)
                .padding(13).background(Color.shell, in: RoundedRectangle(cornerRadius: 9))
                .padding(.vertical, 8)
                .onChange(of: saveNext) { model.stockUp() }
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
