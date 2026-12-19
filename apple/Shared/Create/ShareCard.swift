import SwiftUI

/// A post-ready card: the picture, the description that made it, and a small brand footer
struct ShareCardView: View {
    let image: CGImage
    let prompt: String
    var styleTitle: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)

            if !prompt.isEmpty {
                Text(verbatim: "“\(prompt)”")
                    .font(.system(size: 26, weight: .medium, design: .serif))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(4)
                    .environment(\.layoutDirection, .leftToRight)
            }

            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Brand.name)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Made on device")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                if let styleTitle {
                    Text(styleTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.15), in: Capsule())
                }
            }
        }
        .padding(36)
        .frame(width: 1080)
        .background(
            LinearGradient(colors: [Theme.ink, Color(red: 0.10, green: 0.10, blue: 0.13)], startPoint: .top, endPoint: .bottom)
                .overlay(RadialGradient(colors: [Theme.accent.opacity(0.35), .clear], center: .topLeading, startRadius: 0, endRadius: 900))
        )
    }

    /// Renders the card to an image for sharing
    @MainActor
    static func render(image: CGImage, prompt: String, styleID: String?) -> Image? {
        let style = styleID.map(PromptStyle.with(id:))
        let card = ShareCardView(
            image: image,
            prompt: prompt,
            styleTitle: (style == nil || style == PromptStyle.none) ? nil : style?.title
        )
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1
        guard let rendered = renderer.cgImage else { return nil }
        return Image(decorative: rendered, scale: 1)
    }
}

/// A Share button for the card version of a picture. The card is rendered once, when first needed.
struct ShareCardButton: View {
    let image: CGImage
    let prompt: String
    let styleID: String?
    let id: AnyHashable

    @State private var card: Image?

    var body: some View {
        Group {
            if let card {
                ShareLink(item: card, preview: SharePreview(Text("Share card"), image: card)) {
                    Label("Share card", systemImage: "rectangle.portrait.on.rectangle.portrait")
                }
            } else {
                Label("Share card", systemImage: "rectangle.portrait.on.rectangle.portrait")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: id) {
            card = nil
            // Let the screen settle first; rendering a 1080 px card takes a moment
            try? await Task.sleep(for: .milliseconds(150))
            card = ShareCardView.render(image: image, prompt: prompt, styleID: styleID)
        }
    }
}
