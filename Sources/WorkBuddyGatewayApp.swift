import SwiftUI

@main
struct WorkBuddyGatewayApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var engine: GatewayEngine
    @StateObject private var keepAlive = KeepAliveAudio()

    init() {
        let s = AppSettings()
        _settings = StateObject(wrappedValue: s)
        _engine = StateObject(wrappedValue: GatewayEngine(port: s.port, logLimit: s.logLimit))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(keepAlive: keepAlive)
                .environmentObject(settings)
                .environmentObject(engine)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
    }
}
