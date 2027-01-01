import SwiftUI

struct PlayerView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settings = false
    @State private var notes = false
    /// The tape is out of its frame, turning over or showing its back.
    @State private var turning = false
    @State private var angle = 0.0
    @State private var turns = 0
    @State private var opened = false
    /// The tape in the deck, as this page last saw it.
    @State private var seated: String?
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
    private var remaining: Double { deck.listening(after: elapsed) }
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
                    PlaybackSettings().presentationDetents([.height(535), .large])
                        .presentationDragIndicator(.hidden)
                        .presentationBackground(Color(hex: "#2E2734"))
                }
                .onChange(of: episode.id, initial: true) { _, id in
                    updateTape(id)
                }
                .onChange(of: dragging) { _, active in
                    if !active && stroke != nil { clearStroke() }
                }
                .onDisappear { clearStroke() }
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
            let keys = MechanicalKeys.height(in: geo.size.height)
            let gap = max(10, geo.safeAreaInsets.bottom - 8)
            ZStack(alignment: .top) {
                Drain(show: tape.show, fraction: progress, dragging: preview != nil)
                    .ignoresSafeArea()
                VStack(spacing: 0) {
                    topPanel
                    stage(tape)
                    if scrubber { timing.padding(.bottom, 8) }
                    if let error = deck.failure {
                        Text(error).font(.subheadline).foregroundStyle(Color.cream)
                            .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.bottom, 8)
                    }
                    MechanicalKeys(
                        height: keys, settings: { settings = true }, eject: eject, changing: cycle != nil
                    )
                    .padding(.horizontal, 18)
                    // The recorder runs on past the safe area to the end of the screen.
                    .padding(.bottom, gap - geo.safeAreaInsets.bottom)
                }
                .background { ShoeboxBody().ignoresSafeArea(edges: .bottom) }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .overlay(alignment: .bottom) { FeedbackView().padding(.bottom, keys + gap - geo.safeAreaInsets.bottom) }
        }
    }

    private var topPanel: some View {
        HStack(spacing: 0) {
            Button {
                model.playerVisible = false
            } label: {
                Chevron().stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .frame(width: 17, height: 7.5)
            }
            .buttonStyle(PanelKey())
            .accessibilityLabel("Minimize player")
            SpeakerGrille().frame(maxWidth: 142).frame(height: 44)
                .overlay {
                    if let preview {
                        readout(preview)
                    } else if let ads = deck.skipped {
                        skipped(ads).transition(.opacity)
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.25), value: deck.skipped)
                .padding(.leading, 9)
            Spacer(minLength: 12)
            RunningLamp(lit: deck.playing && !deck.waiting, loading: deck.waiting)
            Spacer(minLength: 12)
            Button {
                guard deck.duration > 0 else { return }
                withAnimation(reduced ? nil : Motion.open) { scrubber.toggle() }
            } label: {
                MinuteCounter(remaining: deck.duration > 0 ? remaining : nil)
                    .frame(minWidth: 48, minHeight: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("player.time")
            .accessibilityLabel(timeLabel)
            .accessibilityHint(scrubber ? "Hide scrubber" : "Show elapsed time and scrubber")
        }
        .foregroundStyle(Color.cream)
        .padding(.leading, 19).padding(.trailing, 20).padding(.top, 13).padding(.bottom, 3)
    }

    /// The time you are winding to.
    private func readout(_ time: Double) -> some View {
        window { Text("\(time.timecode) of \(deck.duration.timecode)") }.accessibilityHidden(true)
    }

    /// The ads that were just jumped over, and the way back to them.
    private func skipped(_ ads: AdBreak) -> some View {
        Button {
            DeckSounds.shared.play(.rewind)
            deck.playSkipped()
        } label: {
            window {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .heavy))
                    Text("Skipped \(ads.length.timecode)")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Skipped \(ads.length.timecode) of ads")
        .accessibilityHint("Play them")
        .accessibilityIdentifier("player.skipped")
    }

    /// A small window over the speaker.
    private func window(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .font(.system(size: 13, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(Color.cream).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: "#0B0A0C"), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
            .contentShape(Rectangle())
    }

    private func stage(_ tape: LoadedTape) -> some View {
        GeometryReader { geo in
            let height = max(1, min(geo.size.height - 20, (geo.size.width - 28) * 900 / 528))
            let width = height * 528 / 900
            surface(tape, width: width, height: height)
                .accessibilityHidden(turning)
                .overlay { if turning { turned(tape, width: width, height: height) } }
                .overlay(alignment: .bottom) { arrow(height: height) }
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .zIndex(1)
    }

    /// The deck is drawn lying down. Stand it on its end.
    private func surface(_ tape: LoadedTape, width: CGFloat, height: CGFloat) -> some View {
        let running = deck.playing && !deck.waiting && preview == nil
        return CassetteDeck(tape: tape, cycle: cycle, playing: running, empty: turning)
            .frame(width: height, height: width)
            .rotationEffect(.degrees(90))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                if cycle == nil && stroke == nil && !turning { tapPlay() }
            }
            .gesture(tapeGesture(span: height))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(tape.show.title), \(tape.episode.displayTitle)")
            .accessibilityValue(timeLabel)
            .accessibilityHint(deck.playing ? "Pause" : "Play")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("player.tape")
            .accessibilityAction { tapPlay() }
            .accessibilityAction(named: "Next tape") { changeTape(1) }
            .accessibilityAction(named: "Previous tape") { changeTape(-1) }
            .accessibilityAction(named: "Forward 30 seconds") { deck.skip(30) }
            .accessibilityAction(named: "Back 15 seconds") { deck.skip(-15) }
            .accessibilityAction(named: "Show notes") { show(notes: true) }
            .accessibilityAction(named: "Open show") { model.navigate(.show(tape.show.id)) }
    }

    private func tapPlay() {
        DeckSounds.shared.play(deck.playing ? .pause : .play)
        deck.toggle()
    }

    /// The tape turning over behind the glass, to the notes on its back.
    private func turned(_ tape: LoadedTape, width: CGFloat, height: CGFloat) -> some View {
        let scale = height / 900
        let length = 800 * 0.987 * scale
        return ZStack {
            TurningTape(
                tape: tape, playing: deck.playing && !deck.waiting && preview == nil, angle: angle, height: length
            ) {
                TapeBack(
                    episode: tape.episode, show: tape.show,
                    guest: tape.episode.guest.isEmpty ? person : tape.episode.guest,
                    loading: loadingNotes, seek: { deck.seek(to: deck.spot(atShowTime: $0)) }, close: { show(notes: false) }
                )
                .allowsHitTesting(notes)
                .accessibilityHidden(!notes)
            }
            // The cassette sits a little off center in its bay.
            .offset(x: (264 - 33 - 505 * 0.987 / 2) * scale)
            DeckWindow(open: 0)
                .frame(width: height, height: width)
                .rotationEffect(.degrees(90))
                .frame(width: width, height: height)
        }
        .onAppear { turn(to: 180) }
    }

    /// Cut into the deck in the gap below the tape.
    private func arrow(height: CGFloat) -> some View {
        Button {
            show(notes: !notes)
        } label: {
            let stroke = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
            ZStack {
                Chevron().stroke(.black, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .offset(y: -1)
                Chevron().stroke(Color(hex: "#A3958D"), style: stroke)
            }
            .frame(width: 42, height: 9)
            .rotationEffect(.degrees(notes ? 180 : 0))
            .animation(reduced ? nil : .easeInOut(duration: 0.4), value: notes)
            .padding(.bottom, height * 0.031)
            .frame(width: 150, height: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(cycle == nil ? 1 : 0)
        .animation(reduced ? nil : Motion.change, value: cycle == nil)
        .accessibilityLabel(notes ? "Turn the tape back over" : "Show notes")
        .accessibilityIdentifier("player.notes")
    }

    private func show(notes open: Bool) {
        guard open != notes, !open || cycle == nil else { return }
        notes = open
        DeckSounds.shared.play(.slide)
        if open && !turning {
            turning = true  // It starts to turn once it is on screen.
        } else {
            turn(to: open ? 180 : 0)
        }
    }

    private func turn(to target: Double) {
        guard !reduced else {
            angle = target
            turning = target > 0
            return
        }
        turns += 1
        let current = turns
        withAnimation(.timingCurve(0.45, 0.05, 0.2, 1, duration: 0.72)) {
            angle = target
        } completion: {
            // A turn that was reversed halfway also lands here.
            if current == turns && !notes { turning = false }
        }
    }

    private func putTapeBack() {
        notes = false
        turning = false
        angle = 0
    }

    private func artwork(_ show: Podcast) -> UIImage? {
        if let cover, cover.url == show.artwork { return cover.image }
        guard let url = URL.podcast(show.artwork) else { return nil }
        return Artwork.cached(url, pixels: 1024) ?? Artwork.cached(url, pixels: 512) ?? Artwork.cached(url, pixels: 160)
    }

    private func updateTape(_ id: String) {
        clearStroke()
        // This also runs when a page over the player closes. The same tape stays as it was left.
        guard id != seated else { return }
        seated = id
        putTapeBack()
        scrubber = false
        person = ""
        // Playback writes can move a show up the Feed. Preserve the order the
        // listener started with so reversing a swipe always gets them back.
        if !order.contains(id) {
            order = model.feed.flatMap { ($0.visible + $0.folded).map(\.id) }
            if !order.contains(id) { order.insert(id, at: 0) }
        }
        actOutArrival()
    }

    /// Show how the tape got into the deck. It is heard too, unless the queue moved on by itself.
    private func actOutArrival() {
        let heard = model.pickedByHand || !opened
        let empty = model.tapeOut
        let old = model.outgoingTape
        opened = true
        model.pickedByHand = false
        model.tapeOut = false
        model.outgoingTape = nil
        guard cycle?.change != .eject, empty || old != nil else { return }
        if heard { DeckSounds.shared.play(empty || reduced ? .insert : .change) }
        guard !reduced else { return }
        if empty {
            cycle = DoorCycle(change: .insert, outgoing: nil)
        } else if let (episode, show) = old {
            let previous = LoadedTape(
                episode: episode, show: show, image: artwork(show), progress: episode.fraction,
                fill: model.coverFill(show))
            cycle = DoorCycle(change: .swap, outgoing: previous)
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
        DeckSounds.shared.play(.eject)
        if reduced {
            model.eject()
            return
        }
        putTapeBack()
        scrubber = false
        cycle = DoorCycle(change: .eject, outgoing: nil)
    }

    private func clearStroke() {
        stroke = nil
        preview = nil
        deck.letGo()
        DeckSounds.shared.wind(false)
    }

    private func tapeGesture(span: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard cycle == nil, !turning else { return }
                let now = value.time.timeIntervalSinceReferenceDate
                let motion = stroke ?? TapeStroke(delta: value.translation, start: now, position: deck.position)
                stroke = motion
                guard motion.axis == .seek, deck.duration > 0, now - motion.start > 0.10 else { return }
                deck.hold()
                preview = motion.seek(
                    distance: value.translation.height, span: span, duration: deck.duration, end: now)
                // Wait until it can’t be a flick any more.
                if now - motion.start > TapeStroke.flick { DeckSounds.shared.wind(true) }
            }
            .onEnded { value in
                defer { clearStroke() }
                guard let stroke, cycle == nil, !turning else { return }
                let move = value.translation
                if stroke.axis == .change {
                    if abs(move.width) >= 38 { changeTape(move.width < 0 ? 1 : -1) }
                } else if abs(move.height) > 12, deck.duration > 0 {
                    if value.time.timeIntervalSinceReferenceDate - stroke.start < TapeStroke.flick {
                        DeckSounds.shared.play(move.height > 0 ? .forward : .rewind)
                    }
                    deck.seek(
                        to: stroke.seek(
                            distance: move.height, span: span, duration: deck.duration,
                            end: value.time.timeIntervalSinceReferenceDate))
                }
            }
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
                        if active { deck.hold() }
                        DeckSounds.shared.wind(active)
                        if !active, let preview {
                            deck.seek(to: preview)
                            self.preview = nil
                        }
                        if !active { deck.letGo() }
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
