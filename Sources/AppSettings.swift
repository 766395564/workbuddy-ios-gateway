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

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let theme = "themeMode"
        static let keepAlive = "keepAliveEnabled"
        static let port = "serverPort"
        static let logLimit = "logLimit"
        static let autoStart = "autoStart"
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
    }

    func save() {
        defaults.set(themeMode.rawValue, forKey: Keys.theme)
        defaults.set(keepAliveEnabled, forKey: Keys.keepAlive)
        defaults.set(autoStart, forKey: Keys.autoStart)
        defaults.set(Int(port), forKey: Keys.port)
        defaults.set(logLimit, forKey: Keys.logLimit)
    }
}
