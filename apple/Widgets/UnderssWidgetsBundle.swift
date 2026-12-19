import WidgetKit
import SwiftUI

@main
struct UnderssWidgetsBundle: WidgetBundle {
    var body: some Widget {
        LatestCreationWidget()
        DailyIdeaWidget()
        GenerationLiveActivity()
    }
}

/// The brand orange from the app icon
enum WidgetTheme {
    static let accent = Color(red: 1.0, green: 0.42, blue: 0.235)
    static let accentDeep = Color(red: 0.86, green: 0.30, blue: 0.16)
    static let ink = Color(red: 0.12, green: 0.12, blue: 0.15)

    static var gradient: LinearGradient {
        LinearGradient(colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
