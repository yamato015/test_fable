import SwiftData
import SwiftUI

@main
struct EkiKokoApp: App {
    private let container: ModelContainer
    @StateObject private var tripManager = TripManager.shared

    init() {
        do {
            container = try ModelContainer(for: SavedRoute.self, TripRecord.self)
        } catch {
            // 保存領域が開けない場合も、乗車中の案内だけは使えるようにする
            container = try! ModelContainer(
                for: SavedRoute.self, TripRecord.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
        }
        TripManager.shared.context = container.mainContext
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tripManager)
        }
        .modelContainer(container)
    }
}
