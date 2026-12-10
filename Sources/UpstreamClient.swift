import Foundation
import CryptoKit

/// Talks to the WorkBuddy / Trae remote API and turns it into plain values the
/// gateway can forward as OpenAI-shaped JSON.
///
/// Deliberately callback-based (not `async/await`): the rest of this project is
/// written that way, and mixing in an async surface here would mean auditing
/// every call site for actor isolation on a 15.0 deployment target.
///
/// ## Shape of a conversation
///
/// The upstream API is two steps, not one:
///   1. `POST /api/remote/v1/chat_sessions` → returns `chat_session_id` + `message_id`
///   2. `GET  /api/remote/v1/chat_sessions/{sid}/events?reply_to_message_id={mid}`
///      with `Accept: text/event-stream`, which streams `plan_item` /
///      `usage` / `error` events.
///
/// `plan_item` payloads arrive as *text snapshots*, not clean deltas, so replies
/// are merged by a prefix rule instead of naive concatenation. See
/// `TextMerger` for the exact rule and why.
final class UpstreamClient {

    /// One conversation turn's worth of diagnostics.
    struct ChatResult {
        var text: String = ""
        var usage: [String: Any]? = nil
        var rawEvents: [String] = []
        var httpStatus: Int = 0
        var errorMessage: String = ""
        var sessionId: String = ""
    }

    struct ProbeResult {
        var ok: Bool = false
        var httpStatus: Int = 0
        var summary: String = ""
        var rawBody: String = ""
    }

    struct ModelInfo {
        var id: String
        var displayName: String
    }

    struct ModelsResult {
        var models: [ModelInfo] = []
        var errorMessage: String = ""
        var rawBody: String = ""
    }

    private let config: UpstreamConfig
    private let log: (String) -> Void

    /// Outbound identity shape. Assigned by `GatewayEngine`; nil keeps the
    /// built-in default set.
    var identity: IdentityProfile?

    /// Hard cap on how much raw body we keep for diagnostics. A runaway stream
    /// should not be able to grow the log verbatim.
    private let rawEventLimit = 40

    init(config: UpstreamConfig, log: @escaping (String) -> Void) {
        self.config = config
        self.log = log
    }

    // MARK: - header set

    /// Builds the request headers. Every value is either descriptive (client
    /// product/version strings) or comes from the user's own credentials.
    ///
    /// The host fingerprint headers the desktop gateway spoofs
    /// (`Cosy-MachineCode`, `tlsmimic`'s TLS layer) are intentionally left out
    /// of the defaults: they signal a fake machine, not the user's account.
    /// If an upstream call needs them, `extraHeaders` lets the operator supply
    /// values explicitly instead of the app inventing them.
    func headers(accept: String, extraHeaders: [String: String] = [:]) -> [String: String] {
        let rid = UpstreamClient.randomHex(16)
        let trace = UpstreamClient.randomHex(16)
        let traceparent = "00-\(trace)-\(UpstreamClient.randomHex(8))-01"

        // Header shape copied from the desktop gateway's `ChatHeaders`
        // (internal/upstream/headers.go). These are not cosmetic: the upstream
        // decides which product line is calling from them, and the wrong set
        // gets rejected before the token is even looked at.
        var h: [String: String] = [
            "Authorization": "Bearer \(config.accessToken)",
            "Accept": accept,
            "Content-Type": "application/json",

            "X-Requested-With": "XMLHttpRequest",

            // WorkBuddy chat shape (not Trae's `solo_work_remote`).
            "X-Agent-Intent": "craft",
            "X-Agent-Type": "main",
            "X-Agent-Runtime": "local-agent",
            "X-Agent-Purpose": "conversation",

            // Opt out of using this conversation for model training; the
            // official desktop sends true by default. The switch flips it.
            "X-Private-Data": config.allowModelTraining ? "false" : "true",

            "X-Product": IdentityProfile.productType,
            "X-Domain": config.normalizedBase?.host ?? "www.workbuddy.cn",

            "X-Request-ID": rid,
            "X-Trace-ID": trace,
            "traceparent": traceparent,

            "Sec-Ch-Ua-Mobile": "?0"
        ]

        // Optional on the upstream side — the desktop gateway sends it only when
        // the user supplied one. OAuth login never returns one.
        if !config.deviceToken.isEmpty { h["X-Device-Token"] = config.deviceToken }
        if !config.userId.isEmpty { h["X-User-Id"] = config.userId }

        // Identity profile wins over the base set: it is the layer that knows
        // what the official client actually sends.
        if let identity = identity {
            for (k, v) in identity.headerBlock() {
                h[k] = v
            }
        }

        // Conversation ids are filled per-request by the caller.
        for (k, v) in extraHeaders where !v.isEmpty { h[k] = v }
        return h
    }

