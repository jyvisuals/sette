import SwiftUI

struct PlaybackSettings: View {
    @Environment(Session.self) var model
    @Environment(\.dismiss) var dismiss
    @AppStorage(TapeTransition.key) private var transition = TapeTransition.classic
    @AppStorage(CaseTransfer.setting) private var openCase = true
    @AppStorage(DeckFeel.setting) private var haptics = true
    @AppStorage(DeckSounds.setting) private var sounds = true
    private var deck: Deck { model.deck }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(spacing: 2.5) {
                ForEach(0..<3) { _ in
                    Capsule().fill(Color.black.opacity(0.65)).frame(width: 57, height: 2)
                        .shadow(color: .white.opacity(0.27), radius: 0.3, y: 1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .accessibilityHidden(true)
            HStack {
                Text("Playback").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.font(.headline.bold()).frame(minHeight: 44).foregroundStyle(Color.cream)
            }
            ScrollView {
                VStack(spacing: 12) {
                    HStack {
                        captions("Speed", "This show only")
                        Spacer()
                        Button {
                            model.speed(1)
                        } label: {
                            HStack(spacing: 6) {
                                if deck.speed != 1 { Image(systemName: "arrow.counterclockwise").font(.subheadline) }
                                Text(deck.speed.rateLabel).font(.title2.bold()).monospacedDigit()
                            }.frame(minHeight: 44)
                        }.foregroundStyle(Color.cream)
                            .accessibilityLabel("Reset speed to 1×")
                            .accessibilityValue(deck.speed.rateLabel)
                            .accessibilityIdentifier("speed.reset")
                    }
                    SpeedWheel(value: deck.speed, update: model.speed)
                    Divider()
                    if let current = deck.show {
                        let show = model.shelf.shows[current.id] ?? current
                        HStack {
                            captions("Skip intro", "This show only")
                            Spacer()
                            square("minus", label: "Decrease intro skip") {
                                model.adjustShow(show) { $0.intro = max(0, $0.intro - 5) }
                            }.disabled(show.intro == 0).opacity(show.intro == 0 ? 0.45 : 1)
                            Text(show.intro == 0 ? "Off" : Double(show.intro).timecode)
                                .font(.subheadline.bold()).monospacedDigit().frame(minWidth: 50)
                            square("plus", label: "Increase intro skip") {
                                model.adjustShow(show) { $0.intro = min(3600, $0.intro + 5) }
                            }
                        }
                    }
                    Divider()
                    HStack {
                        captions("Sleep timer", "Pause after a while")
                        Spacer()
                        Menu {
                            ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { value in
                                Button("\(value) minutes") { deck.setSleepTimer(minutes: value) }
                            }
                            Button("Off") { deck.setSleepTimer(minutes: nil) }
                        } label: {
                            HStack {
                                if let date = deck.sleepUntil {
                                    Text(date, style: .timer).monospacedDigit().frame(width: 72)
                                } else {
                                    Text("Off")
                                }
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }.font(.headline).foregroundStyle(Color.cream).frame(minHeight: 44)
                        }
                    }
                    Divider()
                    Toggle(isOn: Binding(get: { deck.skipsAds }, set: { model.setSkipsAds($0) })) {
                        captions("Skip ads", "Finds them on this phone")
                    }
                    .tint(Color.tapeYellow)
                    .accessibilityIdentifier("settings.ads")
                    Divider()
                    HStack {
                        captions("Tape motion", "When changing tapes")
                        Spacer()
                        Picker("Tape motion", selection: $transition) {
                            ForEach(TapeTransition.allCases, id: \.self) { motion in
                                Text(motion.rawValue).tag(motion)
                            }
                        }
                        .tint(Color.cream)
                        .labelsHidden().pickerStyle(.menu)
                        .accessibilityIdentifier("settings.motion")
                    }
                    Divider()
                    Toggle(isOn: $openCase) { captions("Open case", "When loading and ejecting a tape") }
                        .tint(Color.tapeYellow)
                        .accessibilityIdentifier("settings.case")
                    Divider()
                    Toggle(isOn: $sounds) { captions("Deck sounds", "Clicks, clunks and tape hiss") }
                        .tint(Color.tapeYellow)
                        .onChange(of: sounds) {
                            if sounds { DeckSounds.shared.play(.toggle) } else { deck.bypassLeadIn() }
                        }
                        .accessibilityIdentifier("settings.sounds")
                    Divider()
                    Toggle(isOn: $haptics) { captions("Deck haptics", "Keys, swipes and cassette movement") }
                        .tint(Color.tapeYellow)
                        .accessibilityIdentifier("settings.haptics")
                    Button("Use this speed everywhere") {
                        model.useSpeedEverywhere()
                        dismiss()
                    }
                    .buttonStyle(SetteButton(wide: true))
                }
                .padding(.vertical, 10)
            }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 20).padding(.top, 5)
        .foregroundStyle(Color.paper)
    }

    private func captions(_ main: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(main).font(.headline.bold())
            Text(sub).font(.subheadline).foregroundStyle(Color.quieter)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func square(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 44)
                .background(Color.buttonFill, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct SpeedWheel: View {
    var value: Double
    var update: (Double) -> Void
    @State private var origin: Double?
    @State private var previous: Double?
    @State private var shift = 0.0

    private func change(_ amount: Double) {
        DeckSounds.shared.play(.wheel)
        update(min(3, max(0.5, value + amount)))
    }

    nonisolated static func rate(from start: Double, displacement: CGFloat) -> Double {
        let ticks = displacement / 14
        return min(3, max(0.5, ((start * 10) + ticks).rounded() / 10))
    }

    var body: some View {
        HStack(spacing: 3) {
            Button {
                change(-0.1)
            } label: {
                Image(systemName: "minus").frame(width: 44, height: 50)
            }
            .accessibilityLabel("Slower").keyboardShortcut(.leftArrow, modifiers: [])
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(hex: "#110E15"))
                    .shadow(color: Color.white.opacity(0.19), radius: 0.5, y: 1)
                Canvas { ctx, size in
                    let pitch: CGFloat = 7
                    let ticks = Int(ceil(size.width / pitch)) + 8
                    for n in -ticks...ticks {
                        let center = size.width * 0.5 + CGFloat(n) * pitch + (value - 1) * 140 + shift
                        guard center > -7 && center < size.width + 7 else { continue }
                        let a = CGPoint(x: center - pitch / 2, y: 0)
                        let b = CGPoint(x: center + pitch / 2, y: 0)
                        let rect = Path(CGRect(x: a.x, y: 0, width: pitch + 0.25, height: size.height))
                        ctx.fill(
                            rect,
                            with: .linearGradient(
                                Gradient(colors: [
                                    Color(hex: "#292334"), Color(hex: "#786D82"), Color(hex: "#443B50"),
                                    Color(hex: "#191523"),
                                ]), startPoint: a, endPoint: b))
                        if n.isMultiple(of: 5) {
                            ctx.fill(
                                Path(CGRect(x: center - 0.7, y: 0, width: 1.4, height: 7)),
                                with: .color(Color.cream.opacity(0.6)))
                        }
                    }
                }
                .overlay {
                    LinearGradient(
                        colors: [.black.opacity(0.75), .clear, .clear, .clear, .black.opacity(0.75)],
                        startPoint: .leading, endPoint: .trailing)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6)).padding(5)
                Rectangle().fill(Color(hex: "#FFC780")).frame(width: 2.5).padding(.vertical, 1)
            }
            .frame(height: 52)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        let start = origin ?? value
                        origin = start
                        let to = Self.rate(from: start, displacement: drag.translation.width)
                        shift = min(7, max(-7, drag.translation.width - (to - start) * 140))
                        guard to != (previous ?? start) else { return }
                        previous = to
                        update(to)
                    }
                    .onEnded { _ in
                        // Once, when the wheel settles. A click at every step would talk over the episode.
                        if let origin, origin != value { DeckSounds.shared.play(.wheel) }
                        origin = nil
                        previous = nil
                        shift = 0
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Speed wheel")
            .accessibilityValue(value.rateLabel)
            .accessibilityIdentifier("speed.wheel")
            .accessibilityAdjustableAction { change($0 == .increment ? 0.1 : -0.1) }
            .sensoryFeedback(trigger: value) { _, next in next == 1 ? .impact(weight: .heavy) : .selection }
            Button {
                change(0.1)
            } label: {
                Image(systemName: "plus").frame(width: 44, height: 50)
            }
            .accessibilityLabel("Faster").keyboardShortcut(.rightArrow, modifiers: [])
        }
        .buttonStyle(.plain).font(.title3).foregroundStyle(Color.cream)
    }
}
