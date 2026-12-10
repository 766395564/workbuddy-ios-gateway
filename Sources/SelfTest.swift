import Foundation
import Combine

/// Runs a set of on-device checks so we do not have to guess whether the
/// gateway really works on a particular iOS build.
///
/// Each check is something that would silently fail in production:
///   · the listener failing to bind (port taken / sandbox)
///   · loopback HTTP not actually answering
///   · background audio session refusing to activate (keep-alive dead)
final class SelfTest: ObservableObject {

    enum State: String {
        case idle = "—"
        case running = "…"
        case pass = "通过"
        case fail = "失败"
    }

    struct Item: Identifiable {
        let id = UUID()
        let name: String
        var state: State = .idle
        var detail: String = ""
    }

    @Published var items: [Item] = [
        Item(name: "本地端口监听"),
        Item(name: "回环 HTTP 请求"),
        Item(name: "JSON 响应解析"),
        Item(name: "音频会话激活"),
        Item(name: "后台保活运行中")
    ]

    @Published var isRunning = false

    private func set(_ index: Int, _ state: State, _ detail: String) {
        guard index < items.count else { return }
        items[index].state = state
        items[index].detail = detail
    }

    /// - Parameters:
    ///   - port: the port the engine is listening on
    ///   - keepAlive: the shared keep-alive instance
    func run(port: UInt16, keepAlive: KeepAliveAudio) {
        guard !isRunning else { return }
        isRunning = true
        for i in items.indices {
            items[i].state = .idle
            items[i].detail = ""
        }

        // 1. listener
        set(0, .running, "检查中")
        let listening = Self.portIsOpen(port: port)
        set(0, listening ? .pass : .fail, listening ? "127.0.0.1:\(port)" : "端口未开放，服务可能没启动")

        // 2-3. loopback HTTP + JSON
        set(1, .running, "请求中")
        let url = URL(string: "http://127.0.0.1:\(port)/healthz")!
        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }

                if let error = error {
                    self.set(1, .fail, error.localizedDescription)
                    self.set(2, .fail, "未拿到响应")
                } else if let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data {
                    self.set(1, .pass, "HTTP 200，\(data.count) 字节")
                    if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let status = obj["status"] as? String {
                        self.set(2, .pass, "status = \(status)")
                    } else {
                        self.set(2, .fail, "响应不是合法 JSON")
                    }
                } else {
                    let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                    self.set(1, .fail, "HTTP \(code)")
                    self.set(2, .fail, "状态码异常")
                }

                // 4. audio session
                self.set(3, .running, "激活中")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    // 尝试激活一次，验证后台权限是否真的可用
                    keepAlive.start()
                    if keepAlive.isActive {
                        self.set(3, .pass, "AVAudioSession 已激活")
                        self.set(4, .pass, "静音音频循环中")
                    } else {
                        let why = keepAlive.lastError.isEmpty ? "未知原因" : keepAlive.lastError
                        self.set(3, .fail, why)
                        self.set(4, .fail, "保活未生效")
                    }
                    self.isRunning = false
                }
            }
        }.resume()
    }

    /// Try a direct TCP connect to 127.0.0.1:port.
    private static func portIsOpen(port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let result = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                connect(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }
}
