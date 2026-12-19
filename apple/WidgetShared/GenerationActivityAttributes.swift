import Foundation
#if os(iOS)
import ActivityKit

/// The Live Activity shown on the Lock Screen and in the Dynamic Island while pictures are being made.
/// Shared by the app (which starts and updates it) and the widget extension (which draws it).
struct GenerationActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Stage: String, Codable, Hashable {
            case loading, generating, finished, stopped
        }

        var stage: Stage
        var step: Int
        var totalSteps: Int
        /// 1-based position in the batch
        var imageIndex: Int
        var imageCount: Int
        /// When the current picture is expected to be ready (for a live countdown)
        var expectedEnd: Date?

        var progress: Double {
            guard totalSteps > 0 else { return 0 }
            return min(Double(step) / Double(totalSteps), 1)
        }
    }

    /// The description, shortened, so the activity says what it is making
    var prompt: String
    var modelName: String
}
#endif
