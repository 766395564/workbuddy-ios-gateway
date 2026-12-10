import Foundation
import Network
import Combine
import Darwin

/// Owns the HTTP listener and publishes everything the UI needs.
final class GatewayEngine: ObservableObject {

    @Published var isRunning: Bool = false
    @Published var lastError: String = ""
    @Published var logs: [String] = []
    @Published var requestCount: Int = 0
    @Published var startedAt: Date? = nil
    @Published var lastRequestAt: Date? = nil

    // MARK: upstream mirror

    /// Last human-readable result of a probe / model fetch, shown in the UI.
    @Published var upstreamStatus: String = "尚未连接"
    @Published var upstreamOk: Bool = false
    /// Upstream model ids, or the local placeholders before the first fetch.
    @Published var upstreamModels: [String] = []
    /// Raw event snippets from the most recent conversation, for diagnostics.
    @Published var lastRawEvents: [String] = []

    @Published var port: UInt16
    /// The port the listener is actually bound to. `port` is the edited value;
    /// they diverge between typing a new one and restarting, and the UI needs
    /// both to tell "8787 is live" apart from "9000 is queued".
    @Published private(set) var appliedPort: UInt16
    @Published private(set) var logLimit: Int
    private let upstreamConfig: UpstreamConfig
    private var upstream: UpstreamClient?
    private var server: HTTPServer?

    /// Optional system-prompt injection applied to forwarded conversations.
    /// Assigned by the app entry point; nil means "never inject".
    var promptInject: PromptInjectConfig?

    /// Optional outbound body sanitiser, applied after prompt injection so that
    /// text we ourselves inject is also scrubbed.
    var sanitizer: RequestSanitizer?

    /// Outbound identity shape (UA, X-Product, X-Stainless block). Pushed into
    /// the client so a change on the 伪装 screen takes effect on the next
    /// request rather than at next launch.
    var identityProfile: IdentityProfile? {
        didSet { upstream?.identity = identityProfile }
    }

    init(port: UInt16, logLimit: Int, upstreamConfig: UpstreamConfig = UpstreamConfig()) {
        self.port = port
        self.appliedPort = port
        self.logLimit = max(20, min(5000, logLimit))
        self.upstreamConfig = upstreamConfig
        self.upstreamModels = GatewayEngine.availableModels
        self.upstream = UpstreamClient(config: upstreamConfig) { [weak self] line in
            DispatchQueue.main.async { self?.appendLog(line) }
        }
    }

    /// True when the edited port has not been bound yet.
    var portNeedsRestart: Bool { port != appliedPort }

    /// Log ring size is editable at runtime; trimming happens immediately so the
    /// visible list matches the number the settings screen claims.
    func setLogLimit(_ value: Int) {
        let clamped = max(20, min(5000, value))
        guard clamped != logLimit else { return }
        logLimit = clamped
        if logs.count > clamped {
            logs.removeFirst(logs.count - clamped)
        }
    }

    // MARK: - lifecycle

