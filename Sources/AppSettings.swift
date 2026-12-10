import Foundation
import SwiftUI
import Combine

/// User-facing preferences, persisted in UserDefaults.
///
/// Persistence is explicit (`save()`), not via property observers: observers on
/// `@Published` properties do not fire reliably during `init`, which made the
/// keep-alive switch come up in the wrong position on a fresh install.
final class AppSettings: ObservableObject {

    enum ThemeMode: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "跟随系统"
            case .light:  return "浅色"
            case .dark:   return "深色"
            }
        }
        var symbol: String {
            switch self {
            case .system: return "circle.lefthalf.filled"
            case .light:  return "sun.max"
            case .dark:   return "moon"
            }
        }
        /// nil means "let the system decide".
        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .light:  return .light
            case .dark:   return .dark
            }
        }
    }

    @Published var themeMode: ThemeMode = .system
    @Published var keepAliveEnabled: Bool = true
    @Published var port: UInt16 = 8787
    @Published var logLimit: Int = 200
    /// Start the listener on launch instead of waiting for the 启动 button.
    @Published var autoStart: Bool = true

    /// Key clients present to this gateway (not the upstream token — see 号池).
    @Published var gatewayKey: String = ""
    /// When false, any Authorization value is accepted, which is what makes
    /// "paste the base URL and go" work.
    @Published var requireKey: Bool = false

    /// Free-text label for the local gateway key, shown on the 密钥 screen so a
    /// user with several clients can tell which key was handed to which device.
    @Published var keyNote: String = ""

    /// 网关总开关。
    ///
    /// 关掉 = 停止监听 + 停止后台保活 + 不再发起任何上游请求。
    ///
    /// 它存在的理由不是省一次点击，而是给出一个**确定的停止状态**。现在停止
    /// 服务分散在三处（概览的启停按钮、自动启动开关、保活开关），任何一处没
    /// 关干净都会留下"以为停了其实还在跑"的错觉——后台常驻的 App 尤其如此。
    @Published var gatewayEnabled: Bool = true

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let theme = "themeMode"
        static let keepAlive = "keepAliveEnabled"
        static let port = "serverPort"
        static let logLimit = "logLimit"
        static let autoStart = "autoStart"
        static let gatewayKey = "gateway.key"
        static let requireKey = "gateway.requireKey"
        static let gatewayEnabled = "gateway.enabled"
        static let keyNote = "gateway.keyNote"
    }

    init() {
        if let raw = defaults.string(forKey: Keys.theme),
           let mode = ThemeMode(rawValue: raw) {
            themeMode = mode
        }
        if defaults.object(forKey: Keys.keepAlive) != nil {
            keepAliveEnabled = defaults.bool(forKey: Keys.keepAlive)
        }
        if defaults.object(forKey: Keys.autoStart) != nil {
            autoStart = defaults.bool(forKey: Keys.autoStart)
        }
        let p = defaults.integer(forKey: Keys.port)
        if p >= 1024 && p <= 65535 { port = UInt16(p) }
        let l = defaults.integer(forKey: Keys.logLimit)
        if l > 0 { logLimit = max(20, min(5000, l)) }

        if let k = defaults.string(forKey: Keys.gatewayKey), !k.isEmpty {
            gatewayKey = k
        } else {
            // First launch: mint one so the 密钥 screen is never blank.
            gatewayKey = AppSettings.makeKey()
            defaults.set(gatewayKey, forKey: Keys.gatewayKey)
        }
        if defaults.object(forKey: Keys.requireKey) != nil {
            requireKey = defaults.bool(forKey: Keys.requireKey)
        }
        if defaults.object(forKey: Keys.gatewayEnabled) != nil {
            gatewayEnabled = defaults.bool(forKey: Keys.gatewayEnabled)
        }
        keyNote = defaults.string(forKey: Keys.keyNote) ?? ""
    }

    func save() {
        defaults.set(themeMode.rawValue, forKey: Keys.theme)
        defaults.set(keepAliveEnabled, forKey: Keys.keepAlive)
        defaults.set(autoStart, forKey: Keys.autoStart)
        defaults.set(Int(port), forKey: Keys.port)
        defaults.set(logLimit, forKey: Keys.logLimit)
        defaults.set(gatewayKey, forKey: Keys.gatewayKey)
        defaults.set(requireKey, forKey: Keys.requireKey)
        defaults.set(gatewayEnabled, forKey: Keys.gatewayEnabled)
        defaults.set(keyNote, forKey: Keys.keyNote)
    }

    static func makeKey() -> String {
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        return "sk-wb-" + String(raw.prefix(28))
    }
}
