import SwiftUI

struct AddShowView: View {
    @Environment(Session.self) private var model
    @Environment(\.dismiss) private var dismiss
    let linking: Podcast?
    @State private var input = ""
    @State private var results: [DirectoryResult] = []
    @State private var busy = false
    @State private var message = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                SearchField(prompt: "Show name or RSS address", text: $input)
                    .focused($focused).submitLabel(.search).onSubmit { Task { await search() } }
                Button(URL.podcast(input) == nil ? "Search" : (linking == nil ? "Add feed" : "Link feed")) {
                    Task { await search() }
                }
                .buttonStyle(SetteButton(primary: true, wide: true))
                .disabled(busy || input.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(input.isEmpty ? 0.55 : 1)
                if busy { ProgressView().padding(.vertical) }
                if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(Color.cream) }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { result in
                            Button {
                                if let feed = result.feedUrl { Task { await add(feed) } }
                            } label: {
                                HStack(spacing: 11) {
                                    Cover(
                                        show: Podcast(
                                            id: String(result.id), title: result.collectionName,
                                            artwork: result.artworkUrl100 ?? ""), size: 56, art: true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(result.collectionName).font(.headline)
                                        Text(result.artistName).font(.subheadline).foregroundStyle(Color.quieter)
                                    }
                                    Spacer()
                                    Image(systemName: linking == nil ? "plus" : "link").foregroundStyle(Color.cream)
                                }
                                .padding(12).background(Color.shell, in: RoundedRectangle(cornerRadius: 13))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .multilineTextAlignment(.leading)
                            .disabled(busy)
                        }
                    }
                }
                Text("Searches go to Apple Podcasts. Feed addresses open directly with the publisher.")
                    .font(.footnote).foregroundStyle(Color.quieter).multilineTextAlignment(.center)
            }
            .padding(16).foregroundStyle(Color.paper)
            .background(Color.backgroundInk.ignoresSafeArea())
            .navigationTitle(linking == nil ? "Add a show" : "Link a feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            input = linking?.title ?? ""
            focused = true
        }
    }

    private func search() async {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !busy else { return }
        focused = false
        if let url = URL.podcast(query) {
            await add(url.absoluteString)
            return
        }
        guard !query.contains("://") else {
            message = "Enter an HTTPS feed address without a username or password."
            return
        }
        busy = true
        defer { busy = false }
        results = []
        message = ""
        do {
            results = try await PodcastNetwork.search(query)
            if results.isEmpty { message = "No matches. Try an RSS address." }
        } catch { message = "Search is unavailable. Try again or enter the feed address." }
    }

    private func add(_ feed: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = ""
        do {
            let id = try await model.library.subscribe(feed, linking: linking?.id)
            await model.reload()
            dismiss()
            if linking == nil {
                model.page = .feed
                model.path = [.show(id)]
            }
            model.notify(linking == nil ? "Show added" : "Feed linked")
        } catch { message = "Couldn’t load that feed. Check the address and try again." }
    }
}
