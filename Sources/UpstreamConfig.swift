import Foundation
import Combine

/// Upstream credentials and endpoint settings.
///
/// Kept separate from `AppSettings` on purpose: these values are secrets, and
/// keeping them in their own store makes it obvious what must never be
/// committed to the repository.
///
/// Everything here is optional until the user pastes a token — the app stays
/// useful (local listener, self-test, dashboard) without any upstream wiring.
final class UpstreamConfig: ObservableObject {

    // MARK: - endpoint

    /// Which upstream host to talk to. Trae / WorkBuddy expose the same remote
    /// API surface on several hostnames; the field stays editable so a change
    /// on their side does not need a rebuild.
    @Published var baseURL: String = "https://www.workbuddy.cn"

    // MARK: - credentials

    /// `Authorization: Bearer <accessToken>`
    @Published var accessToken: String = ""

    /// `X-Device-Token` — the header whose absence produced the 401 in testing.
    @Published var deviceToken: String = ""

    /// `X-User-Id`. Cosmetic for routing but part of the expected header set.
    @Published var userId: String = ""

    // MARK: - client identity (descriptive headers only)

    @Published var clientProduct: String = "WorkBuddy"
    @Published var clientVersion: String = "5.12.3"
    @Published var clientPlatform: String = "macos"
    @Published var ideName: String = "WorkBuddy"
    @Published var ideType: String = "WorkBuddy"
    @Published var ideVersion: String = "5.12.3"

    // MARK: - model mapping

    /// Client-facing model id → upstream `model_name`.
    /// Empty value means "pass the client id through unchanged".
    @Published var modelMap: [String: String] = [
        "hy4flash-free":        "",
        "fast-model":           "",
        "deepseek-v4.1-flash":  "",
        "glm-5.2":              ""
    ]

    /// Fallback upstream model when the client asks for something unknown.
    @Published var defaultModel: String = ""

    /// Reasoning effort sent upstream. Empty = omit the field.
    ///
    /// The official CLI sends `reasoning_effort` only for models that accept it,
    /// and the upstream rejects unknown values per model (a `low` on a
    /// high-only model returns 400). Empty is therefore the safe default.
    @Published var reasoningEffort: String = ""

    /// Allow the upstream to use this conversation for model training.
    ///
    /// Drives `X-Private-Data`: false (default) sends `true`, which means "do not
    /// train on this", matching the official desktop default. Turning it on sends
    /// `false` — only meaningful for personal accounts; enterprise accounts stay
    /// opted out upstream regardless.
    @Published var allowModelTraining: Bool = false

    /// Timeout for a normal upstream call.
    @Published var requestTimeout: Double = 120

    /// Timeout for one streaming chat turn.
    @Published var streamTimeout: Double = 300

    /// Model ids hidden from the client-facing `/v1/models` list.
    ///
    /// Only affects discovery: a client that names a hidden model explicitly
    /// still gets a normal answer. Hiding is about not advertising a model, not
    /// about blocking it — a hard block would surface as a confusing 4xx deep
    /// inside someone's editor.
    @Published var hiddenModels: [String] = []

    // MARK: - behaviour

    /// Seconds to wait for the whole SSE reply to finish before giving up.
    @Published var replyTimeout: Double = 180

