import SwiftUI

@main
struct IPadAppApp: App {
    init() { Telemetry.start() }
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
