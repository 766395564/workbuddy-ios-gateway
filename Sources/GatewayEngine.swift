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
            self?.runChat(model: model, messages: messages, reply: reply)
        }
        s.modelProvider = { [weak self] in
            guard let self = self else {
                return GatewayEngine.modelListJSON(GatewayEngine.availableModels)
            }
            return self.openAIModelList()
        }
        s.upstreamConfigured = upstreamConfig.isConfigured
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

    private func openAIModelList() -> [[String: Any]] {
        let ids = upstreamModels.isEmpty ? GatewayEngine.availableModels : upstreamModels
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

    // MARK: - logging

    private func appendLog(_ line: String) {
        logs.append(line)
        if logs.count > logLimit {
            logs.removeFirst(logs.count - logLimit)
        }
    }

    func clearLogs() {
        logs.removeAll()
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
            for line in lines.dropFirst() {
                if line.lowercased().hasPrefix("content-length:") {
                    let v = line.split(separator: ":", maxSplits: 1).last?
                        .trimmingCharacters(in: .whitespaces) ?? "0"
                    contentLength = Int(v) ?? 0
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
            self.route(method: method, path: path, body: body, conn: conn)
        }
    }

    // MARK: routing

    private func route(method: String, path: String, body: Data, conn: NWConnection) {
        let cleanPath = path.split(separator: "?").first.map(String.init) ?? path
        onLog?("\(method) \(cleanPath)")

        if method == "OPTIONS" {
            respondRaw(conn, status: 204, contentType: "text/plain", body: Data())
            return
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
