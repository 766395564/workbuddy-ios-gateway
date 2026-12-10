import SwiftUI
import UIKit

// MARK: - pages

enum PanelPage: String, CaseIterable, Identifiable {
    case overview, endpoints, models, logs, selfTest, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:  return "概览"
        case .endpoints: return "接口"
        case .models:    return "模型"
        case .logs:      return "请求记录"
        case .selfTest:  return "自检"
        case .settings:  return "配置"
        }
    }

    var symbol: String {
        switch self {
        case .overview:  return "square.grid.2x2"
        case .endpoints: return "link"
        case .models:    return "cpu"
        case .logs:      return "list.bullet.rectangle"
        case .selfTest:  return "checkmark.seal"
        case .settings:  return "slider.horizontal.3"
        }
    }

    var group: String {
        switch self {
        case .overview, .endpoints, .models: return "核心资源"
        case .logs, .selfTest:               return "观测统计"
        case .settings:                      return "任务与系统"
        }
    }

    static var groups: [(String, [PanelPage])] {
        var order: [String] = []
        var map: [String: [PanelPage]] = [:]
        for p in PanelPage.allCases {
            if map[p.group] == nil { order.append(p.group); map[p.group] = [] }
            map[p.group]?.append(p)
        }
        return order.map { ($0, map[$0] ?? []) }
    }
}

// MARK: - root

