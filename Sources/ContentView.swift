import SwiftUI
import UIKit

// MARK: - pages

enum PanelPage: String, CaseIterable, Identifiable {
    case overview, upstream, endpoints, models, logs, selfTest, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:  return "概览"
        case .upstream:  return "上游"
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
        case .upstream:  return "antenna.radiowaves.left.and.right"
        case .endpoints: return "link"
        case .models:    return "cpu"
        case .logs:      return "list.bullet.rectangle"
        case .selfTest:  return "checkmark.seal"
        case .settings:  return "slider.horizontal.3"
        }
    }

    var group: String {
        switch self {
        case .overview, .upstream, .endpoints, .models: return "核心资源"
        case .logs, .selfTest:                          return "观测统计"
        case .settings:                                 return "任务与系统"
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
    @EnvironmentObject var upstream: UpstreamConfig
    @EnvironmentObject var engine: GatewayEngine
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject var keepAlive: KeepAliveAudio
    @StateObject private var selfTest = SelfTest()

    @State private var page: PanelPage = .overview
    @State private var drawerOpen = false
    @State private var copied = false
    /// Page transition token; bumping it re-runs the entrance animation.
    @State private var pageToken = 0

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
            LiquidBackground(animated: scenePhase == .active)

            // main column
            VStack(spacing: 0) {
                topBar
                Divider().opacity(0.0)
                ScrollView {
                    VStack(spacing: 12) {
                        pageContent
                            .id(pageToken)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 12)),
                                removal: .opacity
                            ))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .background(Color.clear)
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
        .onAppear {
            if !engine.isRunning { engine.start() }
            if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
            if upstream.isConfigured { engine.refreshUpstream() }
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
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { drawerOpen.toggle() }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme).opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(Theme.glassTint(scheme))
                    )
                    .overlay(
                        Circle().strokeBorder(Theme.glassRim(scheme), lineWidth: 1)
                    )
                    .glassPressable()
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 0) {
                Text(page.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                if engine.isRunning {
                    Text("已运行 \(engine.uptimeText)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.muted(scheme))
                }
            }

            Spacer()

            statusDot

            Button(action: cycleTheme) {
                Image(systemName: themeSymbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.foreground(scheme).opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.glassTint(scheme)))
                    .overlay(Circle().strokeBorder(Theme.glassRim(scheme), lineWidth: 1))
                    .glassPressable()
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.glassRim(scheme))
                .frame(height: 0.5)
                .opacity(0.7)
        }
    }

    /// Status light with a soft halo that pulses while the server is up.
    private var statusDot: some View {
        ZStack {
            Circle()
                .fill((engine.isRunning ? Theme.success : Theme.danger).opacity(0.25))
                .frame(width: 18, height: 18)
                .blur(radius: 3)
            Circle()
                .fill(engine.isRunning ? Theme.success : Theme.danger)
                .frame(width: 7, height: 7)
                .shadow(color: engine.isRunning ? Theme.success.opacity(0.7) : .clear, radius: 4)
        }
        .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: engine.requestCount)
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
                Text("v0.4.0 · 本地 iOS")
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
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Theme.glassRim(scheme))
                .frame(width: 0.5)
                .opacity(0.8)
        }
        .shadow(color: Theme.glassShadow(scheme).opacity(0.5), radius: 24, x: 6, y: 0)
    }

    private func navItem(_ p: PanelPage) -> some View {
        Button {
            if page == p {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drawerOpen = false }
                return
            }
            page = p
            pageToken += 1
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { drawerOpen = false }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: p.symbol)
                    .font(.system(size: 13, weight: page == p ? .semibold : .regular))
                    .frame(width: 18)
                Text(p.title)
                    .font(.system(size: 13, weight: page == p ? .medium : .regular))
                Spacer()
                if page == p {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 4, height: 4)
                        .shadow(color: Theme.accent.opacity(0.8), radius: 4)
                }
            }
            .foregroundColor(page == p ? Theme.foreground(scheme) : Theme.muted(scheme))
            .padding(.horizontal, 13)
            .frame(height: 38)
            .background {
                if page == p {
                    RoundedRectangle(cornerRadius: Theme.pillRadius, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.pillRadius, style: .continuous)
                                .strokeBorder(Theme.glassRim(scheme), lineWidth: 1)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.pillRadius, style: .continuous)
                                .fill(Theme.accent.opacity(0.10))
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.pillRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .glassPressable()
    }

    // MARK: pages

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .overview:  overviewPage
        case .upstream:  upstreamPage
        case .endpoints: endpointsPage
        case .models:    modelsPage
        case .logs:      logsPage
        case .selfTest:  selfTestPage
        case .settings:  settingsPage
        }
    }

    // 上游
    private var upstreamPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack(spacing: 8) {
                    Text("上游状态")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    StatusPill(
                        text: engine.upstreamOk ? "可用" : (upstream.isConfigured ? "待验证" : "未配置"),
                        color: engine.upstreamOk ? Theme.success : (upstream.isConfigured ? Theme.warning : Theme.muted(scheme))
                    )
                }
                Text(engine.upstreamStatus)
                    .font(.system(size: 11.5))
                    .foregroundColor(engine.upstreamOk ? Theme.success : Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                Divider().background(Theme.border(scheme))

                Button {
                    upstream.save()
                    engine.refreshUpstream()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 12))
                        Text("测试连接并刷新模型")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.accent.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
                    )
                    .foregroundColor(Theme.accent)
                }
                .buttonStyle(.plain)
                .glassPressable()
            }

            PanelCard(title: "凭据", subtitle: "令牌只存在本机,不会写入仓库") {
                VStack(alignment: .leading, spacing: 10) {
                    fieldRow("上游地址", text: $upstream.baseURL, mono: true, placeholder: "https://work.trae.cn")
                    secureRow("accessToken", text: $upstream.accessToken)
                    secureRow("deviceToken", text: $upstream.deviceToken)
                    fieldRow("userId", text: $upstream.userId, mono: true, placeholder: "可留空")
                }
                Divider().background(Theme.border(scheme))
                HStack(spacing: 6) {
                    Image(systemName: upstream.isConfigured ? "checkmark.shield" : "exclamationmark.shield")
                        .font(.system(size: 11))
                    Text(upstream.statusSummary)
                        .font(.system(size: 11))
                }
                .foregroundColor(upstream.isConfigured ? Theme.success : Theme.warning)
            }

            PanelCard(title: "客户端标识", subtitle: "描述性请求头") {
                VStack(alignment: .leading, spacing: 10) {
                    fieldRow("X-Client-Product", text: $upstream.clientProduct, mono: true, placeholder: "workbuddy")
                    fieldRow("X-Client-Version", text: $upstream.clientVersion, mono: true, placeholder: "1.0.0")
                    fieldRow("X-Client-Platform", text: $upstream.clientPlatform, mono: true, placeholder: "web")
                    fieldRow("X-IDE-Name", text: $upstream.ideName, mono: true, placeholder: "workbuddy")
                }
            }

            PanelCard(title: "对话诊断", subtitle: "最近一次上游事件的原始片段") {
                if engine.lastRawEvents.isEmpty {
                    Text("还没有发起过对话")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                } else {
                    ForEach(Array(engine.lastRawEvents.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func fieldRow(_ label: String, text: Binding<String>, mono: Bool = false, placeholder: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.muted(scheme))
            TextField(placeholder, text: text)
                .font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5))
                .foregroundColor(Theme.foreground(scheme))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.glassRim(scheme), lineWidth: 1)
                )
        }
    }

    private func secureRow(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                Text(UpstreamConfig.mask(text.wrappedValue))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.muted(scheme).opacity(0.8))
            }
            SecureField("粘贴令牌", text: text)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Theme.foreground(scheme))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.glassRim(scheme), lineWidth: 1)
                )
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
                            .background(engine.isRunning ? Theme.glassTint(scheme) : Theme.accent)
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
                            .background(Theme.glassTint(scheme))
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

            PanelCard {
                HStack(spacing: 8) {
                    Text("上游转发")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    StatusPill(
                        text: engine.upstreamOk ? "已连接" : (upstream.isConfigured ? "待验证" : "未配置"),
                        color: engine.upstreamOk ? Theme.success : (upstream.isConfigured ? Theme.warning : Theme.muted(scheme))
                    )
                }
                Text(engine.upstreamStatus)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    page = .upstream
                    pageToken += 1
                } label: {
                    HStack(spacing: 5) {
                        Text("配置上游")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Theme.accent.opacity(0.14))
                    )
                    .foregroundColor(Theme.accent)
                }
                .buttonStyle(.plain)
                .glassPressable()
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
                    Text("\(engine.upstreamModels.count) 个")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                }
                Divider().background(Theme.border(scheme))
                ForEach(engine.upstreamModels, id: \.self) { m in
                    HStack {
                        Text(m)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                        Spacer()
                        Text(engine.upstreamOk ? "上游" : "本地占位")
                            .font(.system(size: 10))
                            .foregroundColor(engine.upstreamOk ? Theme.success : Theme.muted(scheme))
                    }
                }
                Text(engine.upstreamOk
                     ? "列表来自上游 /api/remote/v1/models。"
                     : "这一版是占位列表；到「上游」页配好凭据并测试连接后会换成真实清单。")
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
                            .background(selfTest.isRunning ? Theme.glassTint(scheme) : Theme.accent)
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
                keyValue("版本", "0.4.0")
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
