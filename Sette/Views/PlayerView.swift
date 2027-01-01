import SwiftUI

struct PlayerView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var settings = false
    @State private var notes = false
    @State private var scrubber = false
    @State private var preview: Double?
    @State private var verticalStart: Double?
    @State private var loadingNotes = false
    @State private var formattedNotes = AttributedString()
    @State private var person = ""

    private var deck: Deck { model.deck }
    private var elapsed: Double { preview ?? deck.position }
    private var remaining: Double { max(0, deck.duration - elapsed) / max(0.5, deck.speed) }
    private var progress: Double { deck.duration <= 0 ? 0 : min(1, max(0, elapsed / deck.duration)) }

    var body: some View {
        if let episode = deck.episode, let show = deck.show {
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Drain(show: show, fraction: progress, dragging: preview != nil)
                        .ignoresSafeArea()
                    VStack(spacing: 0) {
                        playerHeader
                        if notes {
                            VStack(alignment: .leading, spacing: 0) {
                                identity(episode, show: show, compact: true)
                                timing
                                noteToggle
                            }
                            .padding(.horizontal, 24)
                            showNotes(episode)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                Spacer(minLength: 5)
                                identity(episode, show: show, compact: false)
                                timing
                                noteToggle
                                if let error = deck.failure {
                                    Text(error).font(.subheadline).foregroundStyle(Color.cream)
                                        .padding(.vertical, 6).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 12)
                            }
                            .padding(.horizontal, 24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .simultaneousGesture(drag(height: geo.size.height))
                        }
                    }
                    .padding(.bottom, 65)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    MechanicalKeys(safeArea: geo.safeAreaInsets.bottom) { settings = true }
                        .offset(y: geo.safeAreaInsets.bottom)
                }
                .overlay(alignment: .bottom) { FeedbackView().padding(.bottom, 62) }
            }
            .sheet(isPresented: $settings) {
                PlaybackSettings().presentationDetents([.height(400), .large])
                    .presentationDragIndicator(.hidden)
                    .presentationBackground(Color(hex: "#2E2734"))
            }
            .onChange(of: episode.id) { _, _ in
                notes = false
                scrubber = false
                preview = nil
                verticalStart = nil
                person = ""
            }
            .task(id: episode.id) {
                if !episode.guest.isEmpty {
                    person = episode.guest
                } else {
                    person = await People.guest(title: episode.displayTitle, excluding: show.author)
                }
            }
            .task(id: episode.notes) {
                formattedNotes = Self.notesText(episode.notes)
            }
            .task(id: notes ? episode.id : nil) {
                guard notes else { return }
                loadingNotes = true
                defer { loadingNotes = false }
                await model.loadNotes(episode, show: show)
            }
        }
    }

    private var playerHeader: some View {
        ZStack {
            HStack(spacing: 8) {
                if deck.waiting { ProgressView().tint(Color.cream).controlSize(.small) }
                Text(deck.waiting ? "Loading" : (deck.playing ? "Now playing" : "Paused"))
                    .font(.subheadline.bold())
            }
            HStack {
                Button {
                    model.playerVisible = false
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 18, weight: .bold))
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .accessibilityLabel("Minimize player")
                Spacer()
            }
        }
        .padding(.horizontal, 10).padding(.top, 4)
        .foregroundStyle(Color.cream).frame(height: 56)
    }

    private func drag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 15)
            .onChanged { value in
                guard !notes, !scrubber, deck.duration > 0, abs(value.translation.height) > abs(value.translation.width)
                else { return }
                let start = verticalStart ?? deck.position
                verticalStart = start
                preview = min(deck.duration, max(0, start + deck.duration * value.translation.height / max(1, height)))
            }
            .onEnded { _ in
                if verticalStart != nil, let preview { deck.seek(to: preview) }
                preview = nil
                verticalStart = nil
            }
    }

    private func identity(_ item: Episode, show: Podcast, compact: Bool) -> some View {
        var display = item
        display.guest = !item.guest.isEmpty ? item.guest : person
        return VStack(alignment: .leading, spacing: compact ? 9 : 15) {
            Button {
                model.navigate(.show(show.id))
            } label: {
                HStack(spacing: 10) {
                    Cover(show: show, size: compact ? 34 : 46, art: true) { image in
                        deck.setArtwork(image, for: show.id)
                    }
                    Text(show.title).font(.headline.bold()).lineLimit(2).multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.65)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(show.title)")
            .accessibilityIdentifier("player.show")
            let name = display.guest
            GuestTitle(episode: display, show: show, style: compact ? .title2 : .largeTitle, underline: true)
                .tracking(show.deep ? -0.55 : -0.85)
                .lineSpacing(0.3)
                .lineLimit(compact ? 3 : 7)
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
        .padding(.top, compact ? 0 : 8)
    }

    private var timing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard deck.duration > 0 else { return }
                withAnimation(reduced ? nil : Motion.open) { scrubber.toggle() }
            } label: {
                HStack(spacing: 9) {
                    if deck.duration > 0 {
                        if scrubber || preview != nil {
                            Text(elapsed.timecode + "  /  " + deck.duration.timecode)
                        } else {
                            Text(
                                remaining > 60
                                    ? "\(Int(ceil(remaining/60))) min left" : "\(Int(ceil(remaining))) sec left")
                        }
                        if deck.speed != 1 { Text(deck.speed.rateLabel).opacity(0.82) }
                        ZStack {
                            Capsule().frame(width: 15, height: 1.5)
                            Circle().fill(Color.keyInk).frame(width: 4, height: 4)
                                .overlay { Circle().stroke(Color.cream, lineWidth: 1.3) }
                        }.opacity(0.59).accessibilityHidden(true)
                    } else {
                        Text(elapsed.timecode)
                    }
                }
                .font(.subheadline.bold()).monospacedDigit()
                .foregroundStyle(Color.cream).frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("player.time")
            .accessibilityHint(scrubber ? "Hide scrubber" : "Show elapsed time and scrubber")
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
        .padding(.top, notes ? 3 : 10)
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
