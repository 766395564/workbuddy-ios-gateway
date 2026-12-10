import Foundation
import Combine

// MARK: - model

/// One upstream account.
///
/// An "account" here is one WorkBuddy identity: a bearer token pair plus the
/// host it belongs to. The pool exists so somebody holding several accounts can
/// switch which one the local gateway forwards with, instead of re-pasting
/// tokens every time.
///
/// Scope: this stores credentials the user already owns and picks between them.
/// It does not mint identities, rotate device fingerprints, or make one account
/// look like several devices — see the handover document, section 4.
struct GatewayAccount: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var label: String = ""
    var baseURL: String = "https://www.workbuddy.cn"
    var accessToken: String = ""
    var deviceToken: String = ""
    var userId: String = ""
    var enabled: Bool = true
    var createdAt: Date = Date()
    var lastChecked: Date? = nil
    var lastStatus: String = ""

    /// What the list shows. Falls back through label → userId → masked token so
    /// an account added with only a token pasted still reads as something.
    var displayName: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let uid = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !uid.isEmpty { return "账号 \(uid)" }
        if !accessToken.isEmpty { return "令牌 \(UpstreamConfig.mask(accessToken))" }
        return "未命名账号"
    }

    /// Both halves of the credential pair are present. The upstream rejects a
    /// request with only the bearer, so this is what "ready" means here.
    var isComplete: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !deviceToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hostLabel: String {
        guard let url = URL(string: normalizedBaseURL) else { return baseURL }
        return url.host ?? baseURL
    }

    var normalizedBaseURL: String {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        return s
    }
}

// MARK: - store

/// Multi-account pool, persisted as JSON in UserDefaults.
///
/// Same persistence discipline as `AppSettings` and `UpstreamConfig`: an
/// explicit `save()` after every mutation, because `@Published` observers do not
/// fire during `init` and a pool that silently fails to persist is worse than no
/// pool at all.
final class AccountStore: ObservableObject {

    @Published private(set) var accounts: [GatewayAccount] = []

    /// Which account the gateway currently forwards with.
    @Published var activeID: UUID?

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let list = "accounts.list"
        static let active = "accounts.activeID"
    }

    init() {
        load()
    }

    // MARK: - reads

    var active: GatewayAccount? {
        guard let id = activeID else { return nil }
        return accounts.first { $0.id == id }
    }

    var enabledAccounts: [GatewayAccount] {
        accounts.filter { $0.enabled }
    }

    var enabledCount: Int {
        accounts.filter { $0.enabled }.count
    }

    var summary: String {
        if accounts.isEmpty { return "还没有账号" }
        if let a = active { return "当前 \(a.displayName)" }
        return "\(accounts.count) 个账号 · 未选中"
    }

    func account(id: UUID) -> GatewayAccount? {
        accounts.first { $0.id == id }
    }

    // MARK: - mutations

    @discardableResult
    func add(_ account: GatewayAccount) -> UUID {
        var a = account
        if a.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            a.label = "账号 \(accounts.count + 1)"
        }
        accounts.append(a)
        // First account in becomes the active one; later additions must not
        // silently steal the selection.
        if activeID == nil { activeID = a.id }
        save()
        return a.id
    }

    func update(_ account: GatewayAccount) {
        guard let i = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[i] = account
        save()
    }

    func remove(id: UUID) {
        accounts.removeAll { $0.id == id }
        if activeID == id {
            activeID = accounts.first(where: { $0.enabled })?.id
        }
        save()
    }

    func setEnabled(_ on: Bool, id: UUID) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[i].enabled = on
        if !on && activeID == id {
            activeID = accounts.first(where: { $0.enabled })?.id
        }
        if on && activeID == nil {
            activeID = id
        }
        save()
    }

    func setActive(_ id: UUID?) {
        if let id = id, let a = account(id: id), !a.enabled { return }
        activeID = id
        save()
    }

    func markChecked(id: UUID, status: String) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[i].lastChecked = Date()
        accounts[i].lastStatus = status
        save()
    }

    // MARK: - bridge to the gateway

    /// Copy the active account into the live upstream config.
    ///
    /// The upstream page still edits the same fields directly, so this is a
    /// one-way push: pool → config. Pulling config back into the pool would
    /// overwrite whichever account is selected with whatever was last typed.
    func applyActive(to cfg: UpstreamConfig) {
        guard let a = active else { return }
        cfg.baseURL = a.normalizedBaseURL
        cfg.accessToken = a.accessToken
        cfg.deviceToken = a.deviceToken
        cfg.userId = a.userId
        cfg.save()
    }

    // MARK: - persistence

    private func load() {
        if let data = defaults.data(forKey: Keys.list),
           let decoded = try? JSONDecoder().decode([GatewayAccount].self, from: data) {
            accounts = decoded
        }
        if let s = defaults.string(forKey: Keys.active), let id = UUID(uuidString: s) {
            activeID = id
        }
        // Repair a selection that points at a removed or disabled account.
        if let id = activeID, account(id: id)?.enabled != true {
            activeID = accounts.first(where: { $0.enabled })?.id
        }
        if activeID == nil {
            activeID = accounts.first(where: { $0.enabled })?.id
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(accounts) {
            defaults.set(data, forKey: Keys.list)
        }
        defaults.set(activeID?.uuidString ?? "", forKey: Keys.active)
    }
}
