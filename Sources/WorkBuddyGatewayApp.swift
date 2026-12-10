import SwiftUI

@main
struct WorkBuddyGatewayApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var upstreamConfig: UpstreamConfig
    @StateObject private var accountStore: AccountStore
    @StateObject private var engine: GatewayEngine
    @StateObject private var keepAlive = KeepAliveAudio()

    init() {
        let s = AppSettings()
        let u = UpstreamConfig()
        let a = AccountStore()
        _settings = StateObject(wrappedValue: s)
        _upstreamConfig = StateObject(wrappedValue: u)
        _accountStore = StateObject(wrappedValue: a)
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
                .environmentObject(accountStore)
                .environmentObject(engine)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
    }
}
