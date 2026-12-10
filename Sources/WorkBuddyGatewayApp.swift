import SwiftUI

@main
struct WorkBuddyGatewayApp: App {
    @StateObject private var engine = GatewayEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .onAppear { engine.start() }
        }
    }
}