    static func randomHex(_ bytes: Int) -> String {
        var out = ""
        for _ in 0..<bytes {
            out += String(format: "%02x", UInt8.random(in: 0...255))
        }
        return out
    }

    // MARK: - probe

    /// `GET /api/v1/userinfo` — the cheapest call that proves the credential
    /// set is acceptable. A 401 here means the header set is still short; a 200
    /// means the token and device header are both good.
    func probe(completion: @escaping (ProbeResult) -> Void) {
        guard let base = config.normalizedBase else {
            var r = ProbeResult(); r.summary = "上游地址无效"; completion(r); return
        }
        // `/api/v1/userinfo` belongs to a different product line (Qoder) and
        // answers 404 here. `/v2/activity/growth/tasks` is a real WorkBuddy
        // endpoint and returns 200 with a task list, so it doubles as the
        // cheapest credential probe.
        var req = URLRequest(url: base.appendingPathComponent("v2/activity/growth/tasks"))
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        for (k, v) in headers(accept: "application/json") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            var r = ProbeResult()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            r.httpStatus = status
            if let error = error {
                r.summary = "网络错误：\(error.localizedDescription)"
            } else if let data = data {
                r.rawBody = String(data: data, encoding: .utf8) ?? ""
                if status == 200 {
                    r.ok = true
                    r.summary = UpstreamClient.describeTasks(r.rawBody)
                } else if status == 401 {
                    r.summary = "HTTP 401 —— 凭据或客户端身份头不被接受"
                } else if status == 403 {
                    r.summary = "HTTP 403 —— 被拒绝（TLS/风控/地区）"
                } else {
                    r.summary = "HTTP \(status)"
                }
            } else {
                r.summary = "空响应"
            }
            self?.log("上游探测 userinfo → \(r.httpStatus) \(r.summary)")
            completion(r)
        }.resume()
    }

    private static func describeTasks(_ body: String) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            return "HTTP 200（响应不是 JSON）"
        }
        if let code = (obj["code"] as? NSNumber)?.intValue, code != 0 {
            return "HTTP 200 · 业务码 \(code) \(obj["msg"] as? String ?? "")"
        }
        let inner = (obj["data"] as? [String: Any]) ?? obj
        if let tasks = inner["tasks"] as? [[String: Any]] {
            return "HTTP 200 · \(tasks.count) 个任务"
        }
        return "HTTP 200 · 凭据有效"
    }

    private static func describeUserInfo(_ body: String) -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            return "HTTP 200（响应不是 JSON）"
        }
        let inner = (obj["data"] as? [String: Any]) ?? obj
        let name = (inner["user_name"] as? String)
            ?? (inner["nickname"] as? String)
            ?? (inner["name"] as? String)
            ?? ""
        let uid = (inner["user_id"] as? String) ?? (inner["uid"] as? String) ?? ""
        if name.isEmpty && uid.isEmpty { return "HTTP 200" }
        return uid.isEmpty ? "HTTP 200 · \(name)" : "HTTP 200 · \(name)（\(uid)）"
    }

    // MARK: - account / growth endpoints

    /// Generic JSON GET.
    ///
    /// Every read-only endpoint on this upstream shares the same shape: attach
    /// the header set, read status, keep the raw body for diagnostics. Writing
    /// that once means adding an endpoint is one line, and the failure
    /// vocabulary (401 / 403 / network) stays identical everywhere.
    func getJSON(_ path: String,
                 timeout: TimeInterval = 20,
                 completion: @escaping (ProbeResult) -> Void) {
        guard let base = config.normalizedBase else {
            var r = ProbeResult(); r.summary = "上游地址无效"; completion(r); return
        }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "GET"
        req.timeoutInterval = timeout
        for (k, v) in headers(accept: "application/json") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            var r = ProbeResult()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            r.httpStatus = status
            if let error = error {
                r.summary = "网络错误：\(error.localizedDescription)"
            } else if let data = data {
                r.rawBody = String(data: data, encoding: .utf8) ?? ""
                r.ok = status == 200
                switch status {
                case 200:        r.summary = "HTTP 200"
                case 401:        r.summary = "HTTP 401 —— 凭据或客户端身份头不被接受"
                case 403:        r.summary = "HTTP 403 —— 被拒绝"
                case 404:        r.summary = "HTTP 404 —— 接口不存在（上游改版？）"
                default:         r.summary = "HTTP \(status)"
                }
            } else {
                r.summary = "空响应"
            }
            self?.log("GET /\(path) → \(r.httpStatus) \(r.summary)")
            completion(r)
        }.resume()
    }

    /// `GET /activity/growth` — points breakdown.
    func fetchGrowth(completion: @escaping (ProbeResult) -> Void) {
        getJSON("activity/growth", completion: completion)
    }

    /// `GET /activity/growth/tasks` — task centre list.
    func fetchTasks(completion: @escaping (ProbeResult) -> Void) {
        getJSON("activity/growth/tasks", completion: completion)
    }

    /// `GET /activity/growth/streak` — consecutive check-in days.
    func fetchStreak(completion: @escaping (ProbeResult) -> Void) {
        getJSON("activity/growth/streak", completion: completion)
    }

    /// `GET /api/v1/userinfo` — same endpoint as `probe`, but the caller wants
    /// the body for the profile card rather than a pass/fail verdict.
    func fetchUserInfo(completion: @escaping (ProbeResult) -> Void) {
        getJSON("api/v1/userinfo", completion: completion)
    }

    // MARK: - daily check-in (WorkBuddy)

    struct CheckinOutcome {
        var ok = false
        var alreadyCheckedIn = false
        var unavailable = false
        var credits: Double = 0
        var streakDays: Int = 0
        var message = ""
        var httpStatus = 0
        var rawBody = ""
        var phase = ""
    }

    /// WorkBuddy daily check-in.
    ///
    /// Two POSTs, both against `billingBase` (www.workbuddy.cn), both with an
    /// empty JSON object as the body — GET returns 404, which is what made this
    /// look broken at first:
    ///
    ///     POST /v2/billing/meter/checkin-activity-status
    ///       → { active, today_checked_in, streak_days, daily_credit, today_credit }
    ///     POST /v2/billing/meter/daily-checkin        (only when not yet checked in)
    ///
    /// These are WorkBuddy endpoints. The earlier implementation used Trae's
    /// `api.trae.cn/trae/api/v2/ug/checkin_credits/*`, which a WorkBuddy account
    /// cannot reach at all.
    func checkin(completion: @escaping (CheckinOutcome) -> Void) {
        guard let base = config.normalizedBase else {
            var o = CheckinOutcome(); o.message = "上游地址无效"; completion(o); return
        }
        guard !config.accessToken.isEmpty else {
            var o = CheckinOutcome(); o.message = "未配置 accessToken"; completion(o); return
        }

        func post(_ path: String, _ done: @escaping ([String: Any]?, Int, String) -> Void) {
            var req = URLRequest(url: base.appendingPathComponent(path))
            req.httpMethod = "POST"
            req.timeoutInterval = 30
            req.httpBody = Data("{}".utf8)
            for (k, v) in headers(accept: "application/json") {
                req.setValue(v, forHTTPHeaderField: k)
            }
            URLSession.shared.dataTask(with: req) { data, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if let error = error {
                    done(nil, status, "网络错误：\(error.localizedDescription)")
                    return
                }
                guard let data = data else { done(nil, status, "空响应"); return }
                let body = String(data: data, encoding: .utf8) ?? ""
                done(UpstreamClient.jsonObject(body), status, body)
            }.resume()
        }

        post("v2/billing/meter/checkin-activity-status") { obj, status, raw in
            var out = CheckinOutcome()
            out.httpStatus = status
            out.phase = "status"
            out.rawBody = String(raw.prefix(1200))

            guard let obj = obj else {
                out.message = "状态查询失败 HTTP \(status)"
                completion(out)
                return
            }
            if let code = (obj["code"] as? NSNumber)?.intValue, code != 0 {
                out.message = "状态查询被拒 code=\(code) \(obj["msg"] as? String ?? "")"
                completion(out)
                return
            }
            let d = (obj["data"] as? [String: Any]) ?? obj
            let active = d["active"] as? Bool ?? true
            let checked = d["today_checked_in"] as? Bool ?? false
            out.streakDays = (d["streak_days"] as? NSNumber)?.intValue ?? 0
            out.credits = (d["today_credit"] as? NSNumber)?.doubleValue ?? 0

            if !active {
                out.unavailable = true
                out.message = "该账号未开放签到"
                completion(out)
                return
            }
            if checked {
                out.ok = true
                out.alreadyCheckedIn = true
                out.message = "今日已签到"
                    + (out.credits > 0 ? " · 今日 +\(UpstreamClient.trimZero(out.credits))" : "")
                completion(out)
                return
            }

            post("v2/billing/meter/daily-checkin") { obj2, status2, raw2 in
                var claimed = out
                claimed.phase = "claim"
                claimed.httpStatus = status2
                claimed.rawBody = String(raw2.prefix(1200))

                guard let obj2 = obj2 else {
                    claimed.message = "签到失败 HTTP \(status2)"
                    completion(claimed)
                    return
                }
                if let code = (obj2["code"] as? NSNumber)?.intValue, code != 0 {
                    claimed.message = "签到被拒 code=\(code) \(obj2["msg"] as? String ?? "")"
                    completion(claimed)
                    return
                }
                let d2 = (obj2["data"] as? [String: Any]) ?? obj2
                if let c = (d2["today_credit"] as? NSNumber)?.doubleValue, c > 0 {
                    claimed.credits = c
                }
                if let s = (d2["streak_days"] as? NSNumber)?.intValue {
                    claimed.streakDays = s
                }
                claimed.ok = true
                claimed.message = "签到成功"
                    + (claimed.credits > 0 ? " +\(UpstreamClient.trimZero(claimed.credits))" : "")
                completion(claimed)
            }
        }
    }

    static func jsonObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String, let d = Double(s) { return d }
        return nil
    }

    static func trimZero(_ d: Double) -> String {
        if d == d.rounded() { return String(Int(d)) }
        return String(format: "%.1f", d)
    }
    // MARK: - models

    /// `GET /api/remote/v1/models`. Falls back to the local placeholder list
    /// when the call fails, so the Models screen never goes blank.
    func fetchModels(completion: @escaping (ModelsResult) -> Void) {
        guard let base = config.normalizedBase else {
            var r = ModelsResult(); r.errorMessage = "上游地址无效"; completion(r); return
        }
        var req = URLRequest(url: base.appendingPathComponent("api/remote/v1/models"))
        req.httpMethod = "GET"
        req.timeoutInterval = 25
        for (k, v) in headers(accept: "application/json") {
            req.setValue(v, forHTTPHeaderField: k)
        }

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            var r = ModelsResult()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = error {
                r.errorMessage = "网络错误：\(error.localizedDescription)"
                completion(r); return
            }
            guard let data = data else {
                r.errorMessage = "空响应"
                completion(r); return
            }
            r.rawBody = String(data: data, encoding: .utf8) ?? ""
            if status != 200 {
                r.errorMessage = "HTTP \(status)"
                self?.log("上游模型列表失败 → \(r.errorMessage)")
                completion(r); return
            }
            r.models = UpstreamClient.parseModels(r.rawBody)
            self?.log("上游模型列表 → \(r.models.count) 个")
            completion(r)
        }.resume()
    }

    /// Tolerant model-list parsing: the endpoint has returned both
    /// `{data:[...]}` and a bare array across versions, and each entry has
    /// carried both `id` and `model_name`.
    static func parseModels(_ body: String) -> [ModelInfo] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return [] }
        var rows: [[String: Any]] = []
        if let arr = root as? [[String: Any]] {
            rows = arr
        } else if let obj = root as? [String: Any] {
            for key in ["data", "models", "list", "items"] {
                if let arr = obj[key] as? [[String: Any]] { rows = arr; break }
                if let nested = obj[key] as? [String: Any],
                   let arr = nested["data"] as? [[String: Any]] { rows = arr; break }
            }
        }
        var out: [ModelInfo] = []
        for row in rows {
            let id = (row["id"] as? String)
                ?? (row["model_name"] as? String)
                ?? (row["name"] as? String)
                ?? (row["model"] as? String)
                ?? ""
            if id.isEmpty { continue }
            let display = (row["display_name"] as? String)
                ?? (row["nickname"] as? String)
                ?? (row["title"] as? String)
                ?? id
            if out.contains(where: { $0.id == id }) { continue }
            out.append(ModelInfo(id: id, displayName: display))
        }
        return out
    }

    // MARK: - chat

    /// Single-call conversation against WorkBuddy's OpenAI-compatible endpoint.
    ///
    /// **Streaming is mandatory.** `stream: false` is rejected outright:
    ///
    ///     400 / code 11101  "Non-stream chat request is currently not supported"
    ///
    /// Verified against two live accounts — 11-12 SSE events for a short turn,
    /// deltas concatenated into the final text.
    ///
    /// This replaces the old two-step Trae flow (create session then subscribe).
    /// The product lines do not share an API: a WorkBuddy account has no
    /// `/api/remote/v1/chat_sessions` (measured 404).
    ///
    /// The stream is consumed whole instead of incrementally because the local
    /// HTTP layer answers in one shot anyway; live deltas would buy nothing.
    func chat(userText: String,
              clientModel: String,
              history: [[String: Any]],
              completion: @escaping (ChatResult) -> Void) {

        guard let base = config.normalizedBase else {
            var r = ChatResult(); r.errorMessage = "上游地址无效"; completion(r); return
        }
        guard !config.accessToken.isEmpty else {
            var r = ChatResult(); r.errorMessage = "未配置 accessToken"; completion(r); return
        }

        let model = config.upstreamModel(for: clientModel)
        var messages = history
        messages.append(["role": "user", "content": userText])

        // Official CLI body fields, from internal/upstream/official_body.go.
        let harness = "{\"schemaVersion\":1,\"harnessVersion\":\"" + IdentityProfile.cliVersion
            + "\",\"stepIndex\":0,\"agent\":{\"depth\":0}}"
        var payload: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": true,
            "cache_retention": "long",
            "extra_vars": [
                "harnessMetadata": harness,
                "initiator": "user"
            ]
        ]
        // Only send effort when configured: models that do not accept it reject
        // the whole request rather than ignoring the field.
        let effort = config.reasoningEffort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !effort.isEmpty {
            payload["reasoning_effort"] = effort
            payload["reasoning_summary"] = "auto"
        }

        var req = URLRequest(url: base.appendingPathComponent("v2/chat/completions"))
        req.httpMethod = "POST"
        req.timeoutInterval = max(30, min(900, config.streamTimeout))
        req.httpBody = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        for (k, v) in headers(accept: "text/event-stream",
                              extraHeaders: ["X-Conversation-ID": UUID().uuidString]) {
            req.setValue(v, forHTTPHeaderField: k)
        }

        log("上游对话(流式) · model=\(model) · \(userText.count) 字")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { return }
            var result = ChatResult()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            result.httpStatus = status

            if let error = error {
                result.errorMessage = "网络错误：\(error.localizedDescription)"
                completion(result); return
            }
            guard let data = data else {
                result.errorMessage = "空响应"; completion(result); return
            }
            let bodyText = String(data: data, encoding: .utf8) ?? ""

            guard status == 200 else {
                // Surface the business code when present: 11101 (non-stream),
                // 6004 (rate limited) and 11-128 are the ones seen in practice.
                var detail = UpstreamClient.clip(bodyText, 300)
                if let obj = UpstreamClient.jsonObject(bodyText),
                   let code = (obj["code"] as? NSNumber)?.intValue {
                    let msg = obj["msg"] as? String ?? ""
                    detail = "code=\(code) \(msg)"
                }
                result.errorMessage = "HTTP \(status)：\(detail)"
                self.log(result.errorMessage)
                completion(result); return
            }

            var text = ""
            var usage: [String: Any]?
            var events = 0

            for rawLine in bodyText.components(separatedBy: "\n") {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("data:") else { continue }
                let payloadText = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payloadText.isEmpty || payloadText == "[DONE]" { continue }
                events += 1
                guard let d = payloadText.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                if let u = obj["usage"] as? [String: Any] { usage = u }
                if let choices = obj["choices"] as? [[String: Any]] {
                    for ch in choices {
                        if let delta = ch["delta"] as? [String: Any],
                           let piece = delta["content"] as? String {
                            text += piece
                        }
                    }
                }
            }

            result.text = text
            result.usage = usage
            if text.isEmpty {
                result.errorMessage = "流里没有文本（\(events) 个事件）：\(UpstreamClient.clip(bodyText, 240))"
                self.log(result.errorMessage)
            } else {
                self.log("上游对话完成 · \(events) 事件 · \(text.count) 字")
            }
            completion(result)
        }.resume()
    }

    /// Encodes a single turn as the upstream `query` string.
    ///
    /// The reference client sends a JSON-encoded payload here rather than raw
    /// text, so a bare string would be rejected as malformed. Only the latest
    /// user turn is sent; upstream keeps conversation state per session.
    static func buildQuery(userText: String, history: [[String: Any]]) -> String {
        // Attach a little context for multi-turn clients that keep history
        // client-side, while keeping the shape the upstream expects.
        var parts: [[String: Any]] = []
        for m in history.suffix(6) {
            guard let role = m["role"] as? String,
                  let content = m["content"] as? String else { continue }
            parts.append(["type": "text", "text": "\(role): \(content)"])
        }
        parts.append(["type": "text", "text": userText])
        let obj: [String: Any] = [
            "content": parts,
            "query": userText
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return userText
    }

    private static func parseSession(_ body: String) -> (String, String)? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            return nil
        }
        var dataDict = root
        if let d = root["data"] as? [String: Any] { dataDict = d }
        let sid = (dataDict["chat_session_id"] as? String)
            ?? (dataDict["session_id"] as? String)
            ?? (root["chat_session_id"] as? String)
            ?? ""
        let mid = (dataDict["message_id"] as? String)
            ?? (dataDict["id"] as? String)
            ?? ""
        if sid.isEmpty { return nil }
        return (sid, mid)
    }

    // MARK: - SSE subscription

    private func subscribe(sessionId: String,
                           messageId: String,
                           into result: ChatResult,
                           completion: @escaping (ChatResult) -> Void) {

        guard let base = config.normalizedBase else {
            var r = result; r.errorMessage = "上游地址无效"; completion(r); return
        }
        let path = "api/remote/v1/chat_sessions/\(sessionId)/events"
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        comps?.queryItems = [
            URLQueryItem(name: "reply_to_message_id", value: messageId)
        ]
        guard let url = comps?.url else {
            var r = result; r.errorMessage = "事件地址构造失败"; completion(r); return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        // Timeout here bounds "no bytes at all"; the wall-clock guard below
        // bounds the whole turn.
        req.timeoutInterval = 30
        for (k, v) in headers(accept: "text/event-stream", extraHeaders: [
            "X-Conversation-ID": sessionId,
            "X-Conversation-Message-ID": messageId,
            "X-Conversation-Request-ID": UpstreamClient.randomHex(16)
        ]) {
            req.setValue(v, forHTTPHeaderField: k)
        }

        var collected = result
        let merger = TextMerger()
        let receiver = SSEReceiver(
            onEvent: { [weak self] payload in
                guard let self = self else { return }
                if self.config.keepRawEvents && collected.rawEvents.count < self.rawEventLimit {
                    collected.rawEvents.append(UpstreamClient.clip(payload, 400))
                }
                if let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] {
                    if let usage = obj["usage"] as? [String: Any] {
                        collected.usage = usage
                    }
                    if let err = UpstreamClient.extractError(obj) {
                        collected.errorMessage = err
                    }
                    let kind = (obj["event"] as? String) ?? (obj["type"] as? String) ?? ""
                    if kind.contains("error") || obj["error"] != nil {
                        if collected.errorMessage.isEmpty {
                            collected.errorMessage = UpstreamClient.clip(payload, 300)
                        }
                    }
                    if let chunk = UpstreamClient.extractText(obj) {
                        merger.feed(chunk)
                    }
                } else if !payload.isEmpty && payload != "[DONE]" {
                    // Some events are plain text rather than JSON.
                    merger.feed(payload)
                }
            },
            onFinish: { error in
                collected.text = merger.value
                if let error = error, collected.text.isEmpty {
                    collected.errorMessage = "事件流错误：\(error.localizedDescription)"
                }
                if collected.text.isEmpty && collected.errorMessage.isEmpty {
                    collected.errorMessage = "上游返回空回复（收到 \(collected.rawEvents.count) 个事件）"
                }
                self.log("上游回复完成 · \(collected.text.count) 字"
                         + (collected.errorMessage.isEmpty ? "" : " · 异常：\(collected.errorMessage)"))
                completion(collected)
            }
        )

        receiver.start(request: req, wallClockTimeout: config.replyTimeout)
        log("订阅事件流 · \(UpstreamClient.clip(sessionId, 12))")
    }

    // MARK: - event field extraction

    /// Pulls assistant text out of an event object.
    ///
    /// The upstream nests the useful string under keys that have changed
    /// between builds (`content`, `text`, `delta`, then a `plan_item` object
    /// holding `content`). Rather than pinning one key and breaking on the
    /// next upstream change, walk the object and score candidates.
    static func extractText(_ obj: [String: Any]) -> String? {
        var best: (score: Int, value: String)? = nil
        collectText(obj, depth: 0, into: &best)
        return best?.value
    }

    private static func collectText(_ value: Any, depth: Int, into best: inout (score: Int, value: String)?) {
        guard depth < 6 else { return }
        if value is String {
            // Bare strings only reach here when they sit under an uninteresting
            // key, so they are dropped: otherwise a `"type": "text"` marker or
            // a random id could win the scoring against the real content.
            return
        }
        if let dict = value as? [String: Any] {
            let preferred = ["content", "text", "delta", "answer", "reply", "output", "result", "message", "query"]
            for key in preferred {
                if let s = dict[key] as? String, !s.isEmpty, s.count < 200_000 {
                    let score = 100 - depth * 10 + (key == "content" ? 20 : 0)
                    if best == nil || score > best!.score {
                        best = (score, s)
                    }
                }
            }
            for (_, v) in dict {
                collectText(v, depth: depth + 1, into: &best)
            }
        }
        if let arr = value as? [[String: Any]] {
            for item in arr { collectText(item, depth: depth + 1, into: &best) }
        }
    }

    static func extractError(_ obj: [String: Any]) -> String? {
        if let e = obj["error"] {
            if let s = e as? String, !s.isEmpty { return s }
            if let d = e as? [String: Any] {
                let msg = (d["message"] as? String) ?? (d["msg"] as? String) ?? ""
                let code = d["code"].map { "\($0)" } ?? ""
                if !msg.isEmpty { return code.isEmpty ? msg : "[\(code)] \(msg)" }
            }
        }
        if let msg = obj["message"] as? String, let rawCode = obj["code"] {
            // Never string-interpolate the `Any?` directly: `"\(code)"` on an
            // Optional prints "Optional(0)", which then compares unequal to "0"
            // and turns a successful frame into a spurious error.
            let codeText: String
            if let i = rawCode as? Int { codeText = "\(i)" }
            else if let s = rawCode as? String { codeText = s }
            else { codeText = "\(rawCode)" }
            if codeText != "0" && codeText != "200" {
                return "[\(codeText)] \(msg)"
            }
        }
        return nil
    }

    static func clip(_ s: String, _ n: Int) -> String {
        if s.count <= n { return s }
        return String(s.prefix(n)) + "…"
    }
}

