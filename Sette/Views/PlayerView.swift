import SwiftUI

struct PlayerView: View {
    var landing: CaseLanding? = nil
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settings = false
    @State private var notes = false
    /// The tape is out of its frame, turning over or showing its back.
    @State private var turning = false
    @State private var angle = 0.0
    @State private var turns = 0
    @State private var loadedID: String?
    @State private var scrubber = false
    @State private var preview: Double?
    @State private var loadingNotes = false
    @State private var person = ""
    @AppStorage(TapeTransition.key) private var transition = TapeTransition.classic
    @State private var direction = 1
    @State private var cycle: DoorCycle?
    @State private var cover: (url: String, image: UIImage)?
    @State private var order: [String] = []
    @State private var stroke: TapeStroke?
    /// How far a finger has pulled the tape out, as a part of the whole change.
    @State private var pulled = 0.0
    @State private var trial: (next: LoadedTape, cycle: DoorCycle)?
    /// The tape has come off its poles, so the show waits.
    @State private var lifted = false
    /// Where the cogs stand while the tape turns over. Nothing turns them then, even if the show goes on.
    @State private var stillAt: Double?
    /// What the finger did of the change that comes next.
    @State private var head = 0.0
    /// This drag has turned the tape over already.
    @State private var turnedOver = false
    @GestureState private var dragging = false
    /// A finger on the recorder itself, and whether it set off up or down.
    @GestureState private var moving = false
    @State private var upright: Bool?
    /// A tape from Discover ended and popped up. Snapping off its tab keeps the show.
    @State private var asking: Podcast?
    @State private var snapped: Date?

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
        if let landing {
            GeometryReader { geo in
                TimelineView(.animation) { frame in
                    let shot = CaseTransfer(
                        pickup: landing.pickup,
                        elapsed: frame.date.timeIntervalSince(landing.start), width: geo.size.width, reversing: true)
                    recorder(landing.tape, geo: geo, shot: shot)
                }
            }
        } else if let episode = deck.episode, let show = deck.show.map(model.colored) {
            let tape = LoadedTape(
                episode: episode, show: show, image: artwork(show), progress: progress, fill: model.coverFill(show))
            asks(player(tape), episode: episode, show: show)
                .sheet(isPresented: $settings) {
                    PlaybackSettings().presentationDetents([.height(630), .large])
                        .presentationDragIndicator(.hidden)
                        .presentationBackground(Color(hex: "#2E2734"))
                }
                .onChange(of: episode.id, initial: true) { _, id in
                    updateTape(id)
                }
                .onChange(of: dragging) { _, active in
                    if !active && stroke != nil { clearStroke() }
                }
                .onChange(of: moving) { _, active in
                    guard !active else { return }
                    upright = nil
                    if model.playerVisible { model.lift.fallBack() }
                }
                .accessibilityAction(.escape) { model.putAway() }
                .onDisappear {
                    clearStroke()
                    // Nothing falls back into a player that’s gone, and the show would stay silent.
                    seat()
                }
                .task(id: cycle?.start) {
                    guard let cycle else { return }
                    do {
                        if cycle.source != nil {
                            try await DeckFeel.perform(CaseTransfer.cues, from: cycle.start)
                        }
                        let left = cycle.duration - Date.now.timeIntervalSince(cycle.start)
                        if left > 0 { try await Task.sleep(for: .seconds(left)) }
                    } catch { return }
                    if cycle.change == .eject { model.eject() } else { self.cycle = nil }
                }
                .task(id: episode.id) {
                    guard let url = URL.podcast(show.artwork) else { return }
                    // Reuse the Feed artwork after a cold launch. Wait for each fitted
                    // label before replacing the print already visible on the tape.
                    if tape.image == nil,
                        let local = await Artwork.shared.thumbnail(url, pixels: 512, localOnly: true)
                    {
                        await CassettePrint.prepare(local, fill: tape.fill)
                        guard !Task.isCancelled else { return }
                        cover = (show.artwork, local)
                    }
                    guard let image = await Artwork.shared.thumbnail(url, pixels: 1024),
                        !Task.isCancelled else { return }
                    await CassettePrint.prepare(image, fill: tape.fill)
                    guard !Task.isCancelled else { return }
                    cover = (show.artwork, image)
                    deck.setArtwork(image, for: show.id)
                    if show.coverColor.isEmpty { model.learnColor(show.id, from: image) }
                    // Have the next tape’s label ready, for when this one is pulled out.
                    if let next = neighbor(1), let url = URL.podcast(next.show.artwork),
                        let art = await Artwork.shared.thumbnail(url, pixels: 512)
                    {
                        await CassettePrint.prepare(art, fill: model.coverFill(next.show))
                    }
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
            TimelineView(.animation(paused: cycle?.source == nil)) { frame in
                let shot = cycle.flatMap { current in
                    current.source.map {
                        CaseTransfer(
                            pickup: $0, elapsed: frame.date.timeIntervalSince(current.start), width: geo.size.width)
                    }
                }
                recorder(tape, geo: geo, shot: shot)
            }
        }
    }

