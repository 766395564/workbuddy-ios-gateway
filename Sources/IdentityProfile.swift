import Foundation
import Combine

/// Outbound request identity.
///
/// The upstream decides who is calling from the header shape, not only from the
/// bearer token. `headers.go` in the desktop gateway reconstructs the official
/// built-in CLI's shape from a dumped installation:
///
///     User-Agent: WorkBuddy/5.12.3 WorkBuddy/5.12.3 CLI/2.181.0
///     X-Product: SaaS
///     X-Stainless-Package-Version: 6.25.0
///     X-Stainless-Timeout: 1200
///     X-Stainless-Retry-Count: 0
///     X-Stainless-Runtime: node
///     X-Stainless-Runtime-Version: v22.21.1
///
/// Without that shape a bare `Authorization: Bearer` gets 401 even with a valid
/// token — that was measured, not assumed.
///
/// What this cannot do: the TLS ClientHello. iOS routes `URLSession` through
/// Apple's own TLS stack and `Network.framework` exposes only version and
/// ciphersuite knobs, so the JA3 fingerprint is fixed by the OS. The desktop
/// gateway's `tlsmimic.go` (uTLS, hand-rolled BoringSSL fingerprint) has no iOS
/// equivalent at the app layer.
final class IdentityProfile: ObservableObject {

    /// Which client shape to present.
    enum Tier: String, CaseIterable, Identifiable {
        /// Only the minimum the API needs. Useful for checking whether an
        /// endpoint even cares about identity.
        case minimal
        /// Official built-in CLI — what chat and model-list requests look like.
        case cli
        /// Desktop background service — same framework, different UA segment
        /// order. Used by the panel for points/check-in/report traffic.
        case daemon

        var id: String { rawValue }

        var label: String {
            switch self {
            case .minimal: return "最小"
            case .cli:     return "内置 CLI"
            case .daemon:  return "桌面端"
            }
        }

        var detail: String {
            switch self {
            case .minimal: return "只带鉴权与设备令牌，可能被上游拒绝"
            case .cli:     return "对话、模型目录的官方形态"
            case .daemon:  return "桌面端后台服务的形态，UA 段序不同"
            }
        }
    }

    // MARK: - constants dumped from the official build

    static let clientVersion = "5.12.3"
    static let cliVersion = "2.181.0"
    static let productType = "SaaS"
    static let stainlessPackage = "6.25.0"
    static let stainlessTimeout = "1200"
    static let stainlessRetry = "0"
    static let nodeRuntime = "v22.21.1"

    static var cliUserAgent: String {
        "WorkBuddy/\(clientVersion) WorkBuddy/\(clientVersion) CLI/\(cliVersion)"
    }

    static var daemonUserAgent: String {
        "WorkBuddy/\(clientVersion) WorkBuddy/\(clientVersion) CLI/\(cliVersion)"
    }

    // MARK: - state

    @Published var tier: Tier = .cli
    /// Overrides the UA entirely when non-empty; mirrors `config user_agent`.
    @Published var customUA: String = ""
    /// The `X-Stainless-*` block. On because the CLI always sends it.
    @Published var stainlessHeaders: Bool = true
    /// `X-Forwarded-For` / `X-Real-IP` / `X-Client-IP` trio. Off by default:
    /// inventing addresses we do not have is worse than omitting them.
    @Published var forwardHeaders: Bool = false

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let tier = "identity.tier"
        static let customUA = "identity.ua"
        static let stainless = "identity.stainless"
        static let forward = "identity.forward"
    }

    init() {
        if let raw = defaults.string(forKey: Keys.tier), let t = Tier(rawValue: raw) {
            tier = t
        }
        customUA = defaults.string(forKey: Keys.customUA) ?? ""
        if defaults.object(forKey: Keys.stainless) != nil {
            stainlessHeaders = defaults.bool(forKey: Keys.stainless)
        }
        if defaults.object(forKey: Keys.forward) != nil {
            forwardHeaders = defaults.bool(forKey: Keys.forward)
        }
    }

    func save() {
        defaults.set(tier.rawValue, forKey: Keys.tier)
        defaults.set(customUA, forKey: Keys.customUA)
        defaults.set(stainlessHeaders, forKey: Keys.stainless)
        defaults.set(forwardHeaders, forKey: Keys.forward)
    }

    var effectiveUserAgent: String {
        let custom = customUA.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return custom }
        switch tier {
        case .minimal: return "WorkBuddyGateway/1.0 (iOS)"
        case .cli:     return IdentityProfile.cliUserAgent
        case .daemon:  return IdentityProfile.daemonUserAgent
        }
    }

    var summary: String {
        var parts = [tier.label]
        if stainlessHeaders { parts.append("Stainless") }
        if forwardHeaders { parts.append("XFF") }
        if !customUA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append("自定义 UA") }
        return parts.joined(separator: " · ")
    }

    /// Header block contributed by this profile. Merged over the base set, so a
    /// key present here wins.
    func headerBlock() -> [String: String] {
        var h: [String: String] = [
            "User-Agent": effectiveUserAgent
        ]

        guard tier != .minimal else { return h }

        h["X-Product"] = IdentityProfile.productType

        if stainlessHeaders {
            h["X-Stainless-Package-Version"] = IdentityProfile.stainlessPackage
            h["X-Stainless-Timeout"] = IdentityProfile.stainlessTimeout
            h["X-Stainless-Retry-Count"] = IdentityProfile.stainlessRetry
            h["X-Stainless-Runtime"] = "node"
            h["X-Stainless-Runtime-Version"] = IdentityProfile.nodeRuntime
            h["X-Stainless-Lang"] = "js"
            h["X-Stainless-Arch"] = "arm64"
            h["X-Stainless-OS"] = "Darwin"
        }

        if forwardHeaders {
            // Only meaningful behind a proxy we control; kept behind a switch
            // rather than sent unconditionally with a made-up address.
            h["X-Forwarded-For"] = "127.0.0.1"
            h["X-Real-IP"] = "127.0.0.1"
            h["X-Client-IP"] = "127.0.0.1"
        }

        return h
    }

    /// Headers this profile deliberately does NOT set, for the UI to explain.
    static let unsupported = [
        ("TLS ClientHello / JA3", "iOS 由系统 TLS 栈决定，App 层无接口"),
        ("Cosy-MachineCode", "需要桌面端机器码，iOS 无来源"),
        ("X-Client-Platform: desktop", "与真实运行环境不符，上游可交叉校验")
    ]
}