    func start() {
        guard server == nil else { return }
        lastError = ""
        let s = HTTPServer(port: port)

        s.onLog = { [weak self] line in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.appendLog(line)
            }
        }
        s.onRequest = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.requestCount += 1
                self.lastRequestAt = Date()
            }
        }
        s.onStateChange = { [weak self] running, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isRunning = running
                self.lastError = error
                if running {
                    self.startedAt = Date()
                    // Only now is the edited port the live one.
                    self.appliedPort = self.port
                } else if !error.isEmpty {
                    self.startedAt = nil
                }
            }
        }

        server = s
        s.chatHandler = { [weak self] model, messages, reply in
            guard let self = self else { return }
            // Prompt shaping happens here, at the boundary between what the
            // client sent and what reaches the upstream. Sanitising runs *after*
            // injection so text we add ourselves is scrubbed too.
            var shaped = self.promptInject?.apply(to: messages) ?? messages
            if let san = self.sanitizer, san.enabled {
                let hits = san.hits(in: shaped)
                if !hits.isEmpty {
                    self.appendLog("出站脱敏命中 · \(hits.joined(separator: "、"))")
                }
                shaped = san.sanitize(shaped)
            }
            let started = Date()
            self.runChat(model: model, messages: shaped) { payload in
                let isError = payload["error"] != nil
                let choices = payload["choices"] as? [[String: Any]]
                let message = choices?.first?["message"] as? [String: Any]
                let content = message?["content"] as? String ?? ""
                let u = payload["usage"] as? [String: Any]
                self.usage.record(
                    model: model,
                    ok: !isError,
                    latency: Date().timeIntervalSince(started),
                    chars: content.count,
                    promptTokens: GatewayEngine.int(u?["prompt_tokens"]) ?? 0,
                    completionTokens: GatewayEngine.int(u?["completion_tokens"]) ?? 0
                )
                reply(payload)
            }
        }
        s.modelProvider = { [weak self] in
            guard let self = self else {
                return GatewayEngine.modelListJSON(GatewayEngine.availableModels)
            }
            return self.openAIModelList()
        }
        s.upstreamConfigured = upstreamConfig.isConfigured
        s.requireKey = requireKey
        s.expectedKey = gatewayKey
        s.start()
    }

    // MARK: - upstream wiring

    /// Runs one conversation against the upstream and hands an OpenAI-shaped
    /// body back to the HTTP layer.
    private func runChat(model: String,
                         messages: [[String: Any]],
                         reply: @escaping ([String: Any]) -> Void) {
        guard let client = upstream else {
            reply(GatewayEngine.errorBody("上游客户端未初始化"))
            return
        }

        var userText = ""
        for m in messages.reversed() {
            guard let role = m["role"] as? String, role == "user" else { continue }
            if let c = m["content"] as? String { userText = c; break }
            if let parts = m["content"] as? [[String: Any]],
               let first = parts.first(where: { $0["type"] as? String == "text" }),
               let t = first["text"] as? String { userText = t; break }
        }
        guard !userText.isEmpty else {
            reply(GatewayEngine.errorBody("请求里没有 user 消息"))
            return
        }

        client.chat(userText: userText, clientModel: model, history: messages) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.upstreamConfig.keepRawEvents {
                    self.lastRawEvents = Array(result.rawEvents.suffix(20))
                }
                if !result.errorMessage.isEmpty {
                    self.upstreamOk = false
                    self.upstreamStatus = result.errorMessage
                    self.appendLog("上游失败：\(result.errorMessage)")
                    reply(GatewayEngine.errorBody(result.errorMessage))
                    return
                }
                self.upstreamOk = true
                self.upstreamStatus = "对话正常 · \(result.text.count) 字"
                reply(GatewayEngine.chatBody(model: model, text: result.text, usage: result.usage))
            }
        }
    }

    /// Probes credentials and refreshes the model list. Safe to call anytime;
    /// both failures are surfaced as strings rather than thrown away.
    func refreshUpstream() {
        guard let client = upstream else { return }
        upstreamStatus = "连接中…"
        client.probe { [weak self] probe in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.upstreamOk = probe.ok
                self.upstreamStatus = probe.summary
                self.appendLog("上游探测 · \(probe.httpStatus) · \(probe.summary)")
            }
            client.fetchModels { [weak self] models in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if !models.models.isEmpty {
                        self.upstreamModels = models.models.map { $0.id }
                        self.appendLog("上游模型 \(models.models.count) 个")
                    } else if !models.errorMessage.isEmpty {
                        self.appendLog("模型列表不可用：\(models.errorMessage)")
                    }
                }
            }
        }
    }

    /// Probe one credential set without touching the active selection.
    ///
    /// The pool needs per-account testing: "which of my three tokens still
    /// works" is the whole reason a pool exists. Building a throwaway
    /// `UpstreamConfig` keeps the live one untouched, and `save()` is never
    /// called on it, so nothing leaks into UserDefaults.
    func probeAccount(baseURL: String,
                      accessToken: String,
                      deviceToken: String,
                      userId: String,
                      completion: @escaping (Bool, String) -> Void) {
        let tmp = UpstreamConfig()
        tmp.baseURL = baseURL
        tmp.accessToken = accessToken
        tmp.deviceToken = deviceToken
        tmp.userId = userId

        guard tmp.normalizedBase != nil else {
            completion(false, "地址无效")
            return
        }

        let client = UpstreamClient(config: tmp) { _ in }
        client.probe { probe in
            DispatchQueue.main.async {
                completion(probe.ok, probe.summary)
            }
        }
    }

    // MARK: - account panels (points / tasks / streak)

    /// Everything the 积分 / 任务中心 screens read. All of it comes from
    /// read-only GETs against the user's own account, so a failure here never
    /// affects whether the local gateway serves traffic.
    @Published var accountName: String = ""
    @Published var accountUID: String = ""
    @Published var points: Int = 0
    @Published var pointsTotal: Int = 0
    @Published var streakDays: Int = 0
    @Published var taskRows: [[String: String]] = []
    @Published var growthRows: [[String: String]] = []
    @Published var extrasState: String = "未加载"
    @Published var extrasUpdatedAt: Date? = nil

    /// Pulls userinfo + growth + streak + tasks in one pass.
    ///
    /// Runs on a background queue and blocks there between calls, then publishes
    /// everything in a single main-thread hop. Blocking the main thread with a
    /// semaphore while the completion hops *back* to main is a guaranteed
    /// deadlock — that pattern was written and removed once already.
    ///
    /// Sequential rather than parallel on purpose: four concurrent TLS
    /// connections to one host is the fastest way to trip a rate limiter, and
    /// this screen is opened by a human tapping a tab, not by a scheduler.
    func refreshAccountPanels(force: Bool = false) {
        // Tab switches fire onAppear every time; without a cooldown, flipping
        // between 积分 and 任务 would hammer the upstream with four GETs per tap.
        if !force, let last = extrasUpdatedAt,
           Date().timeIntervalSince(last) < 60 {
            return
        }
        guard let client = upstream else {
            extrasState = "上游未初始化"
            return
        }
        guard upstreamConfig.isConfigured else {
            extrasState = "未配置凭据"
            return
        }

        extrasState = "加载中…"

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }

            var failures: [String] = []
            var name = ""
            var uid = ""
            var pts = -1
            var total = -1
            var streak = -1
            var tasks: [[String: String]] = []
            var growth: [[String: String]] = []

            let gate = DispatchSemaphore(value: 0)

            client.fetchUserInfo { r in
                if r.ok, let d = GatewayEngine.innerObject(r.rawBody) {
                    name = GatewayEngine.str(d["user_name"])
                        ?? GatewayEngine.str(d["nickname"])
                        ?? GatewayEngine.str(d["name"])
                        ?? ""
                    uid = GatewayEngine.str(d["user_id"])
                        ?? GatewayEngine.str(d["uid"])
                        ?? ""
                    if let p = GatewayEngine.int(d["points"]) ?? GatewayEngine.int(d["credit"]) {
                        pts = p
                    }
                } else {
                    failures.append("用户信息 \(r.summary)")
                }
                gate.signal()
            }
            gate.wait()

            client.fetchGrowth { r in
                if r.ok, let root = GatewayEngine.jsonObject(r.rawBody) {
                    let d = GatewayEngine.innerOf(root)
                    if let p = GatewayEngine.int(d["points"]) ?? GatewayEngine.int(d["balance"]) {
                        pts = p
                    }
                    if let t = GatewayEngine.int(d["total"]) ?? GatewayEngine.int(d["total_points"]) {
                        total = t
                    }
                    growth = GatewayEngine.rows(from: d["breakdown"] ?? d["items"] ?? d["rules"])
                        ?? GatewayEngine.rows(from: root["data"])
                        ?? []
                } else {
                    failures.append("积分 \(r.summary)")
                }
                gate.signal()
            }
            gate.wait()

            client.fetchStreak { r in
                if r.ok, let d = GatewayEngine.innerObject(r.rawBody) {
                    if let s = GatewayEngine.int(d["streak"])
                        ?? GatewayEngine.int(d["days"])
                        ?? GatewayEngine.int(d["streak_days"]) {
                        streak = s
                    }
                } else {
                    failures.append("连续签到 \(r.summary)")
                }
                gate.signal()
            }
            gate.wait()

            client.fetchTasks { r in
                if r.ok, let root = GatewayEngine.jsonObject(r.rawBody) {
                    let d = GatewayEngine.innerOf(root)
                    tasks = GatewayEngine.rows(from: d["tasks"] ?? d["list"] ?? root["data"]) ?? []
                } else {
                    failures.append("任务 \(r.summary)")
                }
                gate.signal()
            }
            gate.wait()

            DispatchQueue.main.async {
                if !name.isEmpty { self.accountName = name }
                if !uid.isEmpty { self.accountUID = uid }
                if pts >= 0 { self.points = pts }
                if total >= 0 { self.pointsTotal = total }
                if streak >= 0 { self.streakDays = streak }
                if !tasks.isEmpty { self.taskRows = tasks }
                if !growth.isEmpty { self.growthRows = growth }
                self.extrasUpdatedAt = Date()

                if failures.isEmpty {
                    self.extrasState = "已同步"
                } else if failures.count == 4 {
                    self.extrasState = failures[0]
                } else {
                    self.extrasState = "部分可用 · " + failures.joined(separator: "；")
                }
                self.appendLog("账号面板刷新 · \(self.extrasState)")
            }
        }
    }

    // MARK: - json helpers

    static func jsonObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The upstream wraps everything in `{data: …}` on some endpoints and not
    /// on others, so callers need "unwrap if present" without caring which.
    static func innerObject(_ raw: String) -> [String: Any]? {
        guard let root = jsonObject(raw) else { return nil }
        return innerOf(root)
    }

    static func innerOf(_ root: [String: Any]) -> [String: Any] {
        if let d = root["data"] as? [String: Any] { return d }
        return root
    }

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String, let i = Int(s) { return i }
        return nil
    }

    static func str(_ v: Any?) -> String? {
        if let s = v as? String, !s.isEmpty { return s }
        if let i = v as? Int { return String(i) }
        return nil
    }

    /// Flattens an array of objects into label/value pairs the UI can render
    /// without knowing the upstream's field names.
    static func rows(from value: Any?) -> [[String: String]]? {
        guard let arr = value as? [[String: Any]], !arr.isEmpty else { return nil }
        return arr.map { item in
            var row: [String: String] = [:]
            row["title"] = str(item["title"]) ?? str(item["name"]) ?? str(item["task_name"])
                ?? str(item["rule_name"]) ?? str(item["desc"]) ?? "未命名"
            row["value"] = str(item["value"]) ?? str(item["points"]) ?? str(item["amount"])
                ?? str(item["reward"]) ?? ""
            row["detail"] = str(item["detail"]) ?? str(item["description"])
                ?? str(item["rule"]) ?? str(item["condition"]) ?? ""
            row["status"] = str(item["status"]) ?? str(item["state"]) ?? ""
            return row
        }
    }

    // MARK: - local usage statistics

    /// Rolling counters for the 用量 screen. Local only: these are the requests
    /// this phone actually served, not the upstream account's billing numbers.
    ///
    /// Kept both as a lifetime total and as per-day buckets, because "how much
    /// today" is the question people actually ask. Day buckets are cheap
    /// (< 1 KB per active day) and avoid storing every individual request.
    struct UsageStats {
        var requests = 0
        var successes = 0
        var failures = 0
        var byModel: [String: Int] = [:]
        var totalLatency: Double = 0
        var lastLatency: Double = 0
        var promptTokens = 0
        var completionTokens = 0
        var charCount = 0

        /// Keyed by `yyyy-MM-dd` in the device's calendar.
        var byDay: [String: DayBucket] = [:]

        struct DayBucket {
            var requests = 0
            var successes = 0
            var failures = 0
            var byModel: [String: Int] = [:]
            var totalLatency: Double = 0
            var promptTokens = 0
            var completionTokens = 0
            var charCount = 0
        }

        static func dayKey(_ date: Date = Date()) -> String {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            return f.string(from: date)
        }

        var avgLatency: Double {
            requests > 0 ? totalLatency / Double(requests) : 0
        }

        var successRate: Double {
            requests > 0 ? Double(successes) / Double(requests) : 0
        }

        mutating func record(model: String, ok: Bool, latency: Double, chars: Int,
                             promptTokens: Int, completionTokens: Int) {
            requests += 1
            if ok { successes += 1 } else { failures += 1 }
            byModel[model, default: 0] += 1
            totalLatency += latency
            lastLatency = latency
            charCount += chars
            self.promptTokens += promptTokens
            self.completionTokens += completionTokens

            let key = UsageStats.dayKey()
            var b = byDay[key] ?? DayBucket()
            b.requests += 1
            if ok { b.successes += 1 } else { b.failures += 1 }
            b.byModel[model, default: 0] += 1
            b.totalLatency += latency
            b.promptTokens += promptTokens
            b.completionTokens += completionTokens
            b.charCount += chars
            byDay[key] = b
        }

        /// Aggregates the last `days` buckets (nil = everything).
        ///
        /// Returns a plain `UsageStats` whose `byDay` is empty, so callers can
        /// render it with the same code path as the lifetime view.
        func window(days: Int?) -> UsageStats {
            guard let days = days else { return self }

            let cal = Calendar(identifier: .gregorian)
            let today = cal.startOfDay(for: Date())
            guard let from = cal.date(byAdding: .day, value: -(days - 1), to: today) else { return self }
            let fromKey = UsageStats.dayKey(from)

            var out = UsageStats()
            for (key, b) in byDay where key >= fromKey {
                out.requests += b.requests
                out.successes += b.successes
                out.failures += b.failures
                out.totalLatency += b.totalLatency
                out.promptTokens += b.promptTokens
                out.completionTokens += b.completionTokens
                out.charCount += b.charCount
                for (m, c) in b.byModel {
                    out.byModel[m, default: 0] += c
                }
            }
            return out
        }

        mutating func reset() { self = UsageStats() }
    }

    @Published var usage = UsageStats()

    func resetUsage() {
        usage.reset()
        appendLog("本地用量统计已清零")
    }

    // MARK: - manual check-in

    @Published var checkinMessage: String = ""
    @Published var checkinBusy: Bool = false

    /// One tap, one attempt. Deliberately not wired to any timer: daily check-in
    /// automation is what gets an account flagged, and the desktop panel's
    /// scheduler is not something to copy into a phone app.
    func performCheckin() {
        guard let client = upstream else {
            checkinMessage = "上游未初始化"
            return
        }
        guard upstreamConfig.isConfigured else {
            checkinMessage = "未配置凭据"
            return
        }
        guard !checkinBusy else { return }

        checkinBusy = true
        checkinMessage = "签到中…"

        client.checkin { [weak self] out in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.checkinBusy = false
                self.checkinMessage = out.message
                if out.ok {
                    if out.credits > 0 {
                        self.points = Int(out.credits)
                    }
                    if out.streakDays > 0 {
                        self.streakDays = out.streakDays
                    }
                }
                self.appendLog("签到 · \(out.phase) · \(out.message)")
                // Points moved (or the day was already claimed) — pull fresh
                // numbers so the screen matches the server.
                self.refreshAccountPanels(force: true)
            }
        }
    }

    /// Optional explicit 16-digit device id, set per account. Empty means the
    /// client derives a stable one from the user id.
    @Published var accountDeviceID: String = ""

    // MARK: - client-facing key

    /// Key clients present to this gateway. Mirrors `AppSettings.gatewayKey`;
    /// the engine keeps its own copy so `HTTPServer` can read it without
    /// reaching into the settings object on the network queue.
    @Published var gatewayKey: String = ""

    @Published var requireKey: Bool = false {
        didSet { server?.requireKey = requireKey }
    }

    func applyKey(_ key: String, require: Bool) {
        gatewayKey = key
        requireKey = require
        server?.expectedKey = key
        server?.requireKey = require
        appendLog(require ? "客户端密钥校验已开启" : "客户端密钥校验已关闭")
    }

    // MARK: - endpoint diagnostics

    /// One row per upstream endpoint, filled by `checkEndpoints()`.
    @Published var endpointChecks: [[String: String]] = []

    /// Probes every endpoint the account screens depend on, one at a time.
    ///
    /// Answers the only question that matters when a panel is empty: is it the
    /// credential, one broken route, or the whole host? Done sequentially for
    /// the same rate-limit reason as `refreshAccountPanels`.
    func checkEndpoints() {
        guard let client = upstream else {
            endpointChecks = [["path": "—", "status": "—", "summary": "上游未初始化", "ok": "0"]]
            return
        }
        guard upstreamConfig.isConfigured else {
            endpointChecks = [["path": "—", "status": "—", "summary": "未配置凭据", "ok": "0"]]
            return
        }

        appendLog("开始探测上游端点")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }

            let paths = [
                "api/v1/userinfo",
                "api/remote/v1/models",
                "activity/growth",
                "activity/growth/tasks"
            ]
            var results: [[String: String]] = []
            let gate = DispatchSemaphore(value: 0)

            for p in paths {
                client.getJSON(p, timeout: 15) { r in
                    results.append([
                        "path": "/" + p,
                        "status": "\(r.httpStatus)",
                        "summary": r.summary,
                        "ok": r.ok ? "1" : "0"
                    ])
                    gate.signal()
                }
                gate.wait()
            }

            DispatchQueue.main.async {
                self.endpointChecks = results
                let ok = results.filter { $0["ok"] == "1" }.count
                self.appendLog("端点探测完成 · \(ok)/\(results.count) 可用")
            }
        }
    }


    private func openAIModelList() -> [[String: Any]] {
        var ids = upstreamModels.isEmpty ? GatewayEngine.availableModels : upstreamModels
        // Hidden models drop out of discovery only. Naming one explicitly still
        // works — a block here would show up as a confusing error inside an
        // editor that already knows the id.
        let hidden = Set(upstreamConfig.hiddenModels)
        if !hidden.isEmpty {
            ids = ids.filter { !hidden.contains($0) }
        }
        return GatewayEngine.modelListJSON(ids)
    }

    // MARK: - OpenAI response shaping

    static func modelListJSON(_ ids: [String]) -> [[String: Any]] {
        ids.map { id in
            ["id": id, "object": "model", "owned_by": "workbuddy", "created": 1700000000]
        }
    }

    static func chatBody(model: String, text: String, usage: [String: Any]?) -> [String: Any] {
        var u: [String: Any] = ["prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0]
        if let usage = usage {
            for (k, v) in usage where u[k] == nil { u[k] = v }
            // Upstream uses camelCase in places; mirror the common aliases.
            if let p = usage["prompt_tokens"] ?? usage["promptTokens"] { u["prompt_tokens"] = p }
            if let c = usage["completion_tokens"] ?? usage["completionTokens"] { u["completion_tokens"] = c }
            if let t = usage["total_tokens"] ?? usage["totalTokens"] { u["total_tokens"] = t }
        }
        return [
            "id": "chatcmpl-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 100...999))",
            "object": "chat.completion",
            "created": Int(Date().timeIntervalSince1970),
            "model": model,
            "choices": [[
                "index": 0,
                "message": ["role": "assistant", "content": text],
                "finish_reason": "stop"
            ]],
            "usage": u
        ]
    }

    static func errorBody(_ message: String) -> [String: Any] {
        [
            "error": [
                "message": message,
                "type": "upstream_error",
                "code": "upstream_unavailable"
            ]
        ]
    }

    func stop() {
        server?.stop()
        server = nil
        isRunning = false
        startedAt = nil
    }

    /// Rebind on the current `port`. Callers persist the choice first, so a
    /// restart that fails still leaves the intended value in settings.
    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.start()
        }
    }

    // MARK: - derived

    /// The address clients should actually use — the bound port, not the
    /// half-typed one in the settings field.
    var baseURL: String { "http://127.0.0.1:\(appliedPort)/v1" }

    /// Models advertised to clients. Placeholder until upstream wiring lands.
    static let availableModels: [String] = [
        "hy4flash-free",
        "fast-model",
        "deepseek-v4.1-flash",
        "glm-5.2"
    ]

    var uptimeText: String {
        guard let start = startedAt else { return "—" }
        let s = Int(Date().timeIntervalSince(start))
        if s < 60 { return "\(s) 秒" }
        if s < 3600 { return "\(s / 60) 分 \(s % 60) 秒" }
        return "\(s / 3600) 小时 \((s % 3600) / 60) 分"
    }

    /// Addresses other devices on the LAN can use to reach this gateway.
    var lanAddresses: [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let addr = ptr.pointee.ifa_addr
            guard let addr = addr else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) else { continue }
            let name = String(cString: ptr.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(addr.pointee.sa_len)
            if getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if ip != "127.0.0.1" && !out.contains(ip) { out.append(ip) }
            }
        }
        return out
    }

    /// Tailscale / CGNAT addresses (100.64.0.0/10) found on tunnel interfaces.
    ///
    /// `lanAddresses` deliberately only looks at `en*`/`bridge*`, because those
    /// are what a device on the same Wi-Fi can reach. Tailscale hands out an
    /// address in 100.64.0.0/10 on a `utun*` interface, which is reachable from
    /// any device on the same tailnet — a different audience, so it gets its own
    /// list rather than being mixed into "局域网".
    var tailscaleAddresses: [String] {
        var out: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let addr = ptr.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(addr.pointee.sa_len)
            guard getnameinfo(addr, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }

            let ip = String(cString: host)
            guard ip.hasPrefix("100."), !out.contains(ip) else { continue }
            out.append(ip)
        }
        return out
    }

    // MARK: - reachability self-check

    /// One row per address this gateway is reachable on, filled by
    /// `checkReachability()`.
    ///
    /// This is the only way to tell "本地网络权限被拒" apart from "只是没弹窗":
    /// a loopback request always works, so if 127.0.0.1 passes while the LAN
    /// address times out, the permission was denied. If both pass, the app can
    /// serve the LAN and the missing prompt was simply a granted permission.
    @Published var reachability: [[String: String]] = []
    @Published var reachabilityBusy = false

    func checkReachability() {
        guard isRunning else {
            reachability = [["kind": "—", "ip": "—", "ok": "0", "detail": "服务未运行"]]
            return
        }
        guard !reachabilityBusy else { return }

        reachabilityBusy = true
        reachability = []

        var targets: [(String, String)] = [("回环", "127.0.0.1")]
        for ip in lanAddresses { targets.append(("局域网", ip)) }
        for ip in tailscaleAddresses { targets.append(("Tailscale", ip)) }

        let port = appliedPort

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var rows: [[String: String]] = []

            for (kind, ip) in targets {
                var row: [String: String] = ["kind": kind, "ip": ip, "ok": "0", "detail": ""]
                guard let url = URL(string: "http://\(ip):\(port)/healthz") else {
                    row["detail"] = "地址无效"
                    rows.append(row)
                    continue
                }

                var req = URLRequest(url: url)
                req.timeoutInterval = 4
                req.cachePolicy = .reloadIgnoringLocalCacheData

                let gate = DispatchSemaphore(value: 0)
                var ok = false
                var detail = ""

                URLSession.shared.dataTask(with: req) { _, response, error in
                    if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                        ok = true
                        detail = "HTTP 200"
                    } else if let error = error {
                        let ns = error as NSError
                        // -1009 是离线，-1004 是连不上，两者在权限被拒时都会出现。
                        detail = ns.code == -1009 ? "离线（权限可能被拒）" : ns.localizedDescription
                    } else {
                        detail = "无响应"
                    }
                    gate.signal()
                }.resume()

                // Waiting on a background queue, so this cannot deadlock the UI.
                gate.wait()
                row["ok"] = ok ? "1" : "0"
                row["detail"] = detail
                rows.append(row)
            }

            DispatchQueue.main.async {
                self.reachability = rows
                self.reachabilityBusy = false
                let okCount = rows.filter { $0["ok"] == "1" }.count
                self.appendLog("可达性自检 · \(okCount)/\(rows.count) 通过")
            }
        }
    }

    // MARK: - logging

    /// Parallel to `logs`: the wall-clock time each line was written.
    ///
    /// Kept beside the strings rather than embedded in them because retention is
    /// a time question ("older than two days"), and parsing a timestamp back out
    /// of formatted text breaks across midnight and year boundaries.
    private var logTimestamps: [Date] = []

    private static let logStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// How long a log line survives. Two days is enough to paste a failure to
    /// someone the next morning without holding weeks of history in memory.
    static let logRetentionDays = 2

    private func appendLog(_ line: String) {
        let stamp = Date()
        logs.append("[\(GatewayEngine.logStampFormatter.string(from: stamp))] \(line)")
        logTimestamps.append(stamp)

        if logs.count > logLimit {
            logs.removeFirst(logs.count - logLimit)
            logTimestamps.removeFirst(logTimestamps.count - logLimit)
        }
        pruneExpiredLogs()
    }

    /// Drops lines older than `logRetentionDays`. Cheap because the array is
    /// already in time order: one scan for the first fresh index.
    private func pruneExpiredLogs() {
        guard let cutoff = Calendar.current.date(
            byAdding: .day,
            value: -GatewayEngine.logRetentionDays,
            to: Date()
        ) else { return }

        let firstFresh = logTimestamps.firstIndex { $0 >= cutoff } ?? logTimestamps.count
        guard firstFresh > 0 else { return }

        logs.removeFirst(firstFresh)
        logTimestamps.removeFirst(firstFresh)
    }

    /// Oldest line still held, for the UI to state the real window.
    var logWindowStart: Date? { logTimestamps.first }

    func clearLogs() {
        logs.removeAll()
        logTimestamps.removeAll()
        requestCount = 0
    }
}

