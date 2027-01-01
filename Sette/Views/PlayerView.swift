import SwiftUI

struct PlayerView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settings = false
    @State private var notes = false
    @State private var scrubber = false
    @State private var preview: Double?
    @State private var loadingNotes = false
    @State private var formattedNotes = AttributedString()
    @State private var person = ""
    @State private var cycle: DoorCycle?
    @State private var landscape = false
    @State private var turn = 1
    @State private var cover: (url: String, image: UIImage)?
    @State private var order: [String] = []
    @State private var stroke: TapeStroke?
    @GestureState private var dragging = false

    private var deck: Deck { model.deck }
    private var elapsed: Double { preview ?? deck.position }
    private var remaining: Double { max(0, deck.duration - elapsed) / max(0.5, deck.speed) }
    private var progress: Double { deck.duration <= 0 ? 0 : min(1, max(0, elapsed / deck.duration)) }
    private var timeLabel: String {
        guard deck.duration > 0 else { return elapsed.timecode }
        return scrubber || preview != nil
            ? elapsed.timecode + " / " + deck.duration.timecode
            : "\(Int(ceil(remaining / 60))) min left"
    }

    var body: some View {
        if let episode = deck.episode, let show = deck.show {
            let tape = LoadedTape(episode: episode, show: show, image: artwork(show), progress: progress)
            Group {
                if landscape {
                    immersive(tape)
                } else {
                    player(tape)
                }
            }
            .statusBarHidden(landscape)
            .persistentSystemOverlays(landscape ? .hidden : .automatic)
            .sheet(isPresented: $settings) {
                PlaybackSettings().presentationDetents([.height(400), .large])
                    .presentationDragIndicator(.hidden)
                    .presentationBackground(Color(hex: "#2E2734"))
            }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                followOrientation()
            }
            .onChange(of: episode.id, initial: true) { _, id in
                updateTape(id)
            }
            .onChange(of: dragging) { _, active in
                if !active && stroke != nil { clearStroke() }
            }
            .task(id: cycle?.start) {
                guard let cycle else { return }
                do {
                    try await Task.sleep(for: .seconds(cycle.change.duration))
                } catch { return }
                if cycle.change == .eject { model.eject() } else { self.cycle = nil }
            }
            .task(id: episode.id) {
                guard let url = URL.podcast(show.artwork),
                    let image = await Artwork.shared.thumbnail(url, pixels: 1024), !Task.isCancelled
                else { return }
                cover = (show.artwork, image)
                deck.setArtwork(image, for: show.id)
                if show.coverColor.isEmpty { model.learnColor(show.id, from: image) }
            }
            .task(id: notes ? episode.id : nil) {
                guard notes else { return }
                formattedNotes = Self.notesText(episode.notes)
                loadingNotes = true
                defer { loadingNotes = false }
                await model.loadNotes(episode, show: show)
                guard !Task.isCancelled, let updated = deck.episode, updated.id == episode.id else { return }
                formattedNotes = Self.notesText(updated.notes)
                if updated.guest.isEmpty {
                    person = await People.guest(title: updated.displayTitle, excluding: show.author)
                }
            }
        }
    }

    private func player(_ tape: LoadedTape) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Drain(show: tape.show, fraction: progress, dragging: preview != nil)
                    .ignoresSafeArea()
                VStack(spacing: 0) {
                    playerHeader(tape.show)
                    if notes {
                        identity(tape.episode, show: tape.show)
                            .padding(.horizontal, 24)
                        if scrubber { timing }
                        noteToggle.padding(.horizontal, 24)
                        showNotes(tape.episode)
                    } else {
                        Spacer(minLength: 8)
                        let width = min(geo.size.width * 0.93, geo.size.height * 0.78)
                        surface(tape, width: width, height: width * 528 / 900)
                            .zIndex(1)
                        if scrubber || preview != nil { timing }
                        noteToggle
                        if let error = deck.failure {
                            Text(error).font(.subheadline).foregroundStyle(Color.cream)
                                .multilineTextAlignment(.center).padding(.horizontal, 20)
                        }
                        Spacer(minLength: 8)
                    }
                }
                .padding(.bottom, 65)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                MechanicalKeys(
                    safeArea: geo.safeAreaInsets.bottom, settings: { settings = true },
                    eject: eject, changing: cycle != nil
                )
                .offset(y: geo.safeAreaInsets.bottom)
            }
            .overlay(alignment: .bottom) { FeedbackView().padding(.bottom, 62) }
        }
    }

    private func immersive(_ tape: LoadedTape) -> some View {
        GeometryReader { geo in
            let rotated = geo.size.height > geo.size.width
            let width = max(geo.size.height, geo.size.width)
            let height = min(geo.size.height, geo.size.width)
            ZStack(alignment: .topTrailing) {
                DeckChassis()
                surface(tape, width: width, height: height)
                MinuteCounter(remaining: deck.duration > 0 ? remaining : nil, stacked: true)
                    .padding(.top, 16).padding(.trailing, width * 0.04)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height)
            .rotationEffect(.degrees(rotated ? Double(turn * 90) : 0))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .ignoresSafeArea()
        .accessibilityAction(.escape) { landscape = false }
    }

    private func surface(_ tape: LoadedTape, width: CGFloat, height: CGFloat) -> some View {
        let deckWidth: CGFloat = landscape ? min(width * 0.77, height * 1.575) : width
        let frameHeight: CGFloat = deckWidth * (528.0 / 900.0)
        let running = deck.playing && !deck.waiting && preview == nil
        let rotation = landscape ? turn : 0
        let hardware = CassetteDeck(tape: tape, cycle: cycle, playing: running, landscape: landscape)
            .frame(width: deckWidth, height: frameHeight)
        return ZStack { hardware }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggleView)
            .gesture(tapeGesture(turn: rotation, span: landscape ? height : width))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(tape.show.title), \(tape.episode.displayTitle)")
            .accessibilityValue(timeLabel)
            .accessibilityHint(landscape ? "Return to player" : "Open landscape tape deck")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(landscape ? "player.landscape" : "player.tape")
            .accessibilityAction { toggleView() }
            .accessibilityAction(named: "Next tape") { changeTape(1) }
            .accessibilityAction(named: "Previous tape") { changeTape(-1) }
            .accessibilityAction(named: "Forward 30 seconds") { deck.skip(30) }
            .accessibilityAction(named: "Back 15 seconds") { deck.skip(-15) }
    }

    private func followOrientation() {
        guard cycle == nil else { return }
        switch UIDevice.current.orientation {
        case .landscapeRight: turn = -1
        case .landscapeLeft: turn = 1
        default: break
        }
    }

    private func toggleView() {
        guard cycle == nil, stroke == nil else { return }
        followOrientation()
        scrubber = false
        landscape.toggle()
    }

    private func artwork(_ show: Podcast) -> UIImage? {
        if let cover, cover.url == show.artwork { return cover.image }
        guard let url = URL.podcast(show.artwork) else { return nil }
        return Artwork.cached(url, pixels: 1024) ?? Artwork.cached(url, pixels: 512) ?? Artwork.cached(url, pixels: 160)
    }

    private func updateTape(_ id: String) {
        clearStroke()
        notes = false
        scrubber = false
        person = ""
        // Playback writes can move a show up the Feed. Preserve the order the
        // listener started with so reversing a swipe always gets them back.
        if !order.contains(id) {
            order = model.feed.flatMap { ($0.visible + $0.folded).map(\.id) }
            if !order.contains(id) { order.insert(id, at: 0) }
        }
        if let (old, show) = model.outgoingTape {
            model.outgoingTape = nil
            if !reduced && cycle?.change != .eject {
                let previous = LoadedTape(episode: old, show: show, image: artwork(show), progress: old.fraction)
                cycle = DoorCycle(change: .swap, outgoing: previous)
            }
        }
    }

    private func changeTape(_ direction: Int) {
        guard cycle == nil, let id = deck.currentID, let index = order.firstIndex(of: id), order.count > 1 else {
            return
        }
        for step in 1..<order.count {
            let next = order[(index + direction * step + order.count) % order.count]
            guard let item = model.shelf.episodes[next], !item.removed,
                let show = model.shelf.shows[item.showID],
                model.localAudio != nil || model.downloads.url(for: item) != nil
            else { continue }
            model.choose(item, show: show, open: false, autoplay: deck.playing)
            return
        }
    }

    private func eject() {
        if cycle?.change == .eject { return }
        if reduced {
            model.eject()
            return
        }
        notes = false
        scrubber = false
        cycle = DoorCycle(change: .eject, outgoing: nil)
    }

    private func clearStroke() {
        stroke = nil
        preview = nil
    }

    private func tapeGesture(turn: Int, span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard cycle == nil else { return }
                let delta = TapeStroke.relative(value.translation, turn: turn)
                let now = value.time.timeIntervalSinceReferenceDate
                let motion =
                    stroke ?? TapeStroke(delta: delta, landscape: landscape, start: now, position: deck.position)
                stroke = motion
                guard motion.axis == .seek, deck.duration > 0, now - motion.start > 0.10 else { return }
                let shift = motion.distance(delta, landscape: landscape)
                preview = motion.seek(distance: shift, span: span, duration: deck.duration, end: now)
            }
            .onEnded { value in
                defer { clearStroke() }
                guard let stroke, cycle == nil else { return }
                let delta = TapeStroke.relative(value.translation, turn: turn)
                let shift = stroke.distance(delta, landscape: landscape)
                if stroke.axis == .change {
                    if abs(shift) >= 38 { changeTape(shift > 0 ? 1 : -1) }
                } else if abs(shift) > 12, deck.duration > 0 {
                    deck.seek(
                        to: stroke.seek(
                            distance: shift, span: span, duration: deck.duration,
                            end: value.time.timeIntervalSinceReferenceDate))
                }
            }
    }

    private func playerHeader(_ show: Podcast) -> some View {
        ZStack {
            Button {
                model.navigate(.show(show.id))
            } label: {
                HStack(spacing: 5) {
                    if deck.waiting { ProgressView().tint(Color.cream).controlSize(.small) }
                    Text(deck.waiting ? "Loading" : (deck.playing ? "Now playing" : "Paused"))
                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.6)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Open \(show.title)")
            .accessibilityIdentifier("player.show")
            HStack {
                Button {
                    model.playerVisible = false
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 18, weight: .bold))
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .accessibilityLabel("Minimize player")
                Spacer()
                Button {
                    guard deck.duration > 0 else { return }
                    withAnimation(reduced ? nil : Motion.open) { scrubber.toggle() }
                } label: {
                    MinuteCounter(remaining: deck.duration > 0 ? remaining : nil)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("player.time")
                .accessibilityLabel(timeLabel)
                .accessibilityHint(scrubber ? "Hide scrubber" : "Show elapsed time and scrubber")
            }
        }
        .buttonStyle(.plain).padding(.leading, 10).padding(.trailing, 15).padding(.top, 4)
        .foregroundStyle(Color.cream).frame(height: 56)
    }

    private var timing: some View {
        VStack(spacing: 3) {
            HStack {
                Text(timeLabel)
                if deck.speed != 1 { Text(deck.speed.rateLabel) }
            }
            .font(.subheadline.bold()).monospacedDigit()
            if scrubber && deck.duration > 0 {
                Slider(
                    value: Binding(get: { min(elapsed, deck.duration) }, set: { preview = $0 }),
                    in: 0...max(1, deck.duration),
                    onEditingChanged: { active in
                        if !active, let preview {
                            deck.seek(to: preview)
                            self.preview = nil
                        }
                    }
                )
                .tint(Color.cream).accessibilityLabel("Position")
                .accessibilityValue(elapsed.timecode)
                .accessibilityAdjustableAction { direction in deck.skip(direction == .increment ? 15 : -15) }
            }
        }
        .padding(.horizontal, 28).padding(.top, 12)
    }

    private func identity(_ item: Episode, show: Podcast) -> some View {
        var display = item
        display.guest = !item.guest.isEmpty ? item.guest : person
        return VStack(alignment: .leading, spacing: 9) {
            Button {
                model.navigate(.show(show.id))
            } label: {
                HStack(spacing: 10) {
                    Cover(show: show, size: 54, art: true)
                    Text(show.title).font(.headline.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.65)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(show.title)")
            .accessibilityIdentifier("notes.show")
            let name = display.guest
            GuestTitle(episode: display, show: show, style: .title2, underline: true)
                .tracking(show.deep ? -0.55 : -0.85)
                .lineSpacing(0.3)
                .lineLimit(3)
                .minimumScaleFactor(0.68)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { if !name.isEmpty { model.navigate(.guest(name)) } }
                .accessibilityAddTraits(name.isEmpty ? .isHeader : .isButton)
                .accessibilityHint(name.isEmpty ? "" : "Show other episodes with \(name)")
            if !name.isEmpty && item.displayTitle.range(of: name, options: .caseInsensitive) == nil {
                Button(name) { model.navigate(.guest(name)) }.foregroundStyle(Color.cream)
            }
        }
    }

    private var noteToggle: some View {
        Button {
            withAnimation(reduced ? nil : Motion.open) { notes.toggle() }
        } label: {
            Path { p in
                p.move(to: CGPoint(x: 2, y: 2))
                p.addLine(to: CGPoint(x: 24, y: 14))
                p.addLine(to: CGPoint(x: 46, y: 2))
            }
            .stroke(Color.cream.opacity(0.50), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .frame(width: 48, height: 16)
            .rotationEffect(.degrees(notes ? 180 : 0))
            .frame(maxWidth: .infinity, minHeight: notes ? 46 : 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(notes ? "Hide show notes" : "Show notes")
        .accessibilityIdentifier("player.notes")
    }

    private func showNotes(_ episode: Episode) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Show notes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if loadingNotes { ProgressView().controlSize(.small) }
                }
                if episode.published > 0 {
                    Text(Date(timeIntervalSince1970: episode.published).formatted(date: .long, time: .omitted))
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.cream.opacity(0.83))
                }
                if formattedNotes.characters.isEmpty && !loadingNotes {
                    Text("No notes for this episode.").foregroundStyle(Color.quieter)
                } else {
                    Text(formattedNotes).lineSpacing(5).font(.body).textSelection(.enabled).tint(Color.cream)
                }
                if let url = URL.podcast(episode.link) {
                    Link(destination: url) { Label("Episode website", systemImage: "arrow.up.right") }
                        .font(.subheadline.bold()).foregroundStyle(Color.cream).padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.bottom, 32)
        }.id(episode.id)
            .accessibilityIdentifier("player.notes.scroll")
    }

    private static func notesText(_ source: String) -> AttributedString {
        let plain = Notes.plain(source)
        let result = NSMutableAttributedString(string: plain)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
                if let value = match.url?.absoluteString, let url = URL.podcast(value) {
                    result.addAttribute(.link, value: url, range: match.range)
                }
            }
        }
        return AttributedString(result)
    }
}

private struct Drain: View {
    @Environment(\.accessibilityReduceMotion) var reduced
    let show: Podcast
    let fraction: Double
    let dragging: Bool
    var body: some View {
        GeometryReader { geo in
            let ink = Color(hex: "#1D1723")
            let spread: CGFloat = 0.10
            let edge = fraction * (1 + 2 * spread) - spread
            let base = show.wash.blended(with: .keyInk, amount: 0.12)
            let end = base.blended(with: Color(hex: "#39273D"), amount: 0.64)
            ZStack {
                ink
                LinearGradient(
                    colors: [base, base.blended(with: .keyInk, amount: 0.12), end],
                    startPoint: .top, endPoint: .bottom
                )
                .mask {
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.12), .white.opacity(0.5), .white.opacity(0.88), .white],
                        startPoint: UnitPoint(x: 0.5, y: edge - spread),
                        endPoint: UnitPoint(x: 0.5, y: edge + spread))
                }
                .animation(reduced || dragging ? nil : .easeOut(duration: 0.35), value: fraction)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
