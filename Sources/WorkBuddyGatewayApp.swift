import SwiftUI

@main
struct WorkBuddyGatewayApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var upstreamConfig: UpstreamConfig
    @StateObject private var accountStore: AccountStore
    @StateObject private var promptConfig: PromptInjectConfig
    @StateObject private var sanitizer: RequestSanitizer
    @StateObject private var identity: IdentityProfile
    @StateObject private var engine: GatewayEngine
    @StateObject private var keepAlive = KeepAliveAudio()

    init() {
        let s = AppSettings()
        let u = UpstreamConfig()
        let a = AccountStore()
        let p = PromptInjectConfig()
        let san = RequestSanitizer()
        let idp = IdentityProfile()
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
        e.promptInject = p
        e.sanitizer = san
        e.identityProfile = idp

        _settings = StateObject(wrappedValue: s)
        _upstreamConfig = StateObject(wrappedValue: u)
        _accountStore = StateObject(wrappedValue: a)
        _promptConfig = StateObject(wrappedValue: p)
        _sanitizer = StateObject(wrappedValue: san)
        _identity = StateObject(wrappedValue: idp)
        _engine = StateObject(wrappedValue: e)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(keepAlive: keepAlive)
                .environmentObject(settings)
                .environmentObject(upstreamConfig)
                .environmentObject(accountStore)
                .environmentObject(promptConfig)
                .environmentObject(sanitizer)
                .environmentObject(identity)
                .environmentObject(engine)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
    }
}