// MARK: - text merging

/// Merges upstream `plan_item` payloads into one assistant message.
///
/// The events are snapshots of a growing document, not deltas: event N may
/// contain the whole text so far. Appending would duplicate everything, and
/// replacing would lose data when a later event only carries the new suffix.
/// The prefix rule handles both:
///
///   · incoming starts with what we have  → treat as a longer snapshot, replace
///   · what we have starts with incoming  → stale snapshot, ignore
///   · otherwise                          → genuine delta, append
final class TextMerger {
    private(set) var value: String = ""

    func feed(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        if chunk == value { return }
        if chunk.hasPrefix(value) {
            value = chunk
            return
        }
        if value.hasPrefix(chunk) {
            return
        }
        value += chunk
    }

    func reset() { value = "" }
}

// MARK: - SSE receiver

/// Streams an `text/event-stream` response and hands each `data:` payload to
/// `onEvent`.
///
/// Implemented as a delegate rather than a plain data task so a slow upstream
/// still yields whatever it already sent: the completion handler of a failed
/// data task gives you no body, which would hide the exact moment a
/// conversation broke.
final class SSEReceiver: NSObject, URLSessionDataDelegate {

    private let onEvent: (String) -> Void
    private let onFinish: (Error?) -> Void

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var lineBuffer = Data()
    private var finished = false
    private var eventCount = 0
    private let lock = NSLock()

