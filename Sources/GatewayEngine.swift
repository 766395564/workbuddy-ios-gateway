import Foundation
import Network
import Combine

/// Central state for the gateway: owns the HTTP listener and publishes status.
final class GatewayEngine: ObservableObject {

    @Published var isRunning: Bool = false
    @Published var port: UInt16 = 8787
    @Published var lastError: String = ""
    @Published var logs: [String] = []

    private var server: HTTPServer?

    func start() {
        guard server == nil else { return }
        let s = HTTPServer(port: port)
        s.onLog = { [weak self] line in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.logs.append(line)
                if self.logs.count > 300 { self.logs.removeFirst(self.logs.count - 300) }
            }
        }
        s.onStateChange = { [weak self] running, error in
            DispatchQueue.main.async {
                self?.isRunning = running
                self?.lastError = error
            }
        }
        server = s
        s.start()
    }

    func stop() {
        server?.stop()
        server = nil
        isRunning = false
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.start()
        }
    }

    var baseURL: String { "http://127.0.0.1:\(port)/v1" }
}

/// Minimal HTTP/1.1 server on loopback, built on Network.framework.
/// Handles one request per connection and closes it (no keep-alive).
final class HTTPServer {

    var onLog: ((String) -> Void)?
    var onStateChange: ((Bool, String) -> Void)?

    private let port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "gateway.http", qos: .userInitiated)

    init(port: UInt16) {
        self.port = port
    }

    func start() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredInterfaceType = .loopback

            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                onStateChange?(false, "bad port \(port)")
                return
            }
            let l = try NWListener(using: params, on: nwPort)
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            l.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.onLog?("listening on 127.0.0.1:\(self?.port ?? 0)")
                    self?.onStateChange?(true, "")
                case .failed(let err):
                    self?.onLog?("listener failed: \(err)")
                    self?.onStateChange?(false, "\(err)")
                case .cancelled:
                    self?.onStateChange?(false, "")
                default:
                    break
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            onLog?("start error: \(error)")
            onStateChange?(false, "\(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - connection handling

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        readRequest(conn, buffer: Data())
    }

    private func readRequest(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let error = error {
                self.onLog?("recv error: \(error)")
                conn.cancel()
                return
            }
            var buf = buffer
            if let data = data { buf.append(data) }

            guard let headerEnd = buf.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete {
                    conn.cancel()
                } else {
                    self.readRequest(conn, buffer: buf)
                }
                return
            }

            let headerData = buf.subdata(in: 0..<headerEnd.lowerBound)
            let bodyStart = headerEnd.upperBound
            let headerText = String(data: headerData, encoding: .utf8) ?? ""
            let lines = headerText.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else {
                self.respond(conn, status: 400, body: ["error": "bad request"])
                return
            }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.respond(conn, status: 400, body: ["error": "bad request"])
                return
            }
            let method = String(parts[0]).uppercased()
            let path = String(parts[1])

            var contentLength = 0
            for line in lines.dropFirst() {
                let lower = line.lowercased()
                if lower.hasPrefix("content-length:") {
                    let v = line.split(separator: ":", maxSplits: 1).last?
                        .trimmingCharacters(in: .whitespaces) ?? "0"
                    contentLength = Int(v) ?? 0
                }
            }

            let bodyAvailable = buf.count - bodyStart
            if bodyAvailable < contentLength {
                if isComplete {
                    conn.cancel()
                } else {
                    self.readRequest(conn, buffer: buf)
                }
                return
            }

            let body = buf.subdata(in: bodyStart..<(bodyStart + contentLength))
            self.route(method: method, path: path, body: body, conn: conn)
        }
    }

    // MARK: - routing

    private func route(method: String, path: String, body: Data, conn: NWConnection) {
        let cleanPath = path.split(separator: "?").first.map(String.init) ?? path
        onLog?("\(method) \(cleanPath)")

        switch (method, cleanPath) {
        case ("GET", "/healthz"):
            respond(conn, status: 200, body: [
                "status": "ok",
                "app": "WorkBuddyGateway",
                "version": "0.1.0",
                "mode": "local-ios"
            ])

        case ("GET", "/v1/models"), ("GET", "/models"):
            respond(conn, status: 200, body: [
                "object": "list",
                "data": Self.modelList
            ])

        case ("POST", "/v1/chat/completions"), ("POST", "/chat/completions"):
            handleChat(body: body, conn: conn)

        case ("GET", "/"):
            let html = """
            <html><head><meta charset="utf-8"><title>WorkBuddy Gateway</title></head>
            <body style="font-family:-apple-system;padding:24px">
            <h2>WorkBuddy Gateway</h2>
            <p>服务已启动</p>
            <ul>
            <li><code>GET /healthz</code></li>
            <li><code>GET /v1/models</code></li>
            <li><code>POST /v1/chat/completions</code></li>
            </ul>
            </body></html>
            """
            respondRaw(conn, status: 200, contentType: "text/html; charset=utf-8", body: Data(html.utf8))

        default:
            respond(conn, status: 404, body: ["error": "not found", "path": cleanPath])
        }
    }

    private func handleChat(body: Data, conn: NWConnection) {
        var userText = ""
        var model = "hy4flash-free"
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let m = obj["model"] as? String { model = m }
            if let msgs = obj["messages"] as? [[String: Any]] {
                for m in msgs.reversed() {
                    if let role = m["role"] as? String, role == "user",
                       let content = m["content"] as? String {
                        userText = content
                        break
                    }
                }
            }
        }

        // Stage 1: upstream forwarding not wired yet. Echo proves the pipeline works.
        let reply = "[本地网关已运行] 收到：\(userText)。上游转发将在下一版接入。"
        let payload: [String: Any] = [
            "id": "chatcmpl-local-\(Int(Date().timeIntervalSince1970))",
            "object": "chat.completion",
            "created": Int(Date().timeIntervalSince1970),
            "model": model,
            "choices": [
                [
                    "index": 0,
                    "message": ["role": "assistant", "content": reply],
                    "finish_reason": "stop"
                ]
            ],
            "usage": ["prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0]
        ]
        respondJSON(conn, status: 200, object: payload)
    }

    // MARK: - responses

    private static let modelList: [[String: Any]] = [
        ["id": "hy4flash-free", "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "fast-model", "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "deepseek-v4.1-flash", "object": "model", "owned_by": "workbuddy", "created": 1700000000],
        ["id": "glm-5.2", "object": "model", "owned_by": "workbuddy", "created": 1700000000]
    ]

    private func respond(_ conn: NWConnection, status: Int, body: [String: Any]) {
        respondJSON(conn, status: status, object: body)
    }

    private func respondJSON(_ conn: NWConnection, status: Int, object: Any) {
        let data: Data
        if let d = try? JSONSerialization.data(withJSONObject: object, options: []) {
            data = d
        } else {
            data = Data("{}".utf8)
        }
        respondRaw(conn, status: status, contentType: "application/json", body: data)
    }

    private func respondRaw(_ conn: NWConnection, status: Int, contentType: String, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 500: reason = "Internal Server Error"
        default:  reason = "OK"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
