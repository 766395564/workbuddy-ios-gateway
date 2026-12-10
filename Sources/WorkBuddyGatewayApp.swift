import SwiftUI

@main
struct WorkBuddyGatewayApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var upstreamConfig: UpstreamConfig
    @StateObject private var engine: GatewayEngine
    @StateObject private var keepAlive = KeepAliveAudio()

    init() {
        let s = AppSettings()
        let u = UpstreamConfig()
        _settings = StateObject(wrappedValue: s)
        _upstreamConfig = StateObject(wrappedValue: u)
        _engine = StateObject(wrappedValue: GatewayEngine(
            port: s.port,
            logLimit: s.logLimit,
            upstreamConfig: u
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(keepAlive: keepAlive)
                .environmentObject(settings)
                .environmentObject(upstreamConfig)
                .environmentObject(engine)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
    }
}
