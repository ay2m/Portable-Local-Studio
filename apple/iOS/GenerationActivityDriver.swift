import SwiftUI
import ActivityKit
import WidgetKit
import UIKit

/// Mirrors the generation in a Live Activity, keeps working briefly in the background,
/// and hands each finished picture to the Home Screen widget
@MainActor
final class GenerationActivityDriver {
    private var activity: Activity<GenerationActivityAttributes>?
    private var lastState: GenerationActivityAttributes.ContentState?
    private var lastUpdate = Date.distantPast
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    /// Called whenever the session or generator changes
    func sync(session: CreateSession, generator: ImageGenerator) {
        guard session.isRunning else { return }
        let state = contentState(session: session, generator: generator, stage: nil)
        if activity == nil {
            start(session: session, generator: generator, state: state)
        } else {
            update(state)
        }
    }

    func runStarted(session: CreateSession, generator: ImageGenerator) {
        beginBackgroundTime()
        sync(session: session, generator: generator)
    }

    func runEnded(session: CreateSession, generator: ImageGenerator) {
        endBackgroundTime()
        guard let activity else { return }
        let finished = !session.results.isEmpty
        var state = contentState(session: session, generator: generator, stage: finished ? .finished : .stopped)
        state.step = state.totalSteps
        state.imageIndex = max(session.results.count, 1)
        state.imageCount = max(session.results.count, 1)
        state.expectedEnd = nil
        let content = ActivityContent(state: state, staleDate: nil)
        // A finished run stays a while so it can be seen; a stopped one goes away
        let policy: ActivityUIDismissalPolicy = finished ? .after(.now.addingTimeInterval(15 * 60)) : .immediate
        self.activity = nil
        lastState = nil
        Task { await activity.end(content, dismissalPolicy: policy) }
    }

    /// Hands the newest picture to the Latest Creation widget
    func publishLatest(from session: CreateSession) {
        guard let result = session.results.last else { return }
        let image = result.image
        let prompt = result.request.userPrompt ?? result.request.prompt
        let styleID = result.request.styleID
        Task.detached(priority: .utility) {
            WidgetSharedStore.saveLatest(image: image, prompt: prompt, styleID: styleID)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharedStore.latestKind)
        }
    }

    // MARK: Live Activity

    private func start(session: CreateSession, generator: ImageGenerator, state: GenerationActivityAttributes.ContentState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = GenerationActivityAttributes(
            prompt: String(session.trimmedPrompt.prefix(120)),
            modelName: generator.loadedModel?.name ?? ""
        )
        do {
            activity = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
            lastState = state
            lastUpdate = .now
        } catch {
            // Live Activities are a nice extra; generation carries on without one
            activity = nil
        }
    }

    private func update(_ state: GenerationActivityAttributes.ContentState) {
        guard let activity, state != lastState else { return }
        // Send stage changes right away, step changes at most about once a second
        let stageChanged = state.stage != lastState?.stage || state.imageIndex != lastState?.imageIndex
        guard stageChanged || Date.now.timeIntervalSince(lastUpdate) >= 1 else { return }
        lastState = state
        lastUpdate = .now
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    private func contentState(session: CreateSession, generator: ImageGenerator,
                              stage: GenerationActivityAttributes.ContentState.Stage?) -> GenerationActivityAttributes.ContentState {
        var step = 0, total = session.steps
        var current = stage ?? .loading
        if case .generating(let s, let t) = generator.phase {
            step = s
            total = t
            if stage == nil { current = .generating }
        }
        let left = generator.estimatedSecondsLeft
        return .init(
            stage: current,
            step: step,
            totalSteps: max(total, 1),
            imageIndex: max(session.batchPosition, 1),
            imageCount: max(session.batchCount, 1),
            // Rounded so tiny estimate changes don't count as a new state
            expectedEnd: left.map { Date.now.addingTimeInterval($0.rounded()) }
        )
    }

    // MARK: Background time

    /// Asks for a little extra time if the app is sent to the background mid-run
    private func beginBackgroundTime() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Generate") { [weak self] in
            self?.endBackgroundTime()
        }
    }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

/// Connects the driver to the session's state changes
struct GenerationActivityModifier: ViewModifier {
    let environment: AppEnvironment
    @State private var driver = GenerationActivityDriver()

    func body(content: Content) -> some View {
        let session = environment.session
        let generator = environment.generator
        content
            .onChange(of: session.isRunning) { _, running in
                if running {
                    driver.runStarted(session: session, generator: generator)
                } else {
                    driver.runEnded(session: session, generator: generator)
                }
            }
            .onChange(of: generator.phase) { driver.sync(session: session, generator: generator) }
            .onChange(of: session.batchPosition) { driver.sync(session: session, generator: generator) }
            .onChange(of: session.results.count) { _, count in
                if count > 0 { driver.publishLatest(from: session) }
            }
    }
}
