import SwiftUI

struct PlayerView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settings = false
    @State private var notes = false
    @State private var scrubber = false
    @State private var preview: Double?
    @State private var loadingNotes = false
    @State private var person = ""
    @State private var cycle: DoorCycle?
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
        if let episode = deck.episode, let show = deck.show.map(model.colored) {
            let tape = LoadedTape(
                episode: episode, show: show, image: artwork(show), progress: progress, fill: model.coverFill(show))
            player(tape)
                .sheet(isPresented: $settings) {
                    PlaybackSettings().presentationDetents([.height(400), .large])
                        .presentationDragIndicator(.hidden)
                        .presentationBackground(Color(hex: "#2E2734"))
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
                    loadingNotes = true
                    defer { loadingNotes = false }
                    await model.loadNotes(episode, show: show)
                    guard !Task.isCancelled, let updated = deck.episode, updated.id == episode.id else { return }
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
                    stage(tape)
                    if scrubber { timing.padding(.bottom, 6) }
                    if let error = deck.failure {
                        Text(error).font(.subheadline).foregroundStyle(Color.cream)
                            .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.bottom, 6)
                    }
                }
                .padding(.bottom, 65)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                if notes {
                    NotesCase(
                        episode: tape.episode, show: tape.show,
                        guest: tape.episode.guest.isEmpty ? person : tape.episode.guest, image: tape.image,
                        loading: loadingNotes, seek: { deck.seek(to: $0) }, close: { show(notes: false) }
                    )
                    .padding(.horizontal, 12).padding(.top, 56).padding(.bottom, 66)
                    .transition(reduced ? .opacity : .move(edge: .bottom))
                }
                MechanicalKeys(
                    safeArea: geo.safeAreaInsets.bottom, settings: { settings = true },
                    eject: eject, changing: cycle != nil
                )
                .offset(y: geo.safeAreaInsets.bottom)
            }
            .overlay(alignment: .bottom) { FeedbackView().padding(.bottom, 62) }
        }
    }

    private func stage(_ tape: LoadedTape) -> some View {
        GeometryReader { geo in
            let height = max(1, min(geo.size.height - 8, (geo.size.width - 14) * 900 / 528))
            let width = height * 528 / 900
            surface(tape, width: width, height: height)
                .overlay(alignment: .bottom) { arrow(height: height) }
                .scaleEffect(notes && !reduced ? 0.93 : 1)
                .opacity(notes ? 0.38 : 1)
                .accessibilityHidden(notes)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .zIndex(1)
    }

    /// The deck is drawn lying down. Stand it on its end.
    private func surface(_ tape: LoadedTape, width: CGFloat, height: CGFloat) -> some View {
        let running = deck.playing && !deck.waiting && preview == nil
        return CassetteDeck(tape: tape, cycle: cycle, playing: running)
            .frame(width: height, height: width)
            .rotationEffect(.degrees(90))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                if cycle == nil && stroke == nil { deck.toggle() }
            }
            .gesture(tapeGesture(span: height))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(tape.show.title), \(tape.episode.displayTitle)")
            .accessibilityValue(timeLabel)
            .accessibilityHint(deck.playing ? "Pause" : "Play")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("player.tape")
            .accessibilityAction { deck.toggle() }
            .accessibilityAction(named: "Next tape") { changeTape(1) }
            .accessibilityAction(named: "Previous tape") { changeTape(-1) }
            .accessibilityAction(named: "Forward 30 seconds") { deck.skip(30) }
            .accessibilityAction(named: "Back 15 seconds") { deck.skip(-15) }
            .accessibilityAction(named: "Show notes") { show(notes: true) }
    }

    /// Cut into the deck in the gap below the tape.
    private func arrow(height: CGFloat) -> some View {
        Button {
            show(notes: true)
        } label: {
            let stroke = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            ZStack {
                Chevron().stroke(.black, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .offset(y: -1)
                Chevron().stroke(Color(hex: "#A3958D"), style: stroke)
            }
            .frame(width: 42, height: 9)
            .padding(.bottom, height * 0.031)
            .frame(width: 150, height: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(cycle == nil ? 1 : 0)
        .animation(reduced ? nil : Motion.change, value: cycle == nil)
        .accessibilityLabel("Show notes")
        .accessibilityIdentifier("player.notes")
    }

    private func show(notes open: Bool) {
        guard !open || cycle == nil else { return }
        withAnimation(reduced ? Motion.change : .spring(duration: 0.46, bounce: 0.13)) { notes = open }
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
                let previous = LoadedTape(episode: old, show: show, image: artwork(show), progress: old.fraction,
                    fill: model.coverFill(show))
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

    private func tapeGesture(span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard cycle == nil else { return }
                let now = value.time.timeIntervalSinceReferenceDate
                let motion = stroke ?? TapeStroke(delta: value.translation, start: now, position: deck.position)
                stroke = motion
                guard motion.axis == .seek, deck.duration > 0, now - motion.start > 0.10 else { return }
                preview = motion.seek(
                    distance: value.translation.height, span: span, duration: deck.duration, end: now)
            }
            .onEnded { value in
                defer { clearStroke() }
                guard let stroke, cycle == nil else { return }
                let move = value.translation
                if stroke.axis == .change {
                    if abs(move.width) >= 38 { changeTape(move.width < 0 ? 1 : -1) }
                } else if abs(move.height) > 12, deck.duration > 0 {
                    deck.seek(
                        to: stroke.seek(
                            distance: move.height, span: span, duration: deck.duration,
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
                    if let preview {
                        Text("\(preview.timecode) of \(deck.duration.timecode)")
                            .font(.subheadline.bold()).monospacedDigit().lineLimit(1)
                    } else {
                        Text(deck.waiting ? "Loading" : (deck.playing ? "Now playing" : "Paused"))
                            .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.6)
                    }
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
