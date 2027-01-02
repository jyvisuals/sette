import SwiftUI

/// Nudge a cover once and the tape keeps it.
struct AdjustTapeView: View {
    @Environment(Session.self) private var model
    @Environment(\.dismiss) private var dismiss
    let show: Podcast
    @State private var image: UIImage?
    @State private var automatic: Double?

    private var chosen: Double? { model.coverFill(show) }
    private var filling: Bool { chosen.map { $0 >= 0 } ?? (automatic != nil) }
    private var usual: Double { automatic ?? CassettePrint.usualFill }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("Adjust tape art").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }.font(.headline).foregroundStyle(Color.cream).frame(minHeight: 44)
            }
            GeometryReader { proxy in
                let length = min(proxy.size.height, proxy.size.width * 800 / 505)
                CassetteFace(
                    image: image, title: "Episode name", tint: show.tint, progress: 0.3, playing: false, speed: 1,
                    showName: show.title, shell: TapeStyle.shell(show), hand: TapeStyle.hand(show), fill: chosen,
                    wear: TapeWear(show)
                )
                .frame(width: length, height: length * 505 / 800)
                .rotationEffect(.degrees(90))
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            Toggle(
                "Fill the tape",
                isOn: Binding(
                    get: { filling },
                    set: { model.setCoverFill($0 ? usual : -1, for: show) })
            )
            .font(.headline).tint(.tapeYellow)
            VStack(alignment: .leading, spacing: 2) {
                Text("Slide the art").font(.subheadline.bold())
                Slider(
                    value: Binding(
                        get: { max(0, chosen ?? usual) },
                        set: { model.setCoverFill(($0 * 50).rounded() / 50, for: show) }), in: 0...1
                )
                .tint(Color.cream).accessibilityLabel("Slide the art")
            }
            .disabled(!filling).opacity(filling ? 1 : 0.4)
        }
        .padding(20)
        .foregroundStyle(Color.paper)
        .presentationDetents([.large])
        .presentationBackground(Color(hex: "#2E2734"))
        .task {
            guard let url = URL.podcast(show.artwork),
                let art = await Artwork.shared.thumbnail(url, pixels: 1024)
            else { return }
            image = art
            automatic = await CassettePrint.slide(art)
        }
    }
}
