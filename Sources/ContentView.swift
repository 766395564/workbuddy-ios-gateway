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
    case overview, upstream, logs, selfTest, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .upstream: return "上游"
        case .logs:     return "记录"
        case .selfTest: return "自检"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .upstream: return "antenna.radiowaves.left.and.right"
        case .logs:     return "list.bullet.rectangle"
        case .selfTest: return "checkmark.seal"
        case .settings: return "slider.horizontal.3"
        }
    }

    var group: String {
        switch self {
        case .overview:          return "连接"
        case .upstream:          return "连接"
        case .logs, .selfTest:   return "诊断"
        case .settings:          return "系统"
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
    @State private var copiedLabel: String = ""
    @State private var pageToken = 0
    /// Live horizontal drag used for the drawer; kept separate from the
    /// committed `drawerOpen` so the gesture can be cancelled without a jump.
    @State private var drawerDrag: CGFloat = 0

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
                        .font(.system(size: 10.5))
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
                Text("v0.5.0 · 本地 iOS")
                    .font(.system(size: 11))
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
                    .font(.system(size: 11))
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
        case .overview:  overviewPage
        case .upstream:  upstreamPage
        case .logs:      logsPage
        case .selfTest:  selfTestPage
        case .settings:  settingsPage
        }
    }

    // MARK: 概览

    private var overviewPage: some View {
        VStack(spacing: 12) {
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
                    statCell("端口", "\(engine.port)")
                }

                if !engine.lastError.isEmpty {
                    Text(engine.lastError)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.danger)
                }
            }

            PanelCard {
                Text("Base URL")
                    .font(.system(size: 11))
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
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                    HStack(spacing: 8) {
                        Text("http://\(first):\(engine.port)/v1")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        copyButton("http://\(first):\(engine.port)/v1", tag: "lan")
                    }
                }

                Divider().opacity(0.3)
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text("OpenAI 兼容 · API Key 任意值 · /v1/models · /v1/chat/completions")
                        .font(.system(size: 10.5))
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
                    .font(.system(size: 11.5))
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
                    .font(.system(size: 11))
                    .foregroundColor(keepAlive.isActive ? Theme.success : Theme.muted(scheme))
                if !keepAlive.lastError.isEmpty {
                    Text(keepAlive.lastError)
                        .font(.system(size: 10.5))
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
                .font(.system(size: 10.5))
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
                    .font(.system(size: 11.5))
                    .foregroundColor(engine.upstreamOk ? Theme.success : Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    upstream.save()
                    engine.refreshUpstream()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 13))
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
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))

                Divider().opacity(0.3)

                fieldRow("上游地址", text: $upstream.baseURL, mono: true, placeholder: "https://work.trae.cn")
                secureRow("accessToken", text: $upstream.accessToken)
                secureRow("deviceToken", text: $upstream.deviceToken)

                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: upstream.isConfigured ? "checkmark.shield" : "exclamationmark.shield")
                            .font(.system(size: 10.5))
                        Text(upstream.statusSummary)
                            .font(.system(size: 11))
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
                        .font(.system(size: 11))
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
                        .font(.system(size: 10.5))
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
                                .font(.system(size: 11))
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
                .font(.system(size: 10.5))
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
                    .font(.system(size: 10.5))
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
                        .font(.system(size: 12))
                        .foregroundColor(Theme.accent)
                        .glassButton()
                }
                Divider().opacity(0.3)
                if engine.logs.isEmpty {
                    Text("暂无请求")
                        .font(.system(size: 11.5))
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
                        selfTest.run(port: engine.port, keepAlive: keepAlive)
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
                                .font(.system(size: 12.5))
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

    /// Deliberately three short cards. Everything advanced (client identity
    /// headers, raw events, model mapping) lives on 上游 or stays folded, so
    /// this screen is only what a phone user actually changes.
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
            }

            PanelCard {
                Text("服务")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Divider().opacity(0.3)
                HStack {
                    Text("端口")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.muted(scheme))
                    Spacer()
                    TextField("端口", value: Binding(
                        get: { Int(engine.port) },
                        set: { v in
                            if v >= 1024 && v <= 65535 {
                                engine.port = UInt16(v)
                                settings.port = UInt16(v)
                                settings.save()
                            }
                        }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 13, design: .monospaced))
                    .frame(width: 84)
                }
                Button {
                    engine.restart()
                } label: {
                    Text("按新端口重启")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Theme.accent.opacity(0.14))
                        )
                        .foregroundColor(Theme.accent)
                }
                .glassButton()
            }

            PanelCard {
                Text("关于")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.foreground(scheme))
                Divider().opacity(0.3)
                keyValue("版本", "0.5.0")
                keyValue("作者", "一念花开")
                keyValue("构建", "TrollStore / adhoc")
                keyValue("仓库", "workbuddy-ios-gateway")
            }
        }
    }

    // MARK: helpers

    private func keyValue(_ k: String, _ v: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k)
                .font(.system(size: 13))
                .foregroundColor(Theme.muted(scheme))
            Spacer(minLength: 10)
            Text(v)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 13))
                .foregroundColor(Theme.foreground(scheme))
                .multilineTextAlignment(.trailing)
        }
    }

    private func toggleServer() {
        if engine.isRunning { engine.stop() } else { engine.start() }
    }
}
