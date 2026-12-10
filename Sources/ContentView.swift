import SwiftUI
import UIKit

// MARK: - pages

/// Five pages, not seven.
///
/// v0.4.0 shipped with separate 接口 / 模型 screens. On a phone those were two
/// taps for information that belongs next to the thing it describes — endpoint
/// facts now sit under the address card on 概览, and the model list lives on
/// 上游 where the credentials are. Fewer screens, less sideways navigation.
enum PanelPage: String, CaseIterable, Identifiable {
    case overview, accounts, network, upstream
    case usage, logs, runtimeLog
    case points, earn, tasks
    case models, prompt, disguise, keys
    case settings, selfTest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:   return "概览"
        case .accounts:   return "账号池"
        case .network:    return "代理与网络"
        case .upstream:   return "上游配置"
        case .usage:      return "用量"
        case .logs:       return "请求记录"
        case .runtimeLog: return "系统日志"
        case .points:     return "积分构成"
        case .earn:       return "积分获取"
        case .tasks:      return "任务中心"
        case .models:     return "模型与档位"
        case .prompt:     return "提示词"
        case .disguise:   return "身份伪装"
        case .keys:       return "密钥"
        case .settings:   return "设置"
        case .selfTest:   return "自检"
        }
    }

    var symbol: String {
        switch self {
        case .overview:   return "square.grid.2x2"
        case .accounts:   return "person.2"
        case .network:    return "globe.asia.australia"
        case .upstream:   return "antenna.radiowaves.left.and.right"
        case .usage:      return "chart.bar.xaxis"
        case .logs:       return "arrow.left.arrow.right"
        case .runtimeLog: return "text.alignleft"
        case .points:     return "chart.pie"
        case .earn:       return "plus.circle"
        case .tasks:      return "list.bullet.clipboard"
        case .models:     return "square.stack.3d.up"
        case .prompt:     return "text.bubble"
        case .disguise:   return "theatermasks"
        case .keys:       return "key.horizontal"
        case .settings:   return "slider.horizontal.3"
        case .selfTest:   return "checkmark.seal"
        }
    }

    var group: String {
        switch self {
        case .overview, .accounts, .network, .upstream: return "连接"
        case .usage, .logs, .runtimeLog:                return "用量"
        case .points, .earn, .tasks:                    return "积分"
        case .models, .prompt, .disguise, .keys:        return "模型"
        case .settings, .selfTest:                      return "系统"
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
    @EnvironmentObject var accounts: AccountStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @ObservedObject var keepAlive: KeepAliveAudio
    @StateObject private var selfTest = SelfTest()
    /// OAuth device-authorisation login, same flow the desktop panel uses.
    @StateObject private var login = LoginFlow()
    @State private var loginSheetOpen = false
    @State private var showQR = false

    @State private var page: PanelPage = .overview
    @State private var drawerOpen = false
    @State private var copiedLabel: String = ""
    @State private var pageToken = 0
    /// Live horizontal drag used for the drawer; kept separate from the
    /// committed `drawerOpen` so the gesture can be cancelled without a jump.
    @State private var drawerDrag: CGFloat = 0

    // 号池 editor state. `draft` is a detached copy: editing an account must not
    // write through to the store until 保存 is tapped, otherwise 取消 is a lie.
    @State private var editorOpen = false
    @State private var draft = GatewayAccount()
    @State private var editingID: UUID? = nil
    @State private var pendingDelete: GatewayAccount? = nil
    @State private var showSecretHint = false
    @State private var testingID: UUID? = nil

    private var drawerWidth: CGFloat {
        let w = UIScreen.main.bounds.width
        return min(268, max(232, w * 0.76))
    }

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

            VStack(spacing: 0) {
                topBar
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        pageContent
                            .id(pageToken)
                            .transition(.asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 10)),
                                removal: .opacity
                            ))
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, bottomInset + 16)
                }
            }

            if drawerOpen {
                Color.black.opacity(0.34)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { closeDrawer() }
            }

            if drawerOpen {
                sidebar
                    .frame(width: drawerWidth)
                    .offset(x: drawerDrag)
                    .ignoresSafeArea(edges: .vertical)
                    .transition(.move(edge: .leading))
            }
        }
        // Edge swipes.
        //
        // A phone user expects to pull the drawer out of the left edge and to
        // push it back from anywhere. The old build only handled the second
        // case, and only if the drag started inside the drawer, which read as
        // "no back gesture at all". `simultaneousGesture` keeps vertical
        // scrolling working — the horizontal/vertical ratio decides.
        .simultaneousGesture(
            DragGesture(minimumDistance: 18, coordinateSpace: .global)
                .onChanged { value in
                    guard drawerOpen else { return }
                    let dx = value.translation.width
                    drawerDrag = min(0, dx)
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    drawerDrag = 0
                    guard abs(dx) > abs(dy) * 1.4 else { return }

                    if drawerOpen {
                        if dx < -48 || value.predictedEndTranslation.width < -90 {
                            closeDrawer()
                        }
                    } else if value.startLocation.x < 26, dx > 64 {
                        openDrawer()
                    }
                }
        )
        .onAppear {
            // Master switch wins: a disabled gateway must not come back to life
            // just because the app was reopened.
            if settings.gatewayEnabled {
                if settings.autoStart && !engine.isRunning { engine.start() }
                if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
            }
            // A pool entry beats an empty manual config: someone who added an
            // account expects it to be the one in use on next launch.
            if upstream.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               accounts.active != nil {
                accounts.applyActive(to: upstream)
            }
            if upstream.isConfigured { engine.refreshUpstream() }
        }
        .onChange(of: scenePhase) { phase in
            settings.save()
            if phase == .active && settings.gatewayEnabled {
                if settings.autoStart && !engine.isRunning { engine.start() }
                if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
            }
        }
        .sheet(isPresented: $editorOpen) {
            accountEditor
        }
        .sheet(isPresented: $loginSheetOpen) {
            loginSheet
        }
        .alert(item: $pendingDelete) { victim in
            Alert(
                title: Text("删除账号"),
                message: Text("「\(victim.displayName)」会从本机移除，令牌一并删除。"),
                primaryButton: .destructive(Text("删除")) {
                    accounts.remove(id: victim.id)
                    if accounts.activeID != nil {
                        accounts.applyActive(to: upstream)
                        engine.refreshUpstream()
                    }
                },
                secondaryButton: .cancel(Text("取消"))
            )
        }
    }

    private func openDrawer() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { drawerOpen = true }
    }

    private func closeDrawer() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { drawerOpen = false }
    }

    private func goto(_ p: PanelPage) {
        if page != p {
            page = p
            pageToken += 1
        }
        closeDrawer()
        // Account-backed screens refresh on entry. `refreshAccountPanels` keeps
        // a 60 s cooldown, so flipping between them does not spam the upstream.
        switch p {
        case .points, .earn, .tasks, .usage:
            if upstream.isConfigured { engine.refreshAccountPanels() }
        default:
            break
        }
    }

    // MARK: top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                if drawerOpen { closeDrawer() } else { openDrawer() }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme).opacity(0.85))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .glassButton()

            VStack(alignment: .leading, spacing: 0) {
                Text(page.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                if engine.isRunning {
                    Text("已运行 \(engine.uptimeText)")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                }
            }

            Spacer(minLength: 4)

            statusDot

            Button(action: cycleTheme) {
                Image(systemName: themeSymbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.foreground(scheme).opacity(0.8))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .glassButton()
        }
        .padding(.horizontal, 6)
        .frame(height: 54)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.glassRim(scheme))
                .frame(height: 0.5)
                .opacity(0.65)
        }
    }

    private var statusDot: some View {
        ZStack {
            Circle()
                .fill((engine.isRunning ? Theme.success : Theme.danger).opacity(0.28))
                .frame(width: 17, height: 17)
                .blur(radius: 3)
            Circle()
                .fill(engine.isRunning ? Theme.success : Theme.danger)
                .frame(width: 7, height: 7)
                .shadow(color: (engine.isRunning ? Theme.success : Theme.danger).opacity(0.7), radius: 4)
        }
        .frame(width: 26, height: 44)
        .accessibilityLabel(engine.isRunning ? "服务运行中" : "服务已停止")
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
        settings.save()
    }

    // MARK: sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text("WorkBuddy 网关")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Text("v1.6.1 · 本地 iOS")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))
            }
            .padding(.horizontal, 22)
            .padding(.top, topInset + 10)
            .padding(.bottom, 14)

            ScrollView(showsIndicators: false) {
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

            Divider().opacity(0.3)

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.isRunning ? Theme.success : Theme.danger)
                    .frame(width: 6, height: 6)
                Text(engine.isRunning ? "服务正常" : "服务已停")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                Text("一念花开")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.muted(scheme).opacity(0.8))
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
        .shadow(color: Theme.glassShadow(scheme).opacity(0.6), radius: 26, x: 8, y: 0)
    }

    private func navItem(_ p: PanelPage) -> some View {
        Button {
            goto(p)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: p.symbol)
                    .font(.system(size: 13, weight: page == p ? .semibold : .regular))
                    .frame(width: 20)
                Text(p.title)
                    .font(.system(size: 13.5, weight: page == p ? .medium : .regular))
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
            .frame(height: 42)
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
        .glassButton()
    }

    // MARK: pages

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .overview:   overviewPage
        case .accounts:   accountsPage
        case .network:    NetworkPage()
        case .upstream:   upstreamPage
        case .usage:      UsagePage()
        case .logs:       logsPage
        case .runtimeLog: RuntimeLogPage()
        case .points:     PointsPage()
        case .earn:       EarnPage()
        case .tasks:      TasksPage()
        case .models:     ModelsPage()
        case .prompt:     PromptPage()
        case .disguise:   DisguisePage()
        case .keys:       KeysPage()
        case .settings:   settingsPage
        case .selfTest:   selfTestPage
        }
    }

    // MARK: 概览

    private var overviewPage: some View {
        VStack(spacing: 12) {
            // 总开关。放在最顶部且字号最大，因为它是"这个 App 现在到底在不在
            // 工作"的唯一权威答案。关掉 = 监听停 + 保活停 + 不再发上游请求。
            PanelCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(settings.gatewayEnabled ? "网关已启用" : "网关已关闭")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(settings.gatewayEnabled
                                             ? Theme.foreground(scheme)
                                             : Theme.muted(scheme))
                        Text(settings.gatewayEnabled
                             ? "服务在监听，客户端可以连接"
                             : "监听已停、保活已停，不消耗电量")
                            .font(.system(size: 12))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { settings.gatewayEnabled },
                        set: { setGatewayEnabled($0) }
                    ))
                    .labelsHidden()
                    .scaleEffect(1.1)
                }

                if settings.gatewayEnabled {
                    GlassDivider()
                    HStack(spacing: 7) {
                        Circle()
                            .fill(engine.isRunning ? Theme.success : Theme.warning)
                            .frame(width: 6, height: 6)
                        Text(engine.isRunning ? "运行中 \(engine.uptimeText)" : "启动中…")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.muted(scheme))
                        Spacer()
                        Text(":\(engine.appliedPort)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                        if keepAlive.isActive {
                            TagChip(text: "保活", color: Theme.teal)
                        }
                    }
                }
            }

            PanelCard {
                HStack(spacing: 8) {
                    Text("服务状态")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button(action: toggleServer) {
                        Text(engine.isRunning ? "停止" : "启动")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(engine.isRunning ? Theme.glassTint(scheme) : Theme.accent)
                            )
                            .overlay(
                                // Both branches must be the same type: `Theme.glassRim`
                                // returns a LinearGradient, and mixing that with
                                // Color.clear in a ternary needs AnyShapeStyle, which
                                // is iOS 16+. A flat border colour keeps iOS 15 happy.
                                Capsule().strokeBorder(
                                    engine.isRunning ? Theme.border(scheme) : Color.clear,
                                    lineWidth: 1
                                )
                            )
                            .foregroundColor(engine.isRunning ? Theme.danger : .white)
                    }
                    .glassButton()
                }

                Divider().opacity(0.3)

                HStack(spacing: 0) {
                    statCell("运行时长", engine.uptimeText)
                    Divider().frame(height: 32).opacity(0.3)
                    statCell("请求数", "\(engine.requestCount)")
                    Divider().frame(height: 32).opacity(0.3)
                    statCell("端口", "\(engine.appliedPort)")
                }

                if !engine.lastError.isEmpty {
                    Text(engine.lastError)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.danger)
                }
            }

            PanelCard {
                Text("Base URL")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))
                HStack(spacing: 8) {
                    Text(engine.baseURL)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(Theme.foreground(scheme))
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    copyButton(engine.baseURL, tag: "local")
                }

                if let first = engine.lanAddresses.first {
                    Divider().opacity(0.3)
                    Text("局域网 · 手机连同一 WiFi 时用这个")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.muted(scheme))
                    HStack(spacing: 8) {
                        Text("http://\(first):\(engine.appliedPort)/v1")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        copyButton("http://\(first):\(engine.appliedPort)/v1", tag: "lan")
                    }
                }

                Divider().opacity(0.3)
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("OpenAI 兼容 · API Key 任意值 · /v1/models · /v1/chat/completions")
                        .font(.system(size: 11))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(Theme.muted(scheme))
            }

            PanelCard {
                Button {
                    goto(.upstream)
                } label: {
                    HStack(spacing: 8) {
                        Text("上游转发")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Theme.foreground(scheme))
                        Spacer()
                        StatusPill(
                            text: engine.upstreamOk ? "已连接"
                                : (upstream.isConfigured ? "待验证" : "未配置"),
                            color: engine.upstreamOk ? Theme.success
                                : (upstream.isConfigured ? Theme.warning : Theme.muted(scheme))
                        )
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.muted(scheme))
                    }
                    .contentShape(Rectangle())
                }
                .glassButton()

                Text(engine.upstreamStatus)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            PanelCard {
                HStack {
                    Text("后台保活")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.keepAliveEnabled },
                        set: { on in
                            settings.keepAliveEnabled = on
                            settings.save()
                            if on { keepAlive.start() } else { keepAlive.stop() }
                        }
                    )).labelsHidden()
                }
                Text(keepAlive.isActive
                     ? "静音音频循环中，App 可后台常驻"
                     : "未激活，切到后台约 30 秒会被挂起")
                    .font(.system(size: 11.5))
                    .foregroundColor(keepAlive.isActive ? Theme.success : Theme.muted(scheme))
                if !keepAlive.lastError.isEmpty {
                    Text(keepAlive.lastError)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.danger)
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
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))
        }
        .frame(maxWidth: .infinity)
    }

    private func copyButton(_ text: String, tag: String) -> some View {
        Button {
            UIPasteboard.general.string = text
            copiedLabel = tag
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if copiedLabel == tag { copiedLabel = "" }
            }
        } label: {
            Text(copiedLabel == tag ? "已复制" : "复制")
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                .foregroundColor(Theme.accent)
        }
        .glassButton()
    }

    // MARK: 号池

    private var accountsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack(spacing: 8) {
                    Text("账号池")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    StatusPill(
                        text: accounts.accounts.isEmpty
                            ? "空"
                            : "\(accounts.enabledCount)/\(accounts.accounts.count) 启用",
                        color: accounts.accounts.isEmpty ? Theme.muted(scheme) : Theme.success
                    )
                }

                Text(accounts.summary)
                    .font(.system(size: 12))
                    .foregroundColor(accounts.active == nil ? Theme.muted(scheme) : Theme.success)
                    .fixedSize(horizontal: false, vertical: true)

                Menu {
                    Button {
                        startLogin(qr: false)
                    } label: {
                        Label("浏览器登录（推荐）", systemImage: "safari")
                    }
                    Button {
                        startLogin(qr: true)
                    } label: {
                        Label("扫码登录", systemImage: "qrcode")
                    }
                    Button {
                        startAdding()
                    } label: {
                        Label("手动填写令牌", systemImage: "keyboard")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 13.5))
                        Text("添加账号")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.accent.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.accent.opacity(0.3), lineWidth: 1)
                    )
                    .foregroundColor(Theme.accent)
                }
                .glassButton()
            }

            if accounts.accounts.isEmpty {
                PanelCard {
                    Text("还没有账号")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Theme.foreground(scheme))
                    Text("点上面的「添加账号」，填入你自己账号的 accessToken 与 deviceToken。凭据只落在本机的 UserDefaults 里，不进仓库、不上传。")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(accounts.accounts) { a in
                    accountRow(a)
                }
            }

            PanelCard {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("号池只是在你自己的几个账号之间切换")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundColor(Theme.foreground(scheme))

                Text("它不会生成身份、不改设备指纹、不把同一个账号伪装成多台设备。切换只影响本地网关用哪套令牌转发。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accountRow(_ a: GatewayAccount) -> some View {
        let isActive = accounts.activeID == a.id
        return PanelCard {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(a.enabled
                          ? (isActive ? Theme.success : Theme.accent)
                          : Theme.muted(scheme).opacity(0.45))
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(a.displayName)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(Theme.foreground(scheme))
                            .lineLimit(1)
                        if isActive {
                            Text("当前")
                                .font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.success.opacity(0.18)))
                                .foregroundColor(Theme.success)
                        }
                    }

                    Text("\(a.hostLabel) · \(UpstreamConfig.mask(a.accessToken))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(Theme.muted(scheme))
                        .lineLimit(1)

                    if !a.isComplete {
                        Text("缺 deviceToken，上游大概率回 401")
                            .font(.system(size: 10))
                            .foregroundColor(Theme.warning)
                    } else if !a.lastStatus.isEmpty {
                        Text(a.lastStatus)
                            .font(.system(size: 10))
                            .foregroundColor(a.lastStatus.hasPrefix("正常") ? Theme.success : Theme.muted(scheme))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 4)

                Toggle("", isOn: Binding(
                    get: { accounts.account(id: a.id)?.enabled ?? a.enabled },
                    set: { on in setAccountEnabled(a, on) }
                ))
                .labelsHidden()
                .scaleEffect(0.82)
            }

            HStack(spacing: 8) {
                Button {
                    useAccount(a)
                } label: {
                    Text(isActive ? "使用中" : "设为当前")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(
                            isActive ? Theme.success.opacity(0.14) : Theme.accent.opacity(0.14)
                        ))
                        .foregroundColor(isActive ? Theme.success : Theme.accent)
                }
                .disabled(isActive || !a.enabled)
                .glassButton()

                Button {
                    startEditing(a)
                } label: {
                    Text("编辑")
                        .font(.system(size: 12))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.glassTint(scheme)))
                        .foregroundColor(Theme.foreground(scheme).opacity(0.85))
                }
                .glassButton()

                Button {
                    testAccount(a)
                } label: {
                    Text(testingID == a.id ? "测试中…" : "测试")
                        .font(.system(size: 12))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.glassTint(scheme)))
                        .foregroundColor(testingID == a.id ? Theme.muted(scheme) : Theme.foreground(scheme).opacity(0.85))
                }
                .disabled(testingID != nil || !a.isComplete)
                .glassButton()

                Spacer()

                Button {
                    pendingDelete = a
                } label: {
                    Text("删除")
                        .font(.system(size: 12))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundColor(Theme.danger)
                }
                .glassButton()
            }
        }
    }

    // MARK: 号池 editor

    private var accountEditor: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消") { closeEditor() }
                    .font(.system(size: 14))
                    .foregroundColor(Theme.muted(scheme))

                Spacer()

                Text(editingID == nil ? "添加账号" : "编辑账号")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))

                Spacer()

                Button("保存") { commitDraft() }
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(canSaveDraft ? Theme.accent : Theme.muted(scheme))
                    .disabled(!canSaveDraft)
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .background(.ultraThinMaterial)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.glassRim(scheme)).frame(height: 0.5).opacity(0.6)
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    PanelCard {
                        Text("这个账号是谁")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.foreground(scheme))
                        fieldRow("备注名", text: $draft.label, placeholder: "例如：主号 / 备用")
                        fieldRow("上游地址", text: $draft.baseURL, mono: true, placeholder: "https://www.workbuddy.cn")
                    }

                    PanelCard {
                        Text("凭据")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.foreground(scheme))
                        Text("只存本机。两段都要填，上游只认 Bearer 会回 401。")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)

                        secureRow("accessToken", text: $draft.accessToken)
                        secureRow("deviceToken", text: $draft.deviceToken)
                        fieldRow("userId（可选）", text: $draft.userId, mono: true, placeholder: "X-User-Id")
                    }

                    PanelCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("启用")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(Theme.foreground(scheme))
                                Text("停用的账号不会参与切换")
                                    .font(.system(size: 11))
                                    .foregroundColor(Theme.muted(scheme))
                            }
                            Spacer()
                            Toggle("", isOn: $draft.enabled).labelsHidden()
                        }
                    }

                    Button {
                        showSecretHint.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: showSecretHint ? "eye.slash" : "eye")
                                .font(.system(size: 11.5))
                            Text(showSecretHint ? "隐藏令牌长度" : "查看令牌长度")
                                .font(.system(size: 11.5))
                        }
                        .foregroundColor(Theme.muted(scheme))
                    }
                    .glassButton()

                    if showSecretHint {
                        Text("accessToken \(draft.accessToken.count) 字符 · deviceToken \(draft.deviceToken.count) 字符")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }
                .padding(14)
                .padding(.bottom, bottomInset)
            }
        }
        .background(Theme.background(scheme).ignoresSafeArea())
    }

    // MARK: 登录（OAuth 设备授权）

    private var loginTint: Color {
        switch login.phase {
        case .idle, .requesting: return Theme.accent
        case .waiting:           return Theme.warning
        case .success:           return Theme.success
        case .failed:            return Theme.danger
        }
    }

    private var loginSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Button("关闭") { closeLogin() }
                    .font(.system(size: 14))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                Text("登录 WorkBuddy")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Spacer()
                Text("关闭").font(.system(size: 14)).opacity(0)
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(.ultraThinMaterial)

            HStack(spacing: 6) {
                Circle()
                    .fill(loginTint)
                    .frame(width: 6, height: 6)
                Text(login.message)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if login.phase == .waiting {
                    Button {
                        showQR.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showQR ? "safari" : "qrcode")
                                .font(.system(size: 10, weight: .semibold))
                            Text(showQR ? "网页登录" : "二维码")
                                .font(.system(size: 11))
                        }
                        .foregroundColor(Theme.accent)
                    }
                    .glassButton()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Theme.glassTint(scheme))

            loginContent
        }
        .background(Theme.background(scheme).ignoresSafeArea())
    }

    @ViewBuilder
    private var loginContent: some View {
        switch login.phase {
        case .idle, .requesting:
            VStack(spacing: 14) {
                ProgressView()
                Text(login.phase == .requesting ? "正在获取授权地址…" : "准备中")
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.muted(scheme))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .waiting:
            if let url = login.authURL {
                if showQR {
                    qrPanel(url)
                } else {
                    SafariView(url: url)
                }
            } else {
                Color.clear
            }

        case .success:
            VStack(spacing: 14) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 42, weight: .light))
                    .foregroundColor(Theme.success)
                Text("登录成功")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                if let out = login.outcome {
                    VStack(spacing: 3) {
                        if !out.nickname.isEmpty {
                            Text(out.nickname)
                                .font(.system(size: 13.5))
                                .foregroundColor(Theme.foreground(scheme))
                        }
                        Text(out.domain)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }
                Button { saveLogin() } label: {
                    ActionCapsule(text: "保存到号池", symbol: "tray.and.arrow.down.fill")
                }
                .glassButton()
                .padding(.top, 4)
                Text("保存后会自动设为当前账号并立即验证连通性")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.faint(scheme))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed:
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 38, weight: .light))
                    .foregroundColor(Theme.warning)
                Text("登录没有完成")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Text(login.message)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.muted(scheme))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                Button { startLogin(qr: false) } label: {
                    ActionCapsule(text: "重新登录", symbol: "arrow.clockwise")
                }
                .glassButton()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func qrPanel(_ url: URL) -> some View {
        VStack(spacing: 14) {
            QRCodeView(text: url.absoluteString)
                .frame(maxWidth: 250, maxHeight: 250)

            Text("用微信或相机扫这个码，同样能完成登录")
                .font(.system(size: 12))
                .foregroundColor(Theme.muted(scheme))

            GlassDivider()
                .padding(.horizontal, 30)

            Text(url.absoluteString)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(Theme.faint(scheme))
                .lineLimit(3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Spacer(minLength: 0)
        }
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background(scheme).ignoresSafeArea())
    }

    private func startLogin(qr: Bool) {
        showQR = qr
        login.start(base: upstream.baseURL.isEmpty ? "https://www.workbuddy.cn" : upstream.baseURL)
        loginSheetOpen = true
    }

    private func closeLogin() {
        login.stop()
        loginSheetOpen = false
    }

    private func saveLogin() {
        guard let out = login.outcome else { return }
        var a = GatewayAccount()
        a.label = out.nickname.isEmpty ? "WorkBuddy 账号" : out.nickname
        a.baseURL = "https://" + out.domain
        a.accessToken = out.accessToken
        a.deviceToken = ""
        a.userId = out.uid
        accounts.add(a)
        if let last = accounts.accounts.last {
            accounts.setActive(last.id)
        }
        accounts.applyActive(to: upstream)
        engine.refreshUpstream()
        login.reset()
        loginSheetOpen = false
    }

    private var canSaveDraft: Bool {
        !draft.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func startAdding() {
        draft = GatewayAccount(baseURL: upstream.baseURL.isEmpty ? "https://www.workbuddy.cn" : upstream.baseURL)
        editingID = nil
        showSecretHint = false
        editorOpen = true
    }

    private func startEditing(_ a: GatewayAccount) {
        draft = a
        editingID = a.id
        showSecretHint = false
        editorOpen = true
    }

    private func closeEditor() {
        editorOpen = false
        editingID = nil
    }

    private func commitDraft() {
        var a = draft
        a.baseURL = a.normalizedBaseURL
        if let id = editingID {
            a.id = id
            accounts.update(a)
        } else {
            accounts.add(a)
        }
        // Adding or editing the active account must reach the gateway at once;
        // anything else waits until the user picks it.
        if accounts.activeID == a.id {
            accounts.applyActive(to: upstream)
            engine.refreshUpstream()
        }
        closeEditor()
    }

    private func useAccount(_ a: GatewayAccount) {
        accounts.setActive(a.id)
        accounts.applyActive(to: upstream)
        engine.refreshUpstream()
    }

    /// Probe this one account and write the verdict back onto it.
    ///
    /// Deliberately does not change which account is active — checking a backup
    /// token must not silently switch the gateway away from a working one.
    private func testAccount(_ a: GatewayAccount) {
        testingID = a.id
        engine.probeAccount(
            baseURL: a.normalizedBaseURL,
            accessToken: a.accessToken,
            deviceToken: a.deviceToken,
            userId: a.userId
        ) { ok, summary in
            testingID = nil
            accounts.markChecked(id: a.id, status: (ok ? "正常 · " : "失败 · ") + summary)
        }
    }

    private func setAccountEnabled(_ a: GatewayAccount, _ on: Bool) {
        accounts.setEnabled(on, id: a.id)
        // Enabling/disabling can change which account is active (disabling the
        // active one promotes the next enabled account), so always re-push.
        accounts.applyActive(to: upstream)
        engine.refreshUpstream()
    }

    // MARK: 上游

    private var upstreamPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack(spacing: 8) {
                    Text("连接状态")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    StatusPill(
                        text: engine.upstreamOk ? "可用"
                            : (upstream.isConfigured ? "待验证" : "未配置"),
                        color: engine.upstreamOk ? Theme.success
                            : (upstream.isConfigured ? Theme.warning : Theme.muted(scheme))
                    )
                }
                Text(engine.upstreamStatus)
                    .font(.system(size: 12))
                    .foregroundColor(engine.upstreamOk ? Theme.success : Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    upstream.save()
                    engine.refreshUpstream()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 13.5))
                        Text("测试连接")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.accent.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.accent.opacity(0.3), lineWidth: 1)
                    )
                    .foregroundColor(Theme.accent)
                }
                .glassButton()
            }

            PanelCard {
                Text("凭据")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Text("只存本机，不进仓库")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))

                Divider().opacity(0.3)

                fieldRow("上游地址", text: $upstream.baseURL, mono: true, placeholder: "https://www.workbuddy.cn")
                secureRow("accessToken", text: $upstream.accessToken)
                secureRow("deviceToken", text: $upstream.deviceToken)

                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: upstream.isConfigured ? "checkmark.shield" : "exclamationmark.shield")
                            .font(.system(size: 11))
                        Text(upstream.statusSummary)
                            .font(.system(size: 11.5))
                    }
                    .foregroundColor(upstream.isConfigured ? Theme.success : Theme.warning)

                    Spacer()

                    Button {
                        upstream.save()
                        engine.refreshUpstream()
                    } label: {
                        Text("保存")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.accent.opacity(0.16)))
                            .foregroundColor(Theme.accent)
                    }
                    .glassButton()
                }
            }

            PanelCard {
                HStack(spacing: 8) {
                    Text("模型")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Text(engine.upstreamOk ? "上游 \(engine.upstreamModels.count) 个" : "占位")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.muted(scheme))
                }

                Divider().opacity(0.3)

                ForEach(Array(engine.upstreamModels.prefix(8)), id: \.self) { m in
                    HStack {
                        Text(m)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                        Spacer()
                        Text(engine.upstreamOk ? "上游" : "占位")
                            .font(.system(size: 10))
                            .foregroundColor(engine.upstreamOk ? Theme.success : Theme.muted(scheme))
                    }
                }

                if !engine.upstreamOk {
                    Text("配好凭据并测试连接后，这里换成真实清单。")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                }
            }

            // Raw events are diagnostics, not everyday content — folded away so
            // the page stays readable.
            PanelCard {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        if engine.lastRawEvents.isEmpty {
                            Text("还没有发起过对话")
                                .font(.system(size: 11.5))
                                .foregroundColor(Theme.muted(scheme))
                        } else {
                            ForEach(Array(engine.lastRawEvents.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundColor(Theme.muted(scheme))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("原始事件")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Theme.foreground(scheme))
                }
                .accentColor(Theme.accent)
            }
        }
    }

    private func fieldRow(_ label: String, text: Binding<String>, mono: Bool = false, placeholder: String = "") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))
            TextField(placeholder, text: text)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13))
                .foregroundColor(Theme.foreground(scheme))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 11)
                .padding(.vertical, 10)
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
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                Spacer()
                Text(UpstreamConfig.mask(text.wrappedValue))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.muted(scheme).opacity(0.85))
            }
            SecureField("粘贴令牌", text: text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(Theme.foreground(scheme))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 11)
                .padding(.vertical, 10)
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

    // MARK: 记录

    private var logsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack {
                    Text("请求记录")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button("清空") { engine.clearLogs() }
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.accent)
                        .glassButton()
                }
                Divider().opacity(0.3)
                if engine.logs.isEmpty {
                    Text("暂无请求")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.muted(scheme))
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

    // MARK: 自检

    private var selfTestPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                HStack {
                    Text("功能自检")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    Button {
                        selfTest.run(port: engine.appliedPort, keepAlive: keepAlive)
                    } label: {
                        Text(selfTest.isRunning ? "检测中…" : "开始检测")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(selfTest.isRunning ? Theme.glassTint(scheme) : Theme.accent)
                            )
                            .foregroundColor(selfTest.isRunning ? Theme.muted(scheme) : .white)
                    }
                    .disabled(selfTest.isRunning)
                    .glassButton()
                }
                Divider().opacity(0.3)
                ForEach(selfTest.items) { item in
                    HStack(alignment: .top, spacing: 9) {
                        Text(item.state.rawValue)
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 32, alignment: .leading)
                            .foregroundColor(stateColor(item.state))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.system(size: 13))
                                .foregroundColor(Theme.foreground(scheme))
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

    // MARK: 设置

    /// Every switch here owns a real behaviour, not just a stored flag:
    ///
    /// - 外观      → repaints immediately (preferredColorScheme is driven by it)
    /// - 自动启动   → decides whether onAppear/scenePhase starts the listener
    /// - 端口      → edits the intent; 应用并重启 is what rebinds it
    /// - 日志条数   → trims the ring buffer the moment it changes
    /// - 后台保活   → starts/stops the silent audio loop
    /// - 上游凭据   → read-only summary of what the pool selected
    private var settingsPage: some View {
        VStack(spacing: 12) {
            PanelCard {
                Text("外观")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Divider().opacity(0.3)
                Picker("", selection: Binding(
                    get: { settings.themeMode },
                    set: { settings.themeMode = $0; settings.save() }
                )) {
                    ForEach(AppSettings.ThemeMode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("切换立即生效")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
            }

            PanelCard {
                Text("服务")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Divider().opacity(0.3)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启动时自动开服务")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(settings.autoStart ? "进 App 即监听" : "需要手动点「启动」")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.autoStart },
                        set: { on in
                            settings.autoStart = on
                            settings.save()
                            if on && !engine.isRunning { engine.start() }
                        }
                    )).labelsHidden()
                }

                Divider().opacity(0.3)

                HStack {
                    Text("端口")
                        .font(.system(size: 13.5))
                        .foregroundColor(Theme.muted(scheme))
                    Spacer()
                    TextField("端口", value: Binding(
                        get: { Int(engine.port) },
                        set: { v in
                            guard v >= 1024 && v <= 65535 else { return }
                            engine.port = UInt16(v)
                            settings.port = UInt16(v)
                            settings.save()
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 84)
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.isRunning ? Theme.success : Theme.muted(scheme).opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(engine.isRunning
                         ? "正在监听 \(engine.appliedPort)"
                         : "服务未运行")
                        .font(.system(size: 11))
                        .foregroundColor(engine.isRunning ? Theme.success : Theme.muted(scheme))
                    Spacer()
                    if engine.portNeedsRestart {
                        Text("待生效 \(engine.port)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Theme.warning)
                    }
                }

                Button {
                    engine.restart()
                } label: {
                    Text(engine.portNeedsRestart ? "应用并重启" : "按当前端口重启")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(engine.portNeedsRestart
                                      ? Theme.accent.opacity(0.18)
                                      : Theme.glassTint(scheme))
                        )
                        .foregroundColor(engine.portNeedsRestart ? Theme.accent : Theme.muted(scheme))
                }
                .glassButton()

                Divider().opacity(0.3)

                HStack {
                    Text("日志条数")
                        .font(.system(size: 13.5))
                        .foregroundColor(Theme.muted(scheme))
                    Spacer()
                    TextField("条数", value: Binding(
                        get: { settings.logLimit },
                        set: { v in
                            let clamped = max(20, min(5000, v))
                            settings.logLimit = clamped
                            settings.save()
                            engine.setLogLimit(clamped)
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 84)
                }
                Text("保留最近 \(engine.logLimit) 条 · 改动立即裁剪，无需重启")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))

                GlassDivider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("请求超时（秒）")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.muted(scheme))
                        Text("普通上游调用，10–600")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.faint(scheme))
                    }
                    Spacer()
                    TextField("秒", value: Binding(
                        get: { Int(upstream.requestTimeout) },
                        set: { v in
                            upstream.requestTimeout = Double(max(10, min(600, v)))
                            upstream.save()
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 84)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("流超时（秒）")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.muted(scheme))
                        Text("一轮完整对话，30–900")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.faint(scheme))
                    }
                    Spacer()
                    TextField("秒", value: Binding(
                        get: { Int(upstream.streamTimeout) },
                        set: { v in
                            upstream.streamTimeout = Double(max(30, min(900, v)))
                            upstream.save()
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 84)
                }
            }

            PanelCard {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("后台保活")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(keepAlive.isActive
                             ? "静音音频循环中，可后台常驻"
                             : "未激活，切后台约 30 秒被挂起")
                            .font(.system(size: 11))
                            .foregroundColor(keepAlive.isActive ? Theme.success : Theme.muted(scheme))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.keepAliveEnabled },
                        set: { on in
                            settings.keepAliveEnabled = on
                            settings.save()
                            if on { keepAlive.start() } else { keepAlive.stop() }
                        }
                    )).labelsHidden()
                }
                if !keepAlive.lastError.isEmpty {
                    Text(keepAlive.lastError)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.danger)
                }
            }

            PanelCard {
                HStack(spacing: 8) {
                    Text("上游凭据")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.foreground(scheme))
                    Spacer()
                    StatusPill(
                        text: upstream.isConfigured ? "已配置" : "未配置",
                        color: upstream.isConfigured ? Theme.success : Theme.warning
                    )
                }
                Divider().opacity(0.3)
                keyValue("来源", upstreamSource)
                keyValue("地址", upstream.baseURL, mono: true)
                keyValue("accessToken", UpstreamConfig.mask(upstream.accessToken), mono: true)
                keyValue("deviceToken", UpstreamConfig.mask(upstream.deviceToken), mono: true)

                HStack(spacing: 8) {
                    Button {
                        goto(.accounts)
                    } label: {
                        Text("管理号池")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.accent.opacity(0.16)))
                            .foregroundColor(Theme.accent)
                    }
                    .glassButton()

                    Button {
                        goto(.upstream)
                    } label: {
                        Text("手动编辑")
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.glassTint(scheme)))
                            .foregroundColor(Theme.foreground(scheme).opacity(0.85))
                    }
                    .glassButton()

                    Spacer()
                }
            }

            PanelCard(title: "诊断", icon: "stethoscope") {
                Text("出问题时把日志导出给开发者，文件开头会带上版本、服务状态和上游状态。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        goto(.runtimeLog)
                    } label: {
                        ActionCapsule(text: "去系统日志", symbol: "text.alignleft", prominent: true)
                    }
                    .glassButton()

                    Button {
                        goto(.selfTest)
                    } label: {
                        ActionCapsule(text: "自检", symbol: "checkmark.seal", prominent: false)
                    }
                    .glassButton()
                }

                GlassDivider()

                InfoRow(label: "日志条数", value: "\(engine.logs.count) 条")
                InfoRow(label: "保留窗口", value: "最近 \(GatewayEngine.logRetentionDays) 天")
                InfoRow(label: "服务", value: engine.isRunning ? "运行中 · :\(engine.appliedPort)" : "未运行")
            }

            PanelCard {
                Text("关于")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Divider().opacity(0.3)
                keyValue("版本", "1.6.1")
                keyValue("作者", "一念花开")
                keyValue("构建", "TrollStore / adhoc")
                keyValue("仓库", "workbuddy-ios-gateway")
                keyValue("账号", "\(accounts.accounts.count) 个 · \(accounts.enabledCount) 启用")
            }
        }
    }

    // MARK: helpers

    /// Where the live credentials came from. Comparing against the pool entry
    /// matters: after a manual edit on 上游, claiming "号池 · 主号" would be a lie.
    private var upstreamSource: String {
        let token = upstream.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty { return "未配置" }
        if let a = accounts.active,
           a.accessToken == upstream.accessToken,
           a.deviceToken == upstream.deviceToken {
            return "号池 · \(a.displayName)"
        }
        return "手动填写"
    }

    private func keyValue(_ k: String, _ v: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k)
                .font(.system(size: 13.5))
                .foregroundColor(Theme.muted(scheme))
            Spacer(minLength: 10)
            Text(v)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13))
                .foregroundColor(Theme.foreground(scheme))
                .multilineTextAlignment(.trailing)
        }
    }

    private func toggleServer() {
        if engine.isRunning {
            engine.stop()
            // Stopping the listener without stopping keep-alive leaves the app
            // awake and draining battery while the UI says "已停止". Stop both.
            keepAlive.stop()
        } else {
            engine.start()
            if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
        }
    }

    /// Single entry point for the master switch.
    ///
    /// Off means: listener stopped, keep-alive stopped, no upstream requests.
    /// On restores whatever the individual switches say, so the master switch
    /// never silently overrides 自动启动 or 保活.
    private func setGatewayEnabled(_ on: Bool) {
        settings.gatewayEnabled = on
        settings.save()
        if on {
            if !engine.isRunning { engine.start() }
            if settings.keepAliveEnabled && !keepAlive.isActive { keepAlive.start() }
        } else {
            engine.stop()
            keepAlive.stop()
        }
    }
}
