import SwiftUI

@main
struct EkiKokoApp: App {
    @StateObject private var tripManager = TripManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tripManager)
        }
    }
}
