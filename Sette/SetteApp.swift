import BackgroundTasks
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let setteLibrary = UTType(exportedAs: "com.jyvisuals.sette.library", conformingTo: .archive)
}

@main
struct SetteApp: App {
    @State private var model: Session
    @Environment(\.scenePhase) private var phase

    init() {
        let session = Session()
        session.wake()
        _model = State(initialValue: session)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Color.cream)
                .environment(model)
                .task {
                    await model.start()
                    model.resumeWork()
                }
                .onOpenURL { url in
                    guard url.isFileURL, url.pathExtension.lowercased() == "sette" else { return }
                    Task { await model.importLibrary(url) }
                }
                .onChange(of: phase) { _, state in
                    if state == .inactive { Task { await model.hangPoster() } }
                    if state == .background {
                        model.deck.save(force: true)
                        BackgroundRefresh.schedule()
                    }
                    if state == .active && model.ready {
                        Task {
                            await model.reload()
                            model.resumeWork()
                        }
                    }
                }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) {
            await BackgroundRefresh.schedule()
            await model.start()
            await model.refreshIfDue()
        }
    }
}

/// iOS decides when this runs, usually around the times the app gets opened.
@MainActor enum BackgroundRefresh {
    nonisolated static let id = "com.jyvisuals.sette.refresh"

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = Date.now.addingTimeInterval(2 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}

struct RootView: View {
    @Environment(Session.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var barTop: CGFloat = 700
    /// The lines at the top, on the screen, and whether the cassette is still on its way there.
    @State private var lines = CGRect(x: 0, y: 62, width: 402, height: 12)
    @State private var opening = true

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            NavigationStack(path: $model.path) {
                VStack(spacing: 0) {
                    TapeRibbon()
                        .opacity(opening && !reduce ? 0 : 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lines = $0 }
                    Group {
                        if model.ready { Pages() } else { Color.clear }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(Color.backgroundInk.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Destination.self) { destination in
                    DetailScreen(destination: destination)
                }
            }
            .overlay { FlightLayer(bar: barTop) }
            .overlay { if let move = model.rack { RackStage(move: move).id(move.id) } }
            .overlay(alignment: .bottom) {
                // The open recorder shows it itself, and it’s only worth saying once.
                if !model.playerVisible {
                    FeedbackView().padding(.bottom, model.waiting.isEmpty ? 0 : NextStack.peek)
                }
            }
            if model.deck.currentID != nil {
                RecorderBar()
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { barTop = $0 }
                    .zIndex(1)
            }
            TabStrip().zIndex(2)
        }
        .foregroundStyle(Color.paper)
        .background(Color.backgroundInk.ignoresSafeArea())
        // There’s nothing to see behind a recorder that fills the screen.
        .opacity(model.lift.resting ? 0 : 1)
        .accessibilityHidden(model.returning != nil || model.playerVisible)
        .overlayPreferenceValue(CaseTargets.self) { targets in
            if let tape = model.returning {
                CaseReturn(tape: tape, targets: targets, head: model.returnHead)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // Nothing to press until it has landed.
                Color.clear.contentShape(Rectangle()).onTapGesture {}.ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
        .overlay {
            if model.importing {
                ZStack {
                    Color.black.opacity(0.54).ignoresSafeArea()
                    VStack(spacing: 18) {
                        ProgressView().tint(Color.cream)
                        Text("Opening your library…").font(.headline)
                    }
                    .padding(30).background(Color.shell, in: RoundedRectangle(cornerRadius: 24))
                }
            }
        }
        .overlay {
            if model.lift.present { RecorderStage(bar: barTop).transition(.identity) }
        }
        .overlay {
            if opening { Opening(lines: lines, ready: model.ready) { opening = false } }
        }
        .onChange(of: model.path) { model.pathChanged() }
        .onChange(of: model.playerPath) { model.pathChanged() }
        .onChange(of: model.playerVisible, initial: true) { _, open in
            if open {
                model.askAgain()
                model.lift.rise(atOnce: reduce || model.pickup != nil)
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            } else {
                model.dropQuestion()
                if reduce || model.returning != nil {
                    // The case carries the tape back to the list, over a copy of the recorder.
                    model.lift.remove()
                } else {
                    model.lift.leave()
                }
            }
        }
        .onChange(of: model.lift.present) { _, present in
            if !present { model.playerPath = [] }
        }
        .sheet(isPresented: $model.addingShow, onDismiss: { model.linkingShow = nil }) {
            AddShowView(linking: model.linkingShow)
        }
        .fileImporter(isPresented: $model.showImporter, allowedContentTypes: [.setteLibrary, .zip]) { result in
            switch result {
            case .success(let url): Task { await model.importLibrary(url) }
            case .failure: model.importError = "Couldn’t read that file. Choose it again in Files."
            }
        }
        .sheet(item: $model.sharing) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        .alert("Your library can’t be read", isPresented: $model.damaged, presenting: LibraryCopies.all().first) {
            copy in
            Button("Use the copy") { Task { await model.restore(copy) } }
            Button("Try again") { Task { await model.reload() } }
        } message: { copy in
            Text(
                "The last copy is from \(copy.date.formatted(date: .long, time: .omitted)). It has everything up to then."
            )
        }
        .alert(
            "Library",
            isPresented: Binding(get: { model.importError != nil }, set: { if !$0 { model.importError = nil } })
        ) {
            Button("OK") { model.importError = nil }
        } message: {
            Text(model.importError ?? "")
        }
        .transaction { t in
            if reduce {
                t.animation = nil
                t.disablesAnimations = true
            }
        }
    }
}

struct TabStrip: View {
    @Environment(Session.self) var model
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Page.allCases) { page in
                let selected = model.page == page
                Button {
                    model.setPage(page)
                } label: {
                    VStack(spacing: 4) {
                        Group {
                            switch page {
                            case .feed: CassetteGlyph()
                            case .filter: Image(systemName: "slider.horizontal.3")
                            case .discover: Image(systemName: "safari")
                            }
                        }
                        .font(.system(size: 20, weight: .medium))
                        .frame(height: 22)
                        Text(page.name).font(.caption.weight(selected ? .bold : .medium))
                    }
                    .foregroundStyle(selected ? Color.tapeYellow : Color.quieter)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TabPress())
                .accessibilityIdentifier("tab." + page.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.top, 4)
        .background(Color.backgroundInk)
        .overlay(alignment: .top) { Color.separator.frame(height: 0.5) }
    }
}

private struct TabPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed ? 2 : 0)
            .animation(.easeOut(duration: configuration.isPressed ? 0.04 : 0.16), value: configuration.isPressed)
    }
}

