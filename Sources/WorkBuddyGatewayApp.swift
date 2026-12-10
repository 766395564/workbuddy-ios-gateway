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
        let e = GatewayEngine(
            port: s.port,
            logLimit: s.logLimit,
            upstreamConfig: u
        )
        // Seed the engine's key gate from the persisted settings before the
        // listener ever starts, so the first request already sees the right
        // policy.
        e.gatewayKey = s.gatewayKey
        e.requireKey = s.requireKey

        _settings = StateObject(wrappedValue: s)
        _upstreamConfig = StateObject(wrappedValue: u)
        _accountStore = StateObject(wrappedValue: a)
        _engine = StateObject(wrappedValue: e)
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
