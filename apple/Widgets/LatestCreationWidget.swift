import WidgetKit
import SwiftUI

/// The last picture made in the app, on the Home Screen
struct LatestCreationWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSharedStore.latestKind, provider: LatestProvider()) { entry in
            LatestCreationView(entry: entry)
                .containerBackground(for: .widget) { WidgetTheme.ink }
        }
        .configurationDisplayName("Latest Creation")
        .description("Your newest picture, right on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct LatestEntry: TimelineEntry {
    let date: Date
    let image: CGImage?
    let prompt: String?
    let createdAt: Date?
}

struct LatestProvider: TimelineProvider {
    func placeholder(in context: Context) -> LatestEntry {
        LatestEntry(date: .now, image: nil, prompt: DailyIdeas.idea(), createdAt: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (LatestEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LatestEntry>) -> Void) {
        // The app reloads this widget whenever it saves a new picture
        completion(Timeline(entries: [entry()], policy: .never))
    }

    private func entry() -> LatestEntry {
        let latest = WidgetSharedStore.loadLatest()
        return LatestEntry(date: .now, image: latest?.image, prompt: latest?.info.prompt, createdAt: latest?.info.date)
    }
}

struct LatestCreationView: View {
    let entry: LatestEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let image = entry.image {
                switch family {
                case .systemMedium:
                    HStack(spacing: 0) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                        details.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                default:
                    ZStack(alignment: .bottomLeading) {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                        if family == .systemLarge {
                            details.padding(16)
                        } else {
                            brand.padding(10)
                        }
                    }
                }
            } else {
                empty
            }
        }
        .widgetURL(entry.image == nil ? DeepLink.create.url : DeepLink.gallery.url)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            if let prompt = entry.prompt {
                Text(verbatim: prompt)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(family == .systemLarge ? 3 : 5)
                    .environment(\.layoutDirection, .leftToRight)
            }
            if let date = entry.createdAt {
                Text(date, style: .relative)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }
            brand
        }
    }

    private var brand: some View {
        HStack(spacing: 5) {
            Image(systemName: "sparkles")
            Text(verbatim: "Underss")
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(WidgetTheme.gradient, in: Capsule())
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(WidgetTheme.gradient, in: Circle())
            Text("Create your first picture")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}