struct FeedbackView: View {
    @Environment(Session.self) var model
    @Environment(\.accessibilityReduceMotion) var reduced
    var body: some View {
        if let feedback = model.feedback {
            HStack(spacing: 14) {
                Text(feedback.message).font(.subheadline.weight(.medium)).lineLimit(3)
                Spacer(minLength: 4)
                if feedback.undo != nil {
                    Button(action: model.undo) {
                        HStack(spacing: 8) {
                            TimelineView(.animation(minimumInterval: 1 / 20, paused: reduced)) { context in
                                let fraction = 1 - max(0, min(1, context.date.timeIntervalSince(feedback.created) / 6))
                                Circle().trim(from: 0, to: reduced ? 1 : fraction).stroke(lineWidth: 2).rotationEffect(
                                    .degrees(-90))
                            }.frame(width: 13, height: 13)
                            Text("Undo").font(.subheadline.bold())
                        }.foregroundStyle(Color.cream).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
            }
            .id(feedback.id)
            // Or Undo would count as large as what the message lies on.
            .accessibilityElement(children: .contain)
            .padding(.horizontal, 16).frame(minHeight: 50)
            .background(Color(hex: "#49414F"), in: RoundedRectangle(cornerRadius: 15))
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(.horizontal, 14).padding(.bottom, 8)
            .transition(.opacity)
            .onAppear { UIAccessibility.post(notification: .announcement, argument: feedback.message) }
        }
    }
}

struct DetailScreen: View {
    let destination: Destination
    var body: some View {
        Group {
            switch destination {
            case .show(let id): ShowView(id: id)
            case .guest(let person): GuestView(person: person)
            case .preview(let id): PreviewView(id: id)
            case .downloads: DownloadsView()
            }
        }
        .background(Color.backgroundInk.ignoresSafeArea())
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Color.backgroundInk, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ view: UIActivityViewController, context: Context) {}
}

#if targetEnvironment(simulator)
    enum SimulatorInput {
        static var backup: URL? {
            guard ProcessInfo.processInfo.arguments.contains("-import-local") else { return nil }
            return URL.documentsDirectory.appendingPathComponent("Import.sette")
        }
    }
#endif
