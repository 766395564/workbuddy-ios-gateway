import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: GatewayEngine
    @Environment(\.colorScheme) private var scheme

    @ObservedObject var keepAlive: KeepAliveAudio
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var selfTest = SelfTest()

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    overviewCard
                    endpointCard
                    keepAliveCard
                    selfTestCard
                    settingsCard
                    logCard
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .background(Theme.background(scheme).edgesIgnoringSafeArea(.all))
            .navigationTitle("WorkBuddy 网关")
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationViewStyle(.stack)
        .onAppear {
            if !engine.isRunning { engine.start() }
            if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                if !engine.isRunning { engine.start() }
                if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
            }
        }
    }

    // MARK: - 概览

    private var overviewCard: some View {
        PanelCard(title: "概览", subtitle: "本地 OpenAI 兼容接口") {
            HStack(spacing: 8) {
                StatusPill(text: engine.isRunning ? "运行中" : "已停止",
                           color: engine.isRunning ? Theme.success : Theme.danger)

                Spacer()

                Button(action: toggleServer) {
                    Text(engine.isRunning ? "停止" : "启动")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(engine.isRunning ? Theme.danger.opacity(0.12) : Theme.accent)
                        .foregroundColor(engine.isRunning ? Theme.danger : .white)
                        .clipShape(Capsule())
                }
            }

            Divider().background(Theme.border(scheme))

            InfoRow(label: "运行时长", value: engine.uptimeText)
            InfoRow(label: "已处理请求", value: "\(engine.requestCount) 次")
            InfoRow(label: "监听端口", value: "\(engine.port)", mono: true)

            if !engine.lastError.isEmpty {
                Text(engine.lastError)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.danger)
                    .padding(.top, 2)
            }
        }
    }

    // MARK: - 接口

    private var endpointCard: some View {
        PanelCard(title: "接口地址", subtitle: "给其他 App 填 Base URL") {
            HStack {
                Text(engine.baseURL)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.foreground(scheme))
                    .textSelection(.enabled)
                Spacer()
                Button {
                    UIPasteboard.general.string = engine.baseURL
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.accent)
                }
            }

            if !engine.lanAddresses.isEmpty {
                Divider().background(Theme.border(scheme))
                Text("局域网可访问")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                ForEach(engine.lanAddresses, id: \.self) { ip in
                    Text("http://\(ip):\(engine.port)/v1")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Theme.foreground(scheme))
                        .textSelection(.enabled)
                }
            }

            Divider().background(Theme.border(scheme))

            endpointRow("GET", "/healthz", "健康检查")
            endpointRow("GET", "/v1/models", "模型列表")
            endpointRow("POST", "/v1/chat/completions", "对话")
        }
    }

    private func endpointRow(_ method: String, _ path: String, _ note: String) -> some View {
        HStack(spacing: 8) {
            Text(method)
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(method == "GET" ? Theme.success.opacity(0.14) : Theme.accent.opacity(0.14))
                .foregroundColor(method == "GET" ? Theme.success : Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(path)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Theme.foreground(scheme))
            Spacer()
            Text(note)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.muted(scheme))
        }
    }

    // MARK: - 保活

    private var keepAliveCard: some View {
        PanelCard(title: "后台保活", subtitle: "用静音音频让 App 不被系统挂起") {
            HStack {
                Text(settings.keepAliveEnabled ? "已开启" : "已关闭")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.foreground(scheme))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { settings.keepAliveEnabled },
                    set: { on in
                        settings.keepAliveEnabled = on
                        if on { keepAlive.start() } else { keepAlive.stop() }
                    }
                ))
                .labelsHidden()
            }

            InfoRow(label: "音频会话",
                    value: keepAlive.isActive ? "活动中" : "未激活")

            if !keepAlive.lastError.isEmpty {
                Text(keepAlive.lastError)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.danger)
            }

            Text("开启后系统会认为你在播放音频，控制中心和灵动岛可能显示播放图标。这是用后台运行权限换来的代价；关闭后 App 切到后台约 30 秒会被挂起，网关随之暂停。")
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 设置

    private var settingsCard: some View {
        PanelCard(title: "设置", subtitle: nil) {
            Text("主题")
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))

            Picker("主题", selection: $settings.themeMode) {
                ForEach(AppSettings.ThemeMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Divider().background(Theme.border(scheme))

            HStack {
                Text("端口")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                TextField("端口", value: Binding(
                    get: { Int(engine.port) },
                    set: { newValue in
                        if newValue >= 1024 && newValue <= 65535 {
                            engine.port = UInt16(newValue)
                            settings.port = UInt16(newValue)
                        }
                    }
                ), format: .number)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 80)
            }

            Button {
                engine.restart()
            } label: {
                Text("按新端口重启服务")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Theme.accent.opacity(0.12))
                    .foregroundColor(Theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - 自检

    private var selfTestCard: some View {
        PanelCard(title: "自检", subtitle: "逐项验证本机功能是否真的可用") {
            Button {
                selfTest.run(port: engine.port, keepAlive: keepAlive)
            } label: {
                Text(selfTest.isRunning ? "检测中…" : "运行自检")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Theme.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .disabled(selfTest.isRunning)

            ForEach(selfTest.items) { item in
                HStack(alignment: .top, spacing: 8) {
                    Text(item.state.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 32)
                        .foregroundColor(stateColor(item.state))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .font(.system(size: 12))
                            .foregroundColor(Theme.foreground(scheme))
                        if !item.detail.isEmpty {
                            Text(item.detail)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(Theme.muted(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                }
            }
        }
    }

    private func stateColor(_ s: SelfTest.State) -> Color {
        switch s {
        case .pass: return Theme.success
        case .fail: return Theme.danger
        case .running: return Theme.warning
        case .idle: return Theme.muted(scheme)
        }
    }

    // MARK: - 日志

    private var logCard: some View {
        PanelCard(title: "请求日志", subtitle: "最近 \(settings.logLimit) 条") {
            HStack {
                Text("\(engine.logs.count) 条")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                Button("清空") { engine.clearLogs() }
                    .font(.system(size: 11))
                    .foregroundColor(Theme.accent)
            }

            if engine.logs.isEmpty {
                Text("暂无请求")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(engine.logs.suffix(60).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: - actions

    private func toggleServer() {
        if engine.isRunning {
            engine.stop()
        } else {
            engine.start()
        }
    }
}