    private func recorder(_ tape: LoadedTape, geo: GeometryProxy, shot: CaseTransfer?) -> some View {
        let dx = shot?.recorderX ?? 0
        let sliding = (shot?.pan ?? 1) < 1
        let keys = MechanicalKeys.height(in: geo.size.height)
        let gap = max(10, geo.safeAreaInsets.bottom - 8)
        return ZStack(alignment: .top) {
            if let shot { PickupBackdrop(scene: shot) }
            // Carry the same wash behind the glass across the player handoff.
            Drain(show: tape.show, fraction: landing?.tape.progress ?? progress, dragging: preview != nil)
                .ignoresSafeArea()
                .opacity(shot?.pan ?? 1)
            VStack(spacing: 0) {
                topPanel.offset(x: dx).modifier(AfterTheBar())
                stage(tape, shot: shot)
                if scrubber { timing.padding(.bottom, 8) }
                if let error = deck.failure {
                    Text(error).font(.subheadline).foregroundStyle(Color.cream)
                        .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.bottom, 8)
                }
                MechanicalKeys(
                    height: keys, settings: { settings = true }, eject: { eject(tape) },
                    changing: cycle != nil || landing != nil
                )
                .padding(.horizontal, 18)
                .offset(x: dx)
                .simultaneousGesture(away)
                // The key’s independent latch animation would interpolate from
                // its resting position across the list on the very first frame.
                .transaction { if shot != nil { $0.disablesAnimations = true } }
                .opacity(shot?.pan == 0 ? 0 : 1)
                // The recorder runs on past the safe area to the end of the screen.
                .padding(.bottom, gap - geo.safeAreaInsets.bottom)
            }
            // A key can move under a finger during the pan. Expose all the
            // controls together once the recorder reaches its resting position.
            .allowsHitTesting(!sliding)
            .accessibilityHidden(sliding)
            .background { ShoeboxBody().ignoresSafeArea(edges: .bottom).offset(x: dx) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .bottom) { FeedbackView().padding(.bottom, keys + gap - geo.safeAreaInsets.bottom) }
    }

    private var topPanel: some View {
        HStack(spacing: 0) {
            SpeakerGrille().frame(maxWidth: 196).frame(height: 44)
                .overlay {
                    if asking != nil {
                        window { Text(snapped == nil ? "Keep this show?" : "It’s a keeper.") }.transition(.opacity)
                    } else if let preview {
                        readout(preview)
                    } else if let spot = deck.leftAt {
                        wayBack(to: spot).transition(.opacity)
                    } else if let ads = deck.skipped {
                        skipped(ads).transition(.opacity)
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.25), value: deck.skipped)
                .animation(reduced ? nil : .easeOut(duration: 0.25), value: deck.leftAt)
            Spacer(minLength: 12)
            RunningLamp(lit: deck.playing && !deck.waiting && !lifted, loading: deck.waiting && !lifted)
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
        // Keep the counter and the undo key individually reachable inside the swipe area.
        .accessibilityElement(children: .contain)
        .foregroundStyle(Color.cream)
        .padding(.leading, 19).padding(.trailing, 20).padding(.top, 13).padding(.bottom, 3)
        .contentShape(Rectangle())
        .simultaneousGesture(away)
    }

    /// Up or down takes the whole recorder along, and what was there before is still there.
    private var away: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($moving) { _, state, _ in state = true }
            .onChanged { value in
                guard cycle == nil, landing == nil, model.playerVisible else { return }
                let move = value.translation
                if upright == nil { upright = abs(move.height) > abs(move.width) * 1.3 }
                if upright == true { model.lift.follow(move.height) }
            }
            .onEnded { value in
                if upright == true { model.letGo(value.translation, flung: value.predictedEndTranslation) }
            }
    }