struct ContentView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var engine: GatewayEngine
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject var keepAlive: KeepAliveAudio
    @StateObject private var selfTest = SelfTest()

    @State private var page: PanelPage = .overview
    @State private var drawerOpen = false
    @State private var copied = false

    private var drawerWidth: CGFloat {
        let w = UIScreen.main.bounds.width
        return min(272, max(232, w * 0.76))
    }

    /// The drawer ignores the vertical safe area so its background covers the
    /// status bar / Dynamic Island; content still needs to start below them.
    private var topInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes
        guard let win = scenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first else {
            return 47
        }
        return max(win.safeAreaInsets.top, 20)
    }

    private var bottomInset: CGFloat {
        let scenes = UIApplication.shared.connectedScenes
        guard let win = scenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first else { return 20 }
        return max(win.safeAreaInsets.bottom, 8)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // main column
            VStack(spacing: 0) {
                topBar
                Divider().background(Theme.border(scheme))
                ScrollView {
                    VStack(spacing: 12) {
                        pageContent
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .background(Theme.background(scheme))
            }

            // scrim
            if drawerOpen {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false } }
                    .transition(.opacity)
            }

            // drawer
            if drawerOpen {
                sidebar
                    .frame(width: drawerWidth)
                    .ignoresSafeArea(edges: .vertical)
                    .transition(.move(edge: .leading))
                    .gesture(
                        DragGesture(minimumDistance: 18)
                            .onEnded { value in
                                if value.translation.width < -30 {
                                    withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
                                }
                            }
                    )
            }
        }
        .background(Theme.background(scheme).ignoresSafeArea())
        .onAppear {
            if !engine.isRunning { engine.start() }
            if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
        }
        .onChange(of: scenePhase) { phase in
            settings.save()
            if phase == .active {
                if !engine.isRunning { engine.start() }
                if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
            }
        }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { drawerOpen.toggle() }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Theme.muted(scheme))
                    .frame(width: 32, height: 32)
            }

            Text(page.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.foreground(scheme))

            if engine.isRunning {
                Text("运行 \(engine.uptimeText)")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
            }

            Spacer()

            // status dot
            Circle()
                .fill(engine.isRunning ? Theme.success : Theme.danger)
                .frame(width: 7, height: 7)

            Button(action: cycleTheme) {
                Image(systemName: themeSymbol)
                    .font(.system(size: 14))
                    .foregroundColor(Theme.muted(scheme))
                    .frame(width: 32, height: 32)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .background(Theme.background(scheme))
    }

    private var themeSymbol: String {
        switch settings.themeMode {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon"
        }
    }

    private func cycleTheme() {
        switch settings.themeMode {
        case .system: settings.themeMode = .light
        case .light:  settings.themeMode = .dark
        case .dark:   settings.themeMode = .system
        }
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("WorkBuddy 网关")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Text("v0.3.1 · 本地 iOS")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
            }
            .padding(.horizontal, 22)
            .padding(.top, topInset + 10)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(PanelPage.groups, id: \.0) { group, pages in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Theme.muted(scheme))
                                .padding(.horizontal, 14)
                                .padding(.bottom, 3)
                            ForEach(pages) { p in
                                navItem(p)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            Divider().background(Theme.border(scheme))

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.isRunning ? Theme.success : Theme.danger)
                    .frame(width: 6, height: 6)
                Text(engine.isRunning ? "服务正常" : "服务已停")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, bottomInset + 10)
        }
        .frame(maxHeight: .infinity)
        .background(Theme.background(scheme))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.border(scheme)).frame(width: 1)
        }
    }

    private func navItem(_ p: PanelPage) -> some View {
        Button {
            page = p
            withAnimation(.easeOut(duration: 0.18)) { drawerOpen = false }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: p.symbol)
                    .font(.system(size: 13))
                    .frame(width: 18)
                Text(p.title)
                    .font(.system(size: 13, weight: page == p ? .medium : .regular))
                Spacer()
            }
            .foregroundColor(page == p ? Theme.foreground(scheme) : Theme.muted(scheme))
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(page == p ? Theme.surface(scheme) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(page == p ? Theme.border(scheme) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: pages

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .overview:  overviewPage
        case .endpoints: endpointsPage
        case .models:    modelsPage
        case .logs:      logsPage
        case .selfTest:  selfTestPage
        case .settings:  settingsPage
        }
    }

    // 概览
    private var overviewPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack(spacing: 8) {
                    Text("服务状态").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button(action: toggleServer) {
                        Text(engine.isRunning ? "停止" : "启动")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(engine.isRunning ? Theme.surface(scheme) : Theme.accent)
                            .foregroundColor(engine.isRunning ? Theme.danger : .white)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(engine.isRunning ? Theme.border(scheme) : Color.clear, lineWidth: 1)
                            )
                    }
                }

                Divider().background(Theme.border(scheme))

                HStack(spacing: 0) {
                    statCell("运行时长", engine.uptimeText)
                    Divider().frame(height: 30).background(Theme.border(scheme))
                    statCell("请求数", "\(engine.requestCount)")
                    Divider().frame(height: 30).background(Theme.border(scheme))
                    statCell("端口", "\(engine.port)")
                }
                .padding(.vertical, 2)

                if !engine.lastError.isEmpty {
                    Text(engine.lastError)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.danger)
                }
            }

            PanelCard {
                Text("Base URL").font(.system(size: 11)).foregroundColor(Theme.muted(scheme))
                HStack {
                    Text(engine.baseURL)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundColor(Theme.foreground(scheme))
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = engine.baseURL
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                    } label: {
                        Text(copied ? "已复制" : "复制")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.surface(scheme))
                            .foregroundColor(Theme.accent)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Theme.border(scheme), lineWidth: 1))
                    }
                }
                if !engine.lanAddresses.isEmpty {
                    Divider().background(Theme.border(scheme))
                    Text("局域网").font(.system(size: 11)).foregroundColor(Theme.muted(scheme))
                    ForEach(engine.lanAddresses, id: \.self) { ip in
                        Text(verbatim: "http://\(ip):\(engine.port)/v1")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                            .textSelection(.enabled)
                    }
                }
            }

            PanelCard {
                HStack {
                    Text("后台保活").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.keepAliveEnabled },
                        set: { on in
                            settings.keepAliveEnabled = on
                            if on { keepAlive.start() } else { keepAlive.stop() }
                        }
                    )).labelsHidden()
                }
                Text(keepAlive.isActive ? "静音音频循环中，App 可后台常驻" : "未激活，切到后台约 30 秒会被挂起")
                    .font(.system(size: 11))
                    .foregroundColor(keepAlive.isActive ? Theme.success : Theme.muted(scheme))
                if !keepAlive.lastError.isEmpty {
                    Text(keepAlive.lastError).font(.system(size: 10.5)).foregroundColor(Theme.danger)
                }
            }
        }
    }

    private func statCell(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundColor(Theme.foreground(scheme))
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.muted(scheme))
        }
        .frame(maxWidth: .infinity)
    }

    // 接口
    private var endpointsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                Text("本地接口").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                Divider().background(Theme.border(scheme))
                endpointRow("GET", "/healthz", "健康检查")
                endpointRow("GET", "/v1/models", "模型列表")
                endpointRow("POST", "/v1/chat/completions", "对话补全")
                endpointRow("GET", "/", "信息页")
            }

            PanelCard {
                Text("接入方式").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                Divider().background(Theme.border(scheme))
                keyValue("Base URL", engine.baseURL, mono: true)
                keyValue("API Key", "任意值（本地不限）")
                keyValue("协议", "OpenAI 兼容")
            }
        }
    }

    private func endpointRow(_ method: String, _ path: String, _ note: String) -> some View {
        HStack(spacing: 8) {
            Text(method)
                .font(.system(size: 9.5, weight: .bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((method == "GET" ? Theme.success : Theme.accent).opacity(0.14))
                .foregroundColor(method == "GET" ? Theme.success : Theme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            Text(path)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Theme.foreground(scheme))
            Spacer()
            Text(note).font(.system(size: 10.5)).foregroundColor(Theme.muted(scheme))
        }
    }

    // 模型
    private var modelsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack {
                    Text("可用模型").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Text("\(GatewayEngine.availableModels.count) 个")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                }
                Divider().background(Theme.border(scheme))
                ForEach(GatewayEngine.availableModels, id: \.self) { m in
                    HStack {
                        Text(m)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                        Spacer()
                        Text("本地占位")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }
                Text("这一版模型列表是占位；接入上游后会从 WorkBuddy 拉取真实清单。")
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.muted(scheme))
                    .padding(.top, 2)
            }
        }
    }

    // 请求记录
    private var logsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack {
                    Text("请求记录").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button("清空") { engine.clearLogs() }
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accent)
                }
                Divider().background(Theme.border(scheme))
                if engine.logs.isEmpty {
                    Text("暂无请求").font(.system(size: 11)).foregroundColor(Theme.muted(scheme))
                } else {
                    ForEach(Array(engine.logs.suffix(80).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // 自检
    private var selfTestPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack {
                    Text("功能自检").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button {
                        selfTest.run(port: engine.port, keepAlive: keepAlive)
                    } label: {
                        Text(selfTest.isRunning ? "检测中…" : "开始检测")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(selfTest.isRunning ? Theme.surface(scheme) : Theme.accent)
                            .foregroundColor(selfTest.isRunning ? Theme.muted(scheme) : .white)
                            .clipShape(Capsule())
                    }
                    .disabled(selfTest.isRunning)
                }
                Divider().background(Theme.border(scheme))
                ForEach(selfTest.items) { item in
                    HStack(alignment: .top, spacing: 9) {
                        Text(item.state.rawValue)
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 30, alignment: .leading)
                            .foregroundColor(stateColor(item.state))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 12)).foregroundColor(Theme.foreground(scheme))
                            if !item.detail.isEmpty {
                                Text(item.detail)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(Theme.muted(scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    private func stateColor(_ s: SelfTest.State) -> Color {
        switch s {
        case .pass:    return Theme.success
        case .fail:    return Theme.danger
        case .running: return Theme.warning
        case .idle:    return Theme.muted(scheme)
        }
    }

    // 配置
    private var settingsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                Text("外观").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                Divider().background(Theme.border(scheme))
                Picker("", selection: $settings.themeMode) {
                    ForEach(AppSettings.ThemeMode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            PanelCard {
                Text("服务").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                Divider().background(Theme.border(scheme))
                HStack {
                    Text("端口").font(.system(size: 12)).foregroundColor(Theme.muted(scheme))
                    Spacer()
                    TextField("端口", value: Binding(
                        get: { Int(engine.port) },
                        set: { v in
                            if v >= 1024 && v <= 65535 {
                                engine.port = UInt16(v)
                                settings.port = UInt16(v)
                            }
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 76)
                }
                Button {
                    engine.restart()
                } label: {
                    Text("按新端口重启")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Theme.accent.opacity(0.12))
                        .foregroundColor(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            PanelCard {
                Text("关于").font(.system(size: 15, weight: .semibold)).foregroundColor(Theme.foreground(scheme))
                Divider().background(Theme.border(scheme))
                keyValue("版本", "0.3.1")
                keyValue("构建", "TrollStore / adhoc")
                keyValue("仓库", "workbuddy-ios-gateway")
            }
        }
    }

    // MARK: helpers

    private func keyValue(_ k: String, _ v: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).font(.system(size: 12)).foregroundColor(Theme.muted(scheme))
            Spacer(minLength: 10)
            Text(v)
                .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                .foregroundColor(Theme.foreground(scheme))
                .multilineTextAlignment(.trailing)
        }
    }

    private func toggleServer() {
        if engine.isRunning { engine.stop() } else { engine.start() }
    }
}