    /// A real reply is tens of events. Thousands means the stream is looping
    /// and should be cut off rather than buffered forever.
    private let eventCap = 5000

    init(onEvent: @escaping (String) -> Void, onFinish: @escaping (Error?) -> Void) {
        self.onEvent = onEvent
        self.onFinish = onFinish
        super.init()
    }

    func start(request: URLRequest, wallClockTimeout: TimeInterval) {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = request.timeoutInterval
        cfg.timeoutIntervalForResource = wallClockTimeout
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData

        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        let t = s.dataTask(with: request)
        task = t
        t.resume()

        // Belt and braces: `timeoutIntervalForResource` covers the normal path,
        // but a stream that keeps dribbling bytes can outlive it.
        DispatchQueue.global().asyncAfter(deadline: .now() + wallClockTimeout) { [weak self] in
            self?.finish(nil, cancelled: true)
        }
    }

    private func finish(_ error: Error?, cancelled: Bool = false) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        lock.unlock()
        if cancelled { task?.cancel() }
        session?.finishTasksAndInvalidate()
        session = nil
        onFinish(error)
    }

    // MARK: URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lineBuffer.append(data)
        // Guard against a single unterminated line growing without bound.
        if lineBuffer.count > 4 * 1024 * 1024 {
            lineBuffer.removeAll()
            return
        }
        drainLines()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        drainLines()
        if let http = task.response as? HTTPURLResponse, http.statusCode != 200 {
            finish(SSEError.httpStatus(http.statusCode))
            return
        }
        finish(error)
    }

    private func drainLines() {
        let nl = Data([0x0A])
        while let r = lineBuffer.range(of: nl) {
            let lineData = lineBuffer.subdata(in: 0..<r.lowerBound)
            lineBuffer.removeSubrange(0..<r.upperBound)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            handle(line: line.trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
        }
    }

    private func handle(line: String) {
        guard !line.isEmpty else { return }
        if line.hasPrefix(":") { return }          // SSE comment / keep-alive
        guard line.hasPrefix("data:") else { return }
        var payload = String(line.dropFirst(5))
        if payload.hasPrefix(" ") { payload.removeFirst() }
        if payload == "[DONE]" {
            finish(nil)
            return
        }
        eventCount += 1
        if eventCount > eventCap {
            finish(nil, cancelled: true)
            return
        }
        onEvent(payload)
    }
}

enum SSEError: LocalizedError {
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return "事件流 HTTP \(code)"
        }
    }
}