    /// The time you are winding to.
    private func readout(_ time: Double) -> some View {
        window { Text("\(time.timecode) of \(deck.duration.timecode)") }.accessibilityHidden(true)
    }

    /// Where the tape was before it was wound a long way.
    private func wayBack(to spot: Double) -> some View {
        Button {
            DeckSounds.shared.play(.rewind)
            deck.goBack()
        } label: {
            window {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 11, weight: .heavy))
                    Text("Back to \(spot.timecode)")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Undoes the last wind")
        .accessibilityIdentifier("player.back")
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

    private func stage(_ tape: LoadedTape, shot: CaseTransfer?) -> some View {
        GeometryReader { geo in
            let height = max(1, min(geo.size.height - 20, (geo.size.width - 28) * 900 / 528))
            let width = height * 528 / 900
            let pickup = shot.map { TapeHinge.Pickup(scene: $0, pose: $0.placement(in: geo.frame(in: .global))) }
            ZStack {
                Color.clear.contentShape(Rectangle()).gesture(away)
                if let pickup {
                    OpenCase(tape: tape, pose: pickup.pose, scene: pickup.scene, front: false)
                }
                surface(tape, width: width, height: height, pickup: pickup)
                    .accessibilityHidden(turning)
                    .overlay { if turning { turned(tape, width: width, height: height) } }
                    .modifier(StandingUp())
                    .offset(x: shot?.recorderX ?? 0)
                if let pickup {
                    OpenCase(tape: tape, pose: pickup.pose, scene: pickup.scene, front: true)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // With no row to go back to, the case ends up in the bar’s window.
            .opacity(landing?.printed == false ? min(1, (shot?.elapsed ?? 1) / 0.3) : 1)
        }
        .zIndex(1)
    }

    /// The deck is drawn lying down. Stand it on its end.
    private func surface(_ tape: LoadedTape, width: CGFloat, height: CGFloat, pickup: TapeHinge.Pickup?) -> some View {
        let running = landing == nil && deck.playing && !deck.waiting && preview == nil && !lifted
        let wheels = TapeStroke.wheels(in: CGSize(width: width, height: height))
        return CassetteDeck(
            tape: tape, cycle: cycle, playing: running, empty: turning, pickup: pickup, trial: trial, pulled: pulled,
            snapped: snapped != nil
        )
            .environment(\.reelRush, deck.rush)
            .frame(width: height, height: width)
            .rotationEffect(.degrees(90))
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapTape)
            .gesture(tapeGesture(tape, height: height, winds: false))
            .overlay(alignment: .topLeading) {
                // Only a hand on the wheels winds.
                Color.clear.contentShape(Rectangle())
                    .frame(width: wheels.width, height: wheels.height)
                    .onTapGesture(perform: tapTape)
                    .gesture(tapeGesture(tape, height: height, winds: true))
                    .offset(x: wheels.minX, y: wheels.minY)
            }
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
            .accessibilityAction(named: "Close player") { model.putAway() }
            .overlay(alignment: .topLeading) {
                if let asking {
                    KeepTab(
                        spot: TapeHinge.tab(on: CGSize(width: width, height: height)), floor: height + 26,
                        shell: TapeStyle.shell(tape.show), show: asking.title, snapped: snapped, keep: snapTab)
                }
            }
    }

    private func tapTape() {
        if cycle == nil && stroke == nil && !turning && asking == nil { tapPlay() }
    }

    private func tapPlay() {
        DeckSounds.shared.play(deck.playing ? .pause : .play)
        model.pressPlay()
    }

    /// The tape turning over behind the glass, to the notes on its back.
    private func turned(_ tape: LoadedTape, width: CGFloat, height: CGFloat) -> some View {
        let scale = height / 900
        let length = 800 * 0.987 * scale
        var front = tape
        front.progress = stillAt ?? tape.progress
        return ZStack {
            TurningTape(tape: front, playing: false, angle: angle, height: length) {
                TapeBack(
                    episode: tape.episode, show: tape.show,
                    guest: tape.episode.guest.isEmpty ? person : tape.episode.guest,
                    loading: loadingNotes, seek: { deck.seek(to: deck.spot(atShowTime: $0)) }, close: { show(notes: false) }
                )
                .allowsHitTesting(notes)
                .accessibilityHidden(!notes)
                .modifier(AcrossPan(changed: { turnBack($0) }, ended: { endTurnBack() }))
            }
            // The cassette sits a little off center in its bay.
            .offset(x: (264 - 33 - 505 * 0.987 / 2) * scale)
            DeckWindow(open: 0)
                .frame(width: height, height: width)
                .rotationEffect(.degrees(90))
                .frame(width: width, height: height)
        }
        .onAppear { if notes && angle != 180 { turn(to: 180) } }
    }

    /// `onward` keeps turning the same way instead of going back the way it came.
    private func show(notes open: Bool, onward: Bool = false) {
        guard open != notes, !open || cycle == nil else { return }
        stillAt = progress
        notes = open
        DeckSounds.shared.play(.slide)
        if open && !turning {
            turning = true  // It starts to turn once it is on screen.
        } else {
            turn(to: open ? 180 : (onward ? 360 : 0))
        }
    }

    private func turn(to target: Double) {
        guard !reduced else {
            angle = target.truncatingRemainder(dividingBy: 360)
            turning = notes
            return
        }
        turns += 1
        let current = turns
        withAnimation(.timingCurve(0.45, 0.05, 0.2, 1, duration: max(0.3, 0.72 * abs(target - angle) / 180))) {
            angle = target
        } completion: {
            // A turn that was reversed halfway also lands here.
            guard current == turns, !notes else { return }
            turning = false
            angle = 0
        }
    }

    // MARK: Keeping a show

    private func asks(_ player: some View, episode: Episode, show: Podcast) -> some View {
        player
            .task(id: model.question) {
                guard let question = model.question, question.show.id == show.id else { return }
                await ask(question)
            }
            .task(id: snapped) {
                if snapped != nil { await finishKeeping() }
            }
            .onChange(of: episode.completed) { _, done in
                // It plays again, or was wound back. The Feed can ask instead.
                if !done && asking != nil { stopAsking() }
            }
    }

    /// The door opens and the tape pops up, with the tab on its edge aglow.
    private func ask(_ question: Session.Question) async {
        do {
            // Let the end of the tape sound first, and a player that is on its way up arrive.
            try await Task.sleep(for: .seconds(0.55))
            if notes {
                show(notes: false)
                try await Task.sleep(for: .seconds(0.8))
            }
            guard cycle == nil, stroke == nil, !turning, deck.episode?.completed == true else { return }
            trial = nil
            scrubber = false
            DeckSounds.shared.play(.slide)
            if DeckFeel.enabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
            withAnimation(reduced ? nil : .linear(duration: 0.34)) { pulled = TapeTransition.classic.lead }
            withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { asking = question.show }
            UIAccessibility.post(notification: .announcement, argument: "Keep \(question.show.title)?")
            if question.kept {
                try await Task.sleep(for: .seconds(1))
                snapTab()
            }
        } catch {}
    }

    private func snapTab() {
        guard let asking, snapped == nil else { return }
        DeckSounds.shared.play(.toggle)
        if DeckFeel.enabled { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 1) }
        snapped = .now
        if model.question?.kept != true { model.answer(asking, keep: true, tellAfter: 1.5) }
        UIAccessibility.post(notification: .announcement, argument: "It’s a keeper.")
    }

    /// The tab falls, the tape drops back in and the door shuts.
    private func finishKeeping() async {
        do {
            try await Task.sleep(for: .seconds(KeepTab.landing))
            DeckSounds.shared.play(.wheel)
            try await Task.sleep(for: .seconds(1.25 - KeepTab.landing))
            DeckSounds.shared.play(.insert, from: 0.62)
            withAnimation(reduced ? nil : .linear(duration: 0.4)) { pulled = 0 }
            try await Task.sleep(for: .seconds(1.1))
        } catch { return }
        withAnimation(reduced ? nil : .easeOut(duration: 0.25)) { asking = nil }
        snapped = nil
        model.dropQuestion()
    }

    private func stopAsking() {
        guard asking != nil else { return }
        withAnimation(reduced ? nil : .linear(duration: 0.3)) {
            pulled = 0
            asking = nil
        }
        snapped = nil
        model.dropQuestion()
    }

    // MARK: Across the tape

    /// Follow a finger across. To the left the glass opens on its hinge, for the next tape. To the right the
    /// tape starts to turn over. Nothing clicks, and nothing has changed, until the catch gives way.
    private func pull(_ distance: CGFloat, from tape: LoadedTape) {
        let next = neighbor(1)
        let amount = TapeStroke.pull(distance, blocked: distance < 0 && next == nil)
        if amount < 0 && !lifted {
            lifted = true
            deck.hold()
        } else if amount > 0 && lifted {
            seat()
        }
        if amount <= 0 {
            if turning {
                angle = 0
                turning = false
            }
            if !reduced {
                if trial == nil, let next {
                    let loaded = LoadedTape(
                        episode: next.episode, show: next.show, image: artwork(next.show),
                        progress: next.episode.fraction, fill: model.coverFill(next.show))
                    trial = (loaded, DoorCycle(change: .swap, outgoing: tape, style: transition, direction: -1))
                }
                pulled = -amount * transition.lead
            }
            guard amount <= -1, let next else { return }
            giveWay()
            head = reduced ? 0 : transition.lead
            load(next, toward: -1)
        } else {
            pulled = 0
            if !reduced {
                if !turning { stillAt = progress }
                turning = true
                angle = 52 * amount
            }
            guard amount >= 1 else { return }
            giveWay()
            show(notes: true)
        }
    }

    /// The catch clicks once. Whatever else this finger does, it’s done.
    private func giveWay() {
        stroke?.spent = true
        DeckSounds.shared.play(.toggle)
        if DeckFeel.enabled { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9) }
    }