// MARK: - HTTP server

/// Minimal HTTP/1.1 server built on Network.framework.
/// One request per connection, then close (no keep-alive).
final class HTTPServer {

    var onLog: ((String) -> Void)?
    var onStateChange: ((Bool, String) -> Void)?
    var onRequest: (() -> Void)?

    /// Async conversation hook, installed by `GatewayEngine`.
    /// Arguments: requested model, full `messages` array, reply builder.
    var chatHandler: ((String, [[String: Any]], @escaping ([String: Any]) -> Void) -> Void)?
    /// Supplies the advertised model list, so it can reflect upstream truth.
    var modelProvider: (() -> [[String: Any]])?
    /// Mirrors whether credentials are present, for `/healthz`.
    var upstreamConfigured: Bool = false
    /// Optional client-facing key gate, mirrors `GatewayEngine.requireKey`.
    var requireKey: Bool = false
    var expectedKey: String = ""

    private let port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "gateway.http", qos: .userInitiated)
    private var stopped = false

    /// Hard cap so a runaway client cannot exhaust memory.
    private let maxBodyBytes = 8 * 1024 * 1024

    init(port: UInt16) { self.port = port }

    func start() {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            onStateChange?(false, "端口无效：\(port)")
            return
        }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true

            let l = try NWListener(using: params, on: nwPort)
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            l.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.onLog?("服务已启动 · 监听 \(self.port)")
                    self.onStateChange?(true, "")
                case .failed(let err):
                    self.onLog?("监听失败：\(err)")
                    self.onStateChange?(false, Self.explain(err))
                case .cancelled:
                    self.onStateChange?(false, "")
                case .waiting(let err):
                    self.onLog?("等待可用端口：\(err)")
                    self.onStateChange?(false, Self.explain(err))
                default:
                    break
                }
            }
            l.start(queue: queue)
            listener = l
            stopped = false
        } catch {
            onLog?("启动异常：\(error)")
            onStateChange?(false, "启动失败：\(error.localizedDescription)")
        }
    }

    func stop() {
        stopped = true
        listener?.cancel()
        listener = nil
    }

    private static func explain(_ err: NWError) -> String {
        if case .posix(let code) = err {
            switch code {
            case .EADDRINUSE: return "端口已被占用，请在设置里换一个端口"
            case .EACCES:     return "没有权限绑定该端口"
            default:          return "网络错误：\(err)"
            }
        }
        return "网络错误：\(err)"
    }

    // MARK: request parsing

    private func handle(_ conn: NWConnection) {
        if stopped { conn.cancel(); return }
        conn.start(queue: queue)
        read(conn, buffer: Data(), headerParsed: false, headerEnd: nil)
    }

    private func read(_ conn: NWConnection,
                      buffer: Data,
                      headerParsed: Bool,
                      headerEnd: Range<Data.Index>?) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil { conn.cancel(); return }

            var buf = buffer
            if let data = data { buf.append(data) }

            if buf.count > self.maxBodyBytes {
                self.respondRaw(conn, status: 413, contentType: "application/json",
                                body: Data(#"{"error":"request too large"}"#.utf8))
                return
            }

            var parsed = headerParsed
            var hEnd = headerEnd
            if !parsed {
                if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                    hEnd = r
                    parsed = true
                } else if isComplete {
                    conn.cancel(); return
                } else {
                    self.read(conn, buffer: buf, headerParsed: false, headerEnd: nil)
                    return
                }
            }

            guard let end = hEnd else { conn.cancel(); return }

            let headerData = buf.subdata(in: 0..<end.lowerBound)
            let bodyStart = end.upperBound
            let headerText = String(data: headerData, encoding: .utf8) ?? ""
            let lines = headerText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                self.respondRaw(conn, status: 400, contentType: "application/json",
                                body: Data(#"{"error":"bad request"}"#.utf8)); return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respondRaw(conn, status: 400, contentType: "application/json",
                                body: Data(#"{"error":"bad request"}"#.utf8)); return
            }
            let method = String(parts[0]).uppercased()
            let path = String(parts[1])

            var contentLength = 0
            var headerMap: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = String(line[line.startIndex..<colon])
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased()
                let value = String(line[line.index(after: colon)...])
                    .trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty else { continue }
                headerMap[key] = value
                if key == "content-length" {
                    contentLength = Int(value) ?? 0
                }
            }
            if contentLength > self.maxBodyBytes {
                self.respondRaw(conn, status: 413, contentType: "application/json",
                                body: Data(#"{"error":"body too large"}"#.utf8)); return
            }

            let available = buf.count - bodyStart
            if available < contentLength {
                if isComplete { conn.cancel(); return }
                self.read(conn, buffer: buf, headerParsed: true, headerEnd: hEnd)
                return
            }

            let body = contentLength > 0 ? buf.subdata(in: bodyStart..<(bodyStart + contentLength)) : Data()
            self.onRequest?()
            self.route(method: method, path: path, body: body, headers: headerMap, conn: conn)
        }
    }

    // MARK: routing

    private func route(method: String, path: String, body: Data,
                       headers: [String: String], conn: NWConnection) {
        let cleanPath = path.split(separator: "?").first.map(String.init) ?? path
        onLog?("\(method) \(cleanPath)")

        if method == "OPTIONS" {
            respondRaw(conn, status: 204, contentType: "text/plain", body: Data())
            return
        }

        // Optional key gate.
        //
        // Off by default because the app's whole point is "paste the base URL
        // into any client and it works". Turning it on protects a phone that is
        // reachable from the local network, and only guards the API surface —
        // the info page and /healthz stay open so a browser can still be used
        // to check the service is alive.
        let guarded = (cleanPath.hasPrefix("/v1/") || cleanPath == "/models")
        if guarded && requireKey && !expectedKey.isEmpty {
            let presented = (headers["authorization"] ?? "")
                .replacingOccurrences(of: "Bearer ", with: "")
                .replacingOccurrences(of: "bearer ", with: "")
                .trimmingCharacters(in: .whitespaces)
            if presented != expectedKey {
                onLog?("拒绝：密钥不匹配")
                respondJSON(conn, status: 401, object: [
                    "error": [
                        "message": "invalid api key",
                        "type": "invalid_request_error",
                        "code": "invalid_api_key"
                    ]
                ])
                return
            }
        }

        switch (method, cleanPath) {
        case ("GET", "/healthz"), ("HEAD", "/healthz"):
            respondJSON(conn, status: 200, object: [
                "status": "ok",
                "app": "WorkBuddyGateway",
                "version": "0.4.0",
                "mode": "local-ios",
                "upstream": upstreamConfigured,
                "uptime_seconds": uptimeSeconds()
            ])

        case ("GET", "/v1/models"), ("GET", "/models"):
            respondJSON(conn, status: 200, object: [
                "object": "list",
                "data": modelProvider?() ?? Self.modelList
            ])

        case ("POST", "/v1/chat/completions"), ("POST", "/chat/completions"):
            handleChat(body: body, conn: conn)

        case ("GET", "/"):
            respondRaw(conn, status: 200, contentType: "text/html; charset=utf-8", body: Data(Self.indexHTML.utf8))

        default:
            respondJSON(conn, status: 404, object: ["error": "not found", "path": cleanPath])
        }
    }

    private func uptimeSeconds() -> Int {
        Int(Date().timeIntervalSince1970) % 100000
    }

    private func handleChat(body: Data, conn: NWConnection) {
        var messages: [[String: Any]] = []
        var model = "hy4flash-free"
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let m = obj["model"] as? String { model = m }
            if let msgs = obj["messages"] as? [[String: Any]] { messages = msgs }
        }

        guard let handler = chatHandler else {
            respondJSON(conn, status: 503, object: GatewayEngine.errorBody("上游未接入"))
            return
        }

        // The reply lands well after this function returns. The connection is
        // left open (nothing cancels it until respondRaw sends), so a slow
        // upstream turn still reaches the caller.
        handler(model, messages) { [weak self] payload in
            guard let self = self else { return }
            let isError = payload["error"] != nil
            self.respondJSON(conn, status: isError ? 502 : 200, object: payload)
        }
    }

    // MARK: responses

    private static let modelList: [[String: Any]] = [
        ["id": "hy4flash-free",       "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "fast-model",          "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "deepseek-v4.1-flash", "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "glm-5.2",             "object": "model", "owned_by": "workbuddy", "created": 1700000000]
    ]

    private static let indexHTML = """
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <title>WorkBuddy Gateway</title></head>
    <body style="font-family:-apple-system,system-ui;padding:24px;line-height:1.6">
    <h2 style="margin:0 0 8px">WorkBuddy Gateway</h2>
    <p style="color:#666">本地网关已运行</p>
    <ul style="font-family:ui-monospace,Menlo;font-size:13px">
      <li>GET&nbsp; /healthz</li>
      <li>GET&nbsp; /v1/models</li>
      <li>POST /v1/chat/completions</li>
    </ul>
    </body></html>
    """

    private func respondJSON(_ conn: NWConnection, status: Int, object: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        respondRaw(conn, status: status, contentType: "application/json", body: data)
    }

    private func respondRaw(_ conn: NWConnection, status: Int, contentType: String, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 413: reason = "Payload Too Large"
        case 502: reason = "Bad Gateway"
        case 503: reason = "Service Unavailable"
        case 500: reason = "Internal Server Error"
        default:  reason = "OK"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Access-Control-Allow-Headers: *\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        head += "Connection: close\r\n\r\n"

        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
