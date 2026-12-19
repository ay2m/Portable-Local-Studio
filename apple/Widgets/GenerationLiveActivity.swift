import ActivityKit
import WidgetKit
import SwiftUI

/// Progress of the pictures being made, on the Lock Screen and in the Dynamic Island
struct GenerationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GenerationActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(WidgetTheme.ink)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(DeepLink.create.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text(verbatim: "Underss")
                    } icon: {
                        Image(systemName: "sparkles")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(WidgetTheme.accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StatusText(state: context.state)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: context.attributes.prompt)
                            .font(.footnote)
                            .lineLimit(1)
                            .environment(\.layoutDirection, .leftToRight)
                        ProgressView(value: context.state.progress)
                            .tint(WidgetTheme.accent)
                    }
                }
            } compactLeading: {
                Image(systemName: "sparkles").foregroundStyle(WidgetTheme.accent)
            } compactTrailing: {
                CompactProgress(state: context.state)
            } minimal: {
                CompactProgress(state: context.state)
            }
            .widgetURL(DeepLink.create.url)
            .keylineTint(WidgetTheme.accent)
        }
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<GenerationActivityAttributes>

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: context.state.progress)
                    .stroke(WidgetTheme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: context.state.stage == .finished ? "checkmark" : "sparkles")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 4) {
                StatusText(state: context.state)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(verbatim: context.attributes.prompt)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
                if context.state.imageCount > 1 {
                    Text("Image \(context.state.imageIndex) of \(context.state.imageCount)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            if context.state.stage == .generating, let end = context.state.expectedEnd, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(16)
    }
}

private struct StatusText: View {
    let state: GenerationActivityAttributes.ContentState

    var body: some View {
        switch state.stage {
        case .loading: Text("Loading the model…")
        case .generating: Text("Step \(state.step) of \(state.totalSteps)")
        case .finished: Text(state.imageCount > 1 ? "Your pictures are ready" : "Your picture is ready")
        case .stopped: Text("Stopped")
        }
    }
}

private struct CompactProgress: View {
    let state: GenerationActivityAttributes.ContentState

    var body: some View {
        if state.stage == .finished {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            ProgressView(value: state.progress)
                .progressViewStyle(.circular)
                .tint(WidgetTheme.accent)
        }
    }
}