    /// Keep the raw upstream event stream around for the diagnostics panel.
    @Published var keepRawEvents: Bool = true

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let baseURL = "upstream.baseURL"
        static let accessToken = "upstream.accessToken"
        static let deviceToken = "upstream.deviceToken"
        static let userId = "upstream.userId"
        static let clientProduct = "upstream.clientProduct"
        static let clientVersion = "upstream.clientVersion"
        static let clientPlatform = "upstream.clientPlatform"
        static let ideName = "upstream.ideName"
        static let ideType = "upstream.ideType"
        static let ideVersion = "upstream.ideVersion"
        static let modelMap = "upstream.modelMap"
        static let defaultModel = "upstream.defaultModel"
        static let hiddenModels = "upstream.hiddenModels"
        static let reasoningEffort = "upstream.reasoningEffort"
        static let allowModelTraining = "upstream.allowModelTraining"
        static let requestTimeout = "upstream.requestTimeout"
        static let streamTimeout = "upstream.streamTimeout"
        static let replyTimeout = "upstream.replyTimeout"
        static let keepRawEvents = "upstream.keepRawEvents"
    }

    init() {
        baseURL        = defaults.string(forKey: Keys.baseURL) ?? baseURL
        accessToken    = defaults.string(forKey: Keys.accessToken) ?? ""
        deviceToken    = defaults.string(forKey: Keys.deviceToken) ?? ""
        userId         = defaults.string(forKey: Keys.userId) ?? ""
        clientProduct  = defaults.string(forKey: Keys.clientProduct) ?? clientProduct
        clientVersion  = defaults.string(forKey: Keys.clientVersion) ?? clientVersion
        clientPlatform = defaults.string(forKey: Keys.clientPlatform) ?? clientPlatform
        ideName        = defaults.string(forKey: Keys.ideName) ?? ideName
        ideType        = defaults.string(forKey: Keys.ideType) ?? ideType
        ideVersion     = defaults.string(forKey: Keys.ideVersion) ?? ideVersion
        defaultModel   = defaults.string(forKey: Keys.defaultModel) ?? ""
        if let h = defaults.array(forKey: Keys.hiddenModels) as? [String] {
            hiddenModels = h
        }
        reasoningEffort = defaults.string(forKey: Keys.reasoningEffort) ?? ""
        if defaults.object(forKey: Keys.allowModelTraining) != nil {
            allowModelTraining = defaults.bool(forKey: Keys.allowModelTraining)
        }
        let rt = defaults.double(forKey: Keys.requestTimeout)
        if rt >= 10 && rt <= 600 { requestTimeout = rt }
        let st = defaults.double(forKey: Keys.streamTimeout)
        if st >= 30 && st <= 900 { streamTimeout = st }
        if let m = defaults.dictionary(forKey: Keys.modelMap) as? [String: String] {
            modelMap = m
        }
        let t = defaults.double(forKey: Keys.replyTimeout)
        if t >= 10 && t <= 600 { replyTimeout = t }
        if defaults.object(forKey: Keys.keepRawEvents) != nil {
            keepRawEvents = defaults.bool(forKey: Keys.keepRawEvents)
        }
    }

    /// Persist. Called explicitly — `@Published` observers do not fire during
    /// `init`, which is the same trap `AppSettings` documents.
    func save() {
        defaults.set(baseURL, forKey: Keys.baseURL)
        defaults.set(accessToken, forKey: Keys.accessToken)
        defaults.set(deviceToken, forKey: Keys.deviceToken)
        defaults.set(userId, forKey: Keys.userId)
        defaults.set(clientProduct, forKey: Keys.clientProduct)
        defaults.set(clientVersion, forKey: Keys.clientVersion)
        defaults.set(clientPlatform, forKey: Keys.clientPlatform)
        defaults.set(ideName, forKey: Keys.ideName)
        defaults.set(ideType, forKey: Keys.ideType)
        defaults.set(ideVersion, forKey: Keys.ideVersion)
        defaults.set(modelMap, forKey: Keys.modelMap)
        defaults.set(defaultModel, forKey: Keys.defaultModel)
        defaults.set(hiddenModels, forKey: Keys.hiddenModels)
        defaults.set(reasoningEffort, forKey: Keys.reasoningEffort)
        defaults.set(allowModelTraining, forKey: Keys.allowModelTraining)
        defaults.set(requestTimeout, forKey: Keys.requestTimeout)
        defaults.set(streamTimeout, forKey: Keys.streamTimeout)
        defaults.set(replyTimeout, forKey: Keys.replyTimeout)
        defaults.set(keepRawEvents, forKey: Keys.keepRawEvents)
    }

    // MARK: - derived

    /// Whether the gateway can attempt a forward.
    ///
    /// Only the bearer is mandatory. The upstream treats `X-Device-Token` as
    /// optional — the desktop gateway sends it only when the user supplied one
    /// ("令牌和错误码都没有时都不发") — and OAuth login never returns one, so
    /// requiring it here would make every freshly authorised account unusable.
    var isConfigured: Bool {
        !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && normalizedBase != nil
    }

    /// True when the device token is absent, which is normal after OAuth login.
    var lacksDeviceToken: Bool {
        deviceToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Only a missing token counts as fatal; the device token is reported as a
    /// warning instead so a half-configured install still lets the user test
    /// and read the resulting 401 rather than staring at a disabled button.
    var statusSummary: String {
        if accessToken.isEmpty && deviceToken.isEmpty { return "未配置上游凭据" }
        if accessToken.isEmpty { return "缺少 accessToken" }
        if deviceToken.isEmpty { return "已授权（无 deviceToken，正常）" }
        return "已配置"
    }

    var normalizedBase: URL? {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        return URL(string: s)
    }

    /// Map a client model id to the upstream `model_name`.
    func upstreamModel(for clientModel: String) -> String {
        if let mapped = modelMap[clientModel], !mapped.isEmpty { return mapped }
        if !defaultModel.isEmpty { return defaultModel }
        return clientModel
    }

    /// Masks secrets for display. Keeps the first and last four characters so
    /// the user can tell two tokens apart without exposing either.
    static func mask(_ s: String) -> String {
        if s.isEmpty { return "—" }
        if s.count <= 10 { return String(repeating: "•", count: s.count) }
        return "\(s.prefix(4))…\(s.suffix(4))"
    }
}
