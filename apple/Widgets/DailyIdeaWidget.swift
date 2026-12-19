import WidgetKit
import SwiftUI

/// Today's idea on the Home Screen or Lock Screen. Tapping it opens Create with the idea filled in.
struct DailyIdeaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSharedStore.dailyKind, provider: DailyProvider()) { entry in
            DailyIdeaView(entry: entry)
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [WidgetTheme.ink, Color(red: 0.2, green: 0.12, blue: 0.1)], startPoint: .top, endPoint: .bottom)
                }
        }
        .configurationDisplayName("Today's Idea")
        .description("A new picture idea every day.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct DailyEntry: TimelineEntry {
    let date: Date
    let idea: String
}

struct DailyProvider: TimelineProvider {
    func placeholder(in context: Context) -> DailyEntry { DailyEntry(date: .now, idea: DailyIdeas.idea()) }

    func getSnapshot(in context: Context, completion: @escaping (DailyEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyEntry>) -> Void) {
        // Today and tomorrow, then ask again after midnight
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let entries = [DailyEntry(date: .now, idea: DailyIdeas.idea(for: .now)),
                       DailyEntry(date: tomorrow, idea: DailyIdeas.idea(for: tomorrow))]
        let refresh = calendar.date(byAdding: .day, value: 1, to: tomorrow) ?? tomorrow
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

struct DailyIdeaView: View {
    let entry: DailyEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .accessoryRectangular {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Today's idea", systemImage: "sun.max.fill")
                        .font(.caption2.weight(.semibold))
                    Text(verbatim: entry.idea)
                        .font(.caption)
                        .lineLimit(2)
                        .environment(\.layoutDirection, .leftToRight)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Today's idea", systemImage: "sun.max.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WidgetTheme.accent)
                    Text(verbatim: entry.idea)
                        .font(family == .systemSmall ? .footnote.weight(.medium) : .callout.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(family == .systemSmall ? 5 : 3)
                        .environment(\.layoutDirection, .leftToRight)
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                        Text("Create it")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(WidgetTheme.gradient, in: Capsule())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .widgetURL(DeepLink.daily.url)
    }
}