    /// Let go too soon, and it falls back onto its poles. They take it along again.
    private func fallBack() {
        if pulled > 0 {
            withAnimation(reduced ? nil : .spring(duration: 0.32, bounce: 0.1)) { pulled = 0 } completion: {
                guard pulled == 0, stroke?.axis != .change else { return }
                trial = nil
                seat()
            }
        } else {
            seat()
        }
        if turning && !notes { turn(to: 0) }
    }

    private func seat() {
        guard lifted else { return }
        lifted = false
        if deck.playing && DeckFeel.enabled { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
        deck.letGo()
    }

    /// On the back, a finger going either way brings the front around.
    private func turnBack(_ distance: CGFloat) {
        guard notes, !turnedOver else { return }
        if angle == 180 { stillAt = progress }
        let amount = TapeStroke.pull(distance)
        if !reduced { angle = 180 + 52 * amount }
        guard abs(amount) >= 1 else { return }
        turnedOver = true
        giveWay()
        show(notes: false, onward: amount > 0)
    }

    private func endTurnBack() {
        if notes && !turnedOver && angle != 180 { turn(to: 180) }
        turnedOver = false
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
        // A pop from Show brings this view back with the same tape. Keep its
        // notes side visible without replaying the arrival or resetting the time.
        guard loadedID != id else { return }
        // The finger that pulled the last tape out can still be down. It has done its part.
        let pulling = stroke?.spent == true ? stroke : nil
        asking = nil
        snapped = nil
        lifted = false
        clearStroke()
        stroke = pulling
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
        head = 0
        pulled = 0
        trial = nil
        loadedID = id
    }

    /// Show how the tape got into the deck. It is heard too, unless the queue moved on by itself.
    private func actOutArrival() {
        let heard = model.pickedByHand || loadedID == nil
        let empty = model.tapeOut
        let old = model.outgoingTape
        let pickup = model.pickup
        model.pickup = nil
        model.pickedByHand = false
        model.tapeOut = false
        model.outgoingTape = nil
        guard cycle?.change != .eject else { return }
        if !reduced, let pickup {
            cycle = DoorCycle(change: .insert, outgoing: nil, source: pickup)
            return
        }
        guard empty || old != nil else { return }
        if heard {
            DeckSounds.shared.play(
                empty || reduced ? .insert : .change, from: head * TapeMotion.Change.swap.duration)
        }
        guard !reduced else { return }
        if empty {
            // With no outgoing cassette there is nothing to turn over or slide away.
            cycle = DoorCycle(change: .insert, outgoing: nil)
        } else if let (episode, show) = old {
            let previous = LoadedTape(
                episode: episode, show: show, image: artwork(show), progress: episode.fraction,
                fill: model.coverFill(show))
            cycle = DoorCycle(
                change: .swap, outgoing: previous, style: transition, direction: direction, head: head)
            direction = 1
        }
    }

    private func changeTape(_ direction: Int) {
        guard cycle == nil, let next = neighbor(direction) else { return }
        load(next, toward: -direction)
    }

    private func load(_ next: (episode: Episode, show: Podcast), toward direction: Int) {
        self.direction = direction
        model.choose(next.episode, show: next.show, open: false, autoplay: deck.playing, head: head)
    }

    /// The tape that comes after this one, or before it.
    private func neighbor(_ direction: Int) -> (episode: Episode, show: Podcast)? {
        guard let id = deck.currentID, let index = order.firstIndex(of: id), order.count > 1 else { return nil }
        for step in 1..<order.count {
            let next = order[(index + direction * step + order.count) % order.count]
            let trial = model.picks.first { $0.episode.id == next }
            guard let item = model.shelf.episodes[next] ?? trial?.episode, !item.removed,
                let show = model.shelf.shows[item.showID] ?? trial?.show,
                model.localAudio != nil || model.downloads.url(for: item) != nil
            else { continue }
            return (item, show)
        }
        return nil
    }

    private func eject(_ tape: LoadedTape) {
        if cycle?.change == .eject { return }
        // A tape that comes out stops. A swipe up or down leaves it playing.
        if deck.playing { deck.pause() }
        if let asking, snapped == nil {
            // Taking the tape out without snapping the tab is a no.
            model.answer(asking, keep: false)
            model.returnHead = 0.225
        }
        DeckSounds.shared.play(.eject, from: model.returnHead)
        let useCase = UserDefaults.standard.object(forKey: CaseTransfer.setting) as? Bool ?? true
        if reduced || useCase {
            // Hand off to a non-interactive copy of the same deck over the live
            // page. Nothing slides after the lid shuts.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { model.eject(returning: reduced ? nil : tape) }
        } else {
            putTapeBack()
            scrubber = false
            cycle = DoorCycle(change: .eject, outgoing: nil, head: model.returnHead > 0 ? 0.4 : 0)
            model.returnHead = 0
        }
    }

    private func clearStroke() {
        if stroke?.axis == .change, stroke?.spent != true { fallBack() }
        if stroke?.axis == .seek, stroke?.winds == false, model.playerVisible { model.lift.fallBack() }
        stroke = nil
        preview = nil
        // A tape on its way back to its poles isn’t there yet.
        if !lifted { deck.letGo() }
    }

    /// Measured on the screen, because the recorder can move along with the finger.
    private func tapeGesture(_ tape: LoadedTape, height: CGFloat, winds: Bool) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                guard cycle == nil, !notes, stroke != nil || !turning, snapped == nil else { return }
                let now = value.time.timeIntervalSinceReferenceDate
                var motion = stroke ?? TapeStroke(delta: value.translation, start: now, position: deck.position)
                if stroke == nil { motion.winds = winds }
                stroke = motion
                guard !motion.spent else { return }
                if motion.axis == .change {
                    if asking == nil { pull(value.translation.width, from: tape) }
                    return
                }
                guard motion.winds else {
                    model.lift.follow(value.translation.height)
                    return
                }
                guard deck.duration > 0, asking == nil, now - motion.start > 0.10 else { return }
                deck.hold()
                let spot = motion.seek(
                    distance: value.translation.height, span: height, duration: deck.duration, end: now)
                preview = spot
                // Wait until it can’t be a flick any more.
                if now - motion.start > TapeStroke.flick { deck.wind(to: spot) }
            }
            .onEnded { value in
                defer { clearStroke() }
                guard let stroke, !stroke.spent, cycle == nil, asking == nil || stroke.axis == .seek && !stroke.winds
                else { return }
                let move = value.translation
                if asking == nil, TapeStroke.isTap(move, lasting: value.time.timeIntervalSinceReferenceDate - stroke.start) {
                    tapPlay()
                } else if stroke.axis == .seek, stroke.winds, abs(move.height) > 12, deck.duration > 0 {
                    if value.time.timeIntervalSinceReferenceDate - stroke.start < TapeStroke.flick {
                        DeckSounds.shared.play(move.height > 0 ? .forward : .rewind)
                    }
                    deck.seek(
                        to: stroke.seek(
                            distance: move.height, span: height, duration: deck.duration,
                            end: value.time.timeIntervalSinceReferenceDate))
                } else if stroke.axis == .seek, !stroke.winds {
                    // Up or down anywhere but on the wheels puts the player away.
                    model.letGo(move, flung: value.predictedEndTranslation)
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
                    value: Binding(
                        get: { min(elapsed, deck.duration) },
                        set: { spot in
                            preview = spot
                            deck.wind(to: spot)
                        }),
                    in: 0...max(1, deck.duration),
                    onEditingChanged: { active in
                        if active { deck.hold() }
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

/// The glowing tab on the edge of a tape that popped up. It snaps off, tumbles past the tape, bounces once on
/// the keys and is gone.
private struct KeepTab: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let spot: CGRect
    /// The top of the keys.
    let floor: CGFloat
    let shell: TapeStyle.Shell
    let show: String
    let snapped: Date?
    let keep: () -> Void

    /// When it hits the keys.
    static let landing = 0.66

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let snapped {
                if !reduced {
                    TimelineView(.animation) { frame in
                        let fall = Self.fall(at: frame.date.timeIntervalSince(snapped), drop: floor - spot.midY)
                        SnappedTab(shell: shell)
                            .frame(width: spot.width * 0.74, height: spot.height * 0.86)
                            .rotation3DEffect(.degrees(fall.turn * 1.7), axis: (x: 1, y: 0.3, z: 0))
                            .rotationEffect(.degrees(fall.turn))
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 4)
                            .position(x: spot.midX + fall.x, y: spot.midY + fall.y)
                            .opacity(fall.opacity)
                    }
                    .allowsHitTesting(false)
                }
            } else {
                Button(action: keep) {
                    RoundedRectangle(cornerRadius: 6).inset(by: -4)
                        .stroke(Color.tapeYellow, lineWidth: 2.5)
                        .shadow(color: .tapeYellow, radius: 7)
                        .background {
                            RoundedRectangle(cornerRadius: 6).inset(by: -4).fill(Color.tapeYellow.opacity(0.14))
                        }
                        .phaseAnimator(reduced ? [1.0] : [0.55, 1.0]) { glow, level in
                            glow.opacity(level)
                        } animation: { _ in
                            .easeInOut(duration: 0.75)
                        }
                        .frame(width: spot.width, height: spot.height)
                        .padding(12).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: spot.midX, y: spot.midY)
                .accessibilityLabel("Keep \(show)")
                .accessibilityHint("Snaps the tab off the tape. Eject lets the show go.")
                .accessibilityIdentifier("player.keep")
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A small hop off the edge, then down. What’s left after the bounce carries it off the keys.
    static func fall(at time: Double, drop: CGFloat) -> (x: CGFloat, y: CGFloat, turn: Double, opacity: Double) {
        let hop = -150.0
        let gravity = 2 * (Double(drop) - hop * landing) / (landing * landing)
        let x = 30 * min(time, landing) / landing + 26 * max(0, time - landing)
        if time < landing {
            return (x, hop * time + gravity * time * time / 2, 420 * time, 1)
        }
        let since = time - landing
        let up = -0.24 * (hop + gravity * landing)
        let y = Double(drop) + up * since + gravity * since * since / 2
        return (x, y, 420 * landing + 260 * since, max(0, 1 - max(0, since - 0.3) / 0.16))
    }
}

/// A pan across a page that scrolls up and down.
private struct AcrossPan: ViewModifier {
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(CardPan(changed: changed, ended: { _, _ in ended() }))
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .onChanged { drag in
                        if SwipeDirection.horizontal(CGPoint(x: drag.translation.width, y: drag.translation.height)) {
                            changed(drag.translation.width)
                        }
                    }
                    .onEnded { _ in ended() })
        }
    }
}

struct Drain: View {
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
