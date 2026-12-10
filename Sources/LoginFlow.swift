import Foundation
import Combine

/// WorkBuddy OAuth device-authorisation login.
///
/// Mirrors the desktop panel's flow exactly (`internal/upstream/login.go`):
///
///     POST {base}/v2/plugin/auth/state?platform=workbuddy
///       → { state, authUrl }
///     user opens authUrl in a browser and signs in (phone / WeChat / QQ)
///     GET  {base}/v2/plugin/auth/token?state=<state>
///       → code 11217 = still waiting, code 0 = tokens + uid
///
/// No PKCE: the state is issued server-side. That is why a plain web view is
/// enough and no custom URL scheme callback is required — the app just polls.
final class LoginFlow: ObservableObject {

    struct Outcome {
        var uid = ""
        var nickname = ""
        var accessToken = ""
        var refreshToken = ""
        var domain = ""
    }

    enum Phase {
        case idle
        case requesting
        case waiting      // authUrl shown, polling
        case success
        case failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var authURL: URL?
    @Published private(set) var state: String = ""
    @Published private(set) var message: String = "点「开始登录」后，在打开的页面里用手机号或微信登录"
    @Published private(set) var outcome: Outcome?

    private var timer: Timer?
    private var pollCount = 0
    private var base: String = "https://www.workbuddy.cn"

    /// Official desktop platform id for the CN realm.
    private let platform = "workbuddy"

    deinit { timer?.invalidate() }

    // MARK: - lifecycle

    func start(base: String = "https://www.workbuddy.cn") {
        stop()
        self.base = base
        phase = .requesting
        message = "正在获取授权地址…"
        outcome = nil

        guard let url = URL(string: base + "/v2/plugin/auth/state?platform=" + platform) else {
            phase = .failed
            message = "地址无效"
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(IdentityProfile.cliUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = Data("{}".utf8)

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error {
                    self.phase = .failed
                    self.message = "网络错误：\(error.localizedDescription)"
                    return
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard let data = data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.phase = .failed
                    self.message = "响应解析失败 HTTP \(status)"
                    return
                }
                let code = (obj["code"] as? NSNumber)?.intValue ?? 0
                guard code == 0 else {
                    self.phase = .failed
                    self.message = "发起授权被拒 code=\(code) \(obj["msg"] as? String ?? "")"
                    return
                }
                let inner = (obj["data"] as? [String: Any]) ?? obj
                let st = inner["state"] as? String ?? obj["state"] as? String ?? ""
                let auth = inner["authUrl"] as? String
                    ?? inner["auth_url"] as? String
                    ?? obj["authUrl"] as? String ?? ""

                guard !st.isEmpty, let authURL = URL(string: auth) else {
                    self.phase = .failed
                    self.message = "授权响应缺少 state 或 authUrl"
                    return
                }

                self.state = st
                self.authURL = authURL
                self.phase = .waiting
                self.message = "已打开授权页，登录完成后会自动收下账号"
                self.startPolling()
            }
        }.resume()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        pollCount = 0
    }

    func reset() {
        stop()
        phase = .idle
        authURL = nil
        state = ""
        outcome = nil
        message = "点「开始登录」后，在打开的页面里用手机号或微信登录"
    }

    // MARK: - polling

    private func startPolling() {
        timer?.invalidate()
        pollCount = 0
        let t = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.pollOnce()
        }
        timer = t
        // First check immediately: a fast login should not wait 3 s.
        pollOnce()
    }

    private func pollOnce() {
        guard phase == .waiting, !state.isEmpty else { return }
        pollCount += 1
        if pollCount > 200 {          // ~10 minutes
            stop()
            phase = .failed
            message = "等待超时，请重新开始"
            return
        }

        guard let url = URL(string: base + "/v2/plugin/auth/token?state="
                             + (state.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? state))
        else { return }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(IdentityProfile.cliUserAgent, forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self, let data = data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

            let code = (obj["code"] as? NSNumber)?.intValue ?? 0
            let msg = obj["msg"] as? String ?? ""

            DispatchQueue.main.async {
                guard self.phase == .waiting else { return }

                // 11217 = authorisation not completed yet; keep waiting quietly.
                if code == 11217 {
                    return
                }
                guard code == 0 else {
                    self.stop()
                    self.phase = .failed
                    self.message = "登录被拒 code=\(code) \(msg)"
                    return
                }

                let inner = (obj["data"] as? [String: Any]) ?? obj
                let access = inner["accessToken"] as? String
                    ?? inner["access_token"] as? String ?? ""
                guard !access.isEmpty else { return }

                var out = Outcome()
                out.accessToken = access
                out.refreshToken = inner["refreshToken"] as? String
                    ?? inner["refresh_token"] as? String ?? ""
                out.uid = inner["uid"] as? String
                    ?? (inner["account"] as? [String: Any])?["uid"] as? String ?? ""
                out.nickname = inner["nickname"] as? String
                    ?? (inner["account"] as? [String: Any])?["nickname"] as? String ?? ""
                out.domain = URL(string: self.base)?.host ?? "www.workbuddy.cn"

                self.stop()
                self.outcome = out
                self.phase = .success
                self.message = "登录成功" + (out.nickname.isEmpty ? "" : " · \(out.nickname)")
            }
        }.resume()
    }
}
