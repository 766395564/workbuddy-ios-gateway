import Foundation
import SwiftUI
import Combine

/// User-facing preferences, persisted in UserDefaults.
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
        /// nil means "let the system decide".
        var colorScheme: ColorScheme? {
            switch self {
            case .system: return nil
            case .light:  return .light
            case .dark:   return .dark
            }
        }
    }

    @Published var themeMode: ThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: Keys.theme) }
    }

    @Published var keepAliveEnabled: Bool {
        didSet { defaults.set(keepAliveEnabled, forKey: Keys.keepAlive) }
    }

    @Published var port: UInt16 {
        didSet { defaults.set(Int(port), forKey: Keys.port) }
    }

    @Published var logLimit: Int {
        didSet { defaults.set(logLimit, forKey: Keys.logLimit) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let theme = "themeMode"
        static let keepAlive = "keepAliveEnabled"
        static let port = "serverPort"
        static let logLimit = "logLimit"
    }

    init() {
        let themeRaw = defaults.string(forKey: Keys.theme) ?? ThemeMode.system.rawValue
        themeMode = ThemeMode(rawValue: themeRaw) ?? .system

        if defaults.object(forKey: Keys.keepAlive) == nil {
            keepAliveEnabled = true           // audio keep-alive on by default
        } else {
            keepAliveEnabled = defaults.bool(forKey: Keys.keepAlive)
        }

        let savedPort = defaults.integer(forKey: Keys.port)
        port = (savedPort >= 1024 && savedPort <= 65535) ? UInt16(savedPort) : 8787

        let savedLimit = defaults.integer(forKey: Keys.logLimit)
        logLimit = savedLimit > 0 ? savedLimit : 200
    }
}
