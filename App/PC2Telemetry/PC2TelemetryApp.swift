import SwiftData
import SwiftUI

@main
struct PC2TelemetryApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                LiveView()
                    .tabItem {
                        Label("实时", systemImage: "gauge.with.dots.needle.33percent")
                    }
                HistoryView()
                    .tabItem {
                        Label("历史", systemImage: "list.bullet")
                    }
            }
        }
        .modelContainer(for: [SessionRecord.self, LapRecord.self])
    }
}
