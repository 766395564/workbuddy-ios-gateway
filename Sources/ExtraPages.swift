import SwiftUI
import UIKit

// MARK: - shared formatting

private func msText(_ t: Double) -> String {
    if t <= 0 { return "—" }
    if t < 1 { return "\(Int((t * 1000).rounded())) ms" }
    return String(format: "%.1f s", t)
}

private func percentText(_ r: Double) -> String {
    if r <= 0 { return "—" }
    return "\(Int((r * 100).rounded()))%"
}

/// Single-line labelled text field used by the 身份伪装 and 密钥 screens.
///
/// A shared struct rather than a private method: both screens need the same
/// control, and a method living inside one view cannot be called from another.
private struct FieldRow: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    @Binding var text: String
    let placeholder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))
            TextField(placeholder, text: $text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(Theme.foreground(scheme))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.border(scheme).opacity(0.6), lineWidth: 1)
                )
        }
    }
}

private struct ModelBucket: Identifiable {
    let id: String
    let count: Int
}

// MARK: - 用量

/// Locally measured traffic. Deliberately not the upstream account's billing
/// numbers: those live on 积分, and mixing the two makes both untrustworthy.
struct UsagePage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    /// nil = lifetime total. 1/7/30 = last N calendar days including today.
    @State private var rangeDays: Int? = nil

    private var stats: GatewayEngine.UsageStats {
        engine.usage.window(days: rangeDays)
    }

    private var rangeLabel: String {
        switch rangeDays {
        case 1:  return "今天"
        case 7:  return "近 7 天"
        case 30: return "近 30 天"
        default: return "全部"
        }
    }

    private var buckets: [ModelBucket] {
        stats.byModel
            .map { ModelBucket(id: $0.key, count: $0.value) }
            .sorted { $0.count > $1.count }
    }

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "本地用量", subtitle: "只统计经这台手机转发的请求 · \(rangeLabel)", icon: "chart.bar.xaxis") {
                Picker("", selection: $rangeDays) {
                    Text("今天").tag(Int?.some(1))
                    Text("7天").tag(Int?.some(7))
                    Text("30天").tag(Int?.some(30))
                    Text("全部").tag(Int?.none)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(spacing: 8) {
                    MetricTile(value: "\(stats.requests)", label: "总请求", symbol: "arrow.up.arrow.down")
                    MetricTile(
                        value: percentText(stats.successRate),
                        label: "成功率",
                        tint: stats.failures == 0 ? Theme.success : Theme.warning,
                        symbol: "checkmark.circle"
                    )
                }
                HStack(spacing: 8) {
                    MetricTile(value: msText(stats.avgLatency), label: "平均耗时", tint: Theme.violet, symbol: "clock")
                    MetricTile(value: "\(stats.charCount)", label: "返回字数", tint: Theme.teal, symbol: "text.alignleft")
                }
                if stats.promptTokens + stats.completionTokens > 0 {
                    HStack(spacing: 8) {
                        MetricTile(value: "\(stats.promptTokens)", label: "输入 tokens", tint: Theme.accent, symbol: "arrow.right")
                        MetricTile(value: "\(stats.completionTokens)", label: "输出 tokens", tint: Theme.pink, symbol: "arrow.left")
                    }
                }

                GlassDivider()

                HStack(spacing: 6) {
                    Text(stats.requests == 0
                         ? "还没有请求经过本机"
                         : "最近一次 \(msText(stats.lastLatency)) · 失败 \(stats.failures) 次")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                    Spacer()
                    Button { engine.resetUsage() } label: {
                        ActionCapsule(text: "清零", symbol: "arrow.counterclockwise", prominent: false)
                    }
                    .glassButton()
                    .disabled(stats.requests == 0)
                }
            }

            PanelCard(title: "按模型", icon: "cpu") {
                if buckets.isEmpty {
                    EmptyHint(
                        symbol: "chart.bar",
                        title: "暂无模型调用",
                        detail: "客户端通过本机 /v1/chat/completions 发起对话后，这里按模型累计。"
                    )
                } else {
                    let peak = max(1, buckets.first?.count ?? 1)
                    ForEach(buckets) { bucket in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(bucket.id)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(Theme.foreground(scheme))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(bucket.count)")
                                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                    .foregroundColor(Theme.accent)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.border(scheme).opacity(0.5))
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [Theme.accent, Theme.violet],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: max(4, geo.size.width * CGFloat(bucket.count) / CGFloat(peak)))
                                }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }

            PanelCard(title: "上游账号", icon: "person.crop.circle") {
                InfoRow(label: "昵称", value: engine.accountName.isEmpty ? "—" : engine.accountName)
                InfoRow(label: "用户 ID", value: engine.accountUID.isEmpty ? "—" : engine.accountUID, mono: true)
                InfoRow(label: "积分", value: engine.pointsTotal > 0
                        ? "\(engine.points) / \(engine.pointsTotal)"
                        : "\(engine.points)")
                InfoRow(label: "状态", value: engine.extrasState)
                HStack(spacing: 7) {
                    StatusPill(
                        text: engine.upstreamOk ? "上游可用" : "上游未验证",
                        color: engine.upstreamOk ? Theme.success : Theme.warning
                    )
                    StatusPill(
                        text: upstream.isConfigured ? "凭据已配" : "缺凭据",
                        color: upstream.isConfigured ? Theme.accent : Theme.muted(scheme)
                    )
                    Spacer()
                }
            }
        }
    }
}

// MARK: - 模型与档位

/// Model inventory plus the client→upstream id mapping.
///
/// The mapping is the real work here: clients ask for `hy4flash-free` and the
/// upstream may expect something else entirely. Editing it from the phone beats
/// rebuilding the app for a one-word change.
struct ModelsPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    private var models: [String] {
        engine.upstreamModels.isEmpty ? GatewayEngine.availableModels : engine.upstreamModels
    }

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "模型清单", subtitle: engine.upstreamOk ? "来自上游，已实时拉取" : "上游未验证时显示本地占位", icon: "square.stack.3d.up") {
                HStack(spacing: 7) {
                    StatusPill(
                        text: "\(models.count) 个",
                        color: Theme.accent
                    )
                    StatusPill(
                        text: engine.upstreamOk ? "上游" : "占位",
                        color: engine.upstreamOk ? Theme.success : Theme.muted(scheme)
                    )
                    Spacer()
                    Button {
                        upstream.save()
                        engine.refreshUpstream()
                    } label: {
                        ActionCapsule(text: "刷新", symbol: "arrow.triangle.2.circlepath", prominent: false)
                    }
                    .glassButton()
                }

                GlassDivider()

                ForEach(models, id: \.self) { m in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundColor(Theme.foreground(scheme))
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                if let mapped = upstream.modelMap[m], !mapped.isEmpty {
                                    TagChip(text: "→ \(mapped)", color: Theme.violet)
                                } else {
                                    TagChip(text: "直通", color: Theme.muted(scheme))
                                }
                                if upstream.hiddenModels.contains(m) {
                                    TagChip(text: "已隐藏", color: Theme.danger)
                                }
                            }
                        }
                        Spacer(minLength: 6)
                        Toggle("", isOn: Binding(
                            get: { upstream.hiddenModels.contains(m) },
                            set: { on in setHidden(m, on) }
                        ))
                        .labelsHidden()
                        .scaleEffect(0.75)
                    }
                }
            }

            PanelCard(title: "模型映射", subtitle: "客户端模型名 → 上游 model_name；留空表示原样透传", icon: "arrow.triangle.branch") {
                ForEach(models, id: \.self) { m in
                    HStack(spacing: 8) {
                        Text(m)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(Theme.foreground(scheme))
                            .lineLimit(1)
                            .frame(maxWidth: 150, alignment: .leading)
                        Spacer(minLength: 4)
                        TextField(
                            "留空 = 透传",
                            text: Binding(
                                get: { upstream.modelMap[m] ?? "" },
                                set: { v in
                                    var map = upstream.modelMap
                                    map[m] = v
                                    upstream.modelMap = map
                                }
                            )
                        )
                        .font(.system(size: 11.5, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Theme.glassTint(scheme))
                        )
                        .foregroundColor(Theme.foreground(scheme))
                        .frame(maxWidth: 160)
                    }
                }

                GlassDivider()

                HStack {
                    Text("兜底模型")
                        .font(.system(size: 12.5))
                        .foregroundColor(Theme.muted(scheme))
                    Spacer(minLength: 8)
                    TextField(
                        "未知模型时使用",
                        text: Binding(
                            get: { upstream.defaultModel },
                            set: { upstream.defaultModel = $0 }
                        )
                    )
                    .font(.system(size: 11.5, design: .monospaced))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.glassTint(scheme))
                    )
                    .foregroundColor(Theme.foreground(scheme))
                    .frame(maxWidth: 180)
                }

                GlassDivider()

                // Reasoning effort. Only sent when a value is chosen: models that
                // do not accept it reject the whole request instead of ignoring it.
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("推理档位")
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(upstream.reasoningEffort.isEmpty
                             ? "不传 reasoning_effort，由上游默认"
                             : "请求体带 reasoning_effort: \(upstream.reasoningEffort)")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { upstream.reasoningEffort },
                        set: { v in
                            upstream.reasoningEffort = v
                            upstream.save()
                        }
                    )) {
                        Text("不传").tag("")
                        Text("低").tag("low")
                        Text("中").tag("medium")
                        Text("高").tag("high")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Button {
                    upstream.save()
                    engine.refreshUpstream()
                } label: {
                    ActionCapsule(text: "保存映射", symbol: "checkmark", prominent: true)
                }
                .glassButton()
            }

            PanelCard(title: "档位说明", icon: "info.circle") {
                Text("映射只改发给上游的 model_name，不影响客户端请求里的名字。配错会直接反映在请求记录的上游错误里。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                GlassDivider()
                Text("右侧开关是「隐藏」：隐藏后该模型不再出现在客户端拉到的 /v1/models 列表里，但客户端直接点名调用仍然可用——隐藏是少广告，不是封禁。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func setHidden(_ model: String, _ hidden: Bool) {
        var list = upstream.hiddenModels
        if hidden {
            if !list.contains(model) { list.append(model) }
        } else {
            list.removeAll { $0 == model }
        }
        upstream.hiddenModels = list
        upstream.save()
    }
}

// MARK: - 积分

/// Points breakdown, read straight from the account's growth endpoints.
struct PointsPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "积分", subtitle: "来自上游账号，只读", icon: "star.circle") {
                if !upstream.isConfigured {
                    EmptyHint(
                        symbol: "person.crop.circle.badge.questionmark",
                        title: "还没有配置账号",
                        detail: "先去号池添加一个账号，积分和任务才会拉得到。",
                        tint: Theme.warning
                    )
                } else {
                    HStack(spacing: 8) {
                        MetricTile(
                            value: "\(engine.points)",
                            label: engine.pointsTotal > 0 ? "当前 / 共 \(engine.pointsTotal)" : "当前积分",
                            tint: Theme.warning,
                            symbol: "sparkles"
                        )
                        MetricTile(
                            value: engine.streakDays > 0 ? "\(engine.streakDays)" : "—",
                            label: "连续签到（天）",
                            tint: Theme.pink,
                            symbol: "flame"
                        )
                    }

                    GlassDivider()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor.opacity(0.9))
                            .frame(width: 6, height: 6)
                        Text(engine.extrasState)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                        Spacer()
                        Button { engine.refreshAccountPanels() } label: {
                            ActionCapsule(
                                text: engine.extrasState == "加载中…" ? "加载中" : "刷新",
                                symbol: "arrow.triangle.2.circlepath",
                                prominent: false
                            )
                        }
                        .glassButton()
                        .disabled(engine.extrasState == "加载中…")
                    }
                }
            }

            PanelCard(title: "积分构成", icon: "chart.pie") {
                if engine.growthRows.isEmpty {
                    EmptyHint(
                        symbol: "list.bullet.rectangle",
                        title: "暂无明细",
                        detail: "上游返回构成明细后会显示在这里。若一直为空，多半是接口字段变了或凭据不足。"
                    )
                } else {
                    ForEach(Array(engine.growthRows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row["title"] ?? "—")
                                    .font(.system(size: 13))
                                    .foregroundColor(Theme.foreground(scheme))
                                if let d = row["detail"], !d.isEmpty {
                                    Text(d)
                                        .font(.system(size: 10))
                                        .foregroundColor(Theme.muted(scheme))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 6)
                            if let v = row["value"], !v.isEmpty {
                                Text(v)
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundColor(Theme.warning)
                            }
                        }
                        GlassDivider()
                    }
                }
            }

            PanelCard(title: "怎么拿到积分", icon: "lightbulb") {
                Text("积分只能由你自己的账号在上游产生：签到、做任务、连续登录。签到要点一次签一次，不会后台自动跑。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusColor: Color {
        if engine.extrasState == "已同步" { return Theme.success }
        if engine.extrasState.hasPrefix("部分") { return Theme.warning }
        if engine.extrasState == "加载中…" { return Theme.accent }
        return Theme.danger
    }
}

// MARK: - 任务中心

struct TasksPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "任务中心", subtitle: "上游活动任务，只读", icon: "list.bullet.clipboard") {
                if !upstream.isConfigured {
                    EmptyHint(
                        symbol: "person.crop.circle.badge.questionmark",
                        title: "还没有配置账号",
                        detail: "任务列表需要账号凭据才能拉取。",
                        tint: Theme.warning
                    )
                } else if engine.taskRows.isEmpty {
                    EmptyHint(
                        symbol: "tray",
                        title: "暂无任务",
                        detail: engine.extrasState == "已同步"
                            ? "上游当前没有返回任务。"
                            : "点下面的刷新，或先确认凭据是否被接受。"
                    )
                } else {
                    ForEach(Array(engine.taskRows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(row["title"] ?? "—")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(Theme.foreground(scheme))
                                Spacer(minLength: 6)
                                if let v = row["value"], !v.isEmpty {
                                    TagChip(text: "+\(v)", color: Theme.warning)
                                }
                                if let s = row["status"], !s.isEmpty {
                                    TagChip(text: s, color: Theme.accent)
                                }
                            }
                            if let d = row["detail"], !d.isEmpty {
                                Text(d)
                                    .font(.system(size: 11))
                                    .foregroundColor(Theme.muted(scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        GlassDivider()
                    }
                }

                Button { engine.refreshAccountPanels() } label: {
                    ActionCapsule(
                        text: engine.extrasState == "加载中…" ? "加载中" : "刷新任务",
                        symbol: "arrow.triangle.2.circlepath"
                    )
                }
                .glassButton()
                .disabled(!upstream.isConfigured || engine.extrasState == "加载中…")
            }

            PanelCard(title: "说明", icon: "info.circle") {
                Text("任务只做展示，不提供一键领取。签到是单独的写接口，已经接在「积分获取」页——手动点一次，不排程、不重试。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 积分获取

/// How points are earned. Read-only on purpose: the check-in write endpoint is
/// a separate contract, and an app that silently posts daily is exactly the kind
/// of automation that gets an account flagged.
struct EarnPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    private let routes: [(String, String, String)] = [
        ("日历", "签到", "每个自然日签到一次，连续天数越多倍率越高"),
        ("checklist", "任务列表", "完成任务中心里的当日任务，奖励立即入账"),
        ("flame", "连续登录", "连续签到中断后重新累计，断签会清零 streak"),
        ("sparkles", "活动", "上游不定期开活动，入口在任务中心")
    ]

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "积分获取", subtitle: "手动签到，一次一签，不自动跑", icon: "plus.circle") {
                if !upstream.isConfigured {
                    EmptyHint(
                        symbol: "person.crop.circle.badge.questionmark",
                        title: "还没有配置账号",
                        detail: "配好账号才能读到你自己的签到状态。",
                        tint: Theme.warning
                    )
                } else {
                    HStack(spacing: 8) {
                        MetricTile(
                            value: engine.streakDays > 0 ? "\(engine.streakDays)" : "—",
                            label: "连续签到（天）",
                            tint: Theme.pink,
                            symbol: "flame"
                        )
                        MetricTile(
                            value: "\(engine.points)",
                            label: "当前积分",
                            tint: Theme.warning,
                            symbol: "star"
                        )
                    }

                    GlassDivider()

                    ForEach(Array(routes.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: item.0)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Theme.accent)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(Theme.accent.opacity(0.12)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.1)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(Theme.foreground(scheme))
                                Text(item.2)
                                    .font(.system(size: 11))
                                    .foregroundColor(Theme.muted(scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    GlassDivider()

                    // One tap, one attempt — see `performCheckin`. The button
                    // shows the server's own reply so "签了但没生效" cannot hide
                    // behind a generic success state.
                    Button {
                        engine.performCheckin()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: engine.checkinBusy ? "clock" : "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                            Text(engine.checkinBusy ? "签到中…" : "立即签到")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.pink.opacity(engine.checkinBusy ? 0.10 : 0.18))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.pink.opacity(0.34), lineWidth: 1)
                        )
                        .foregroundColor(Theme.pink)
                    }
                    .glassButton()
                    .disabled(engine.checkinBusy)

                    if !engine.checkinMessage.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: engine.checkinMessage.contains("成功")
                                  ? "checkmark.seal.fill" : "info.circle")
                                .font(.system(size: 10))
                            Text(engine.checkinMessage)
                                .font(.system(size: 11))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .foregroundColor(engine.checkinMessage.contains("成功")
                                         ? Theme.success : Theme.muted(scheme))
                    }

                    HStack(spacing: 8) {
                        Spacer()
                        Button { engine.refreshAccountPanels() } label: {
                            ActionCapsule(
                                text: engine.extrasState == "加载中…" ? "加载中" : "刷新状态",
                                symbol: "arrow.triangle.2.circlepath",
                                prominent: false
                            )
                        }
                        .glassButton()
                        .disabled(engine.extrasState == "加载中…")
                    }
                }
            }

            PanelCard(title: "签到的真实限制", icon: "exclamationmark.triangle") {
                Text("上游规定「每台设备每日只能签一个号」。这里的设备号按账号稳定派生，不会轮换——轮换就是绕过这条限制。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                GlassDivider()
                Text("签到走 billing 域的两个 POST：/v2/billing/meter/checkin-activity-status 查状态，/v2/billing/meter/daily-checkin 领取。都用 Bearer 认证，和对话同域同源。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                GlassDivider()
                Text("只在你点按钮时执行一次：不排程、不后台重试、不做「连续签到保活」。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 系统提示词

/// Phone-side equivalent of the desktop gateway's 系统提示词模式 开关.
///
/// The desktop panel calls this 破甲开关 because it decides whether the client's
/// system prompt survives the trip to the upstream. Same three outcomes here,
/// implemented at the point where a request leaves this device.
struct PromptPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var prompt: PromptInjectConfig
    @EnvironmentObject var sanitizer: RequestSanitizer
    @Environment(\.colorScheme) private var scheme

    @State private var saved = false
    @State private var showRules = false

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(
                title: "系统提示词",
                subtitle: "控制发给上游的 system，不影响客户端自己的设定",
                icon: "text.bubble"
            ) {
                Picker("", selection: Binding(
                    get: { prompt.mode },
                    set: { m in
                        prompt.mode = m
                        prompt.save()
                    }
                )) {
                    ForEach(PromptInjectConfig.Mode.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(spacing: 6) {
                    Image(systemName: prompt.mode.symbol)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accent)
                    Text(prompt.mode.detail)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                GlassDivider()

                ZStack(alignment: .topLeading) {
                    if prompt.text.isEmpty {
                        Text("在这里粘贴要注入的系统提示词…")
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.faint(scheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: Binding(
                        get: { prompt.text },
                        set: { prompt.text = $0 }
                    ))
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.foreground(scheme))
                    .frame(minHeight: 190)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 7)
                    .background(Color.clear)
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.border(scheme).opacity(0.7), lineWidth: 1)
                )

                HStack(spacing: 6) {
                    Text(prompt.summary)
                        .font(.system(size: 11))
                        .foregroundColor(prompt.isActive ? Theme.success : Theme.muted(scheme))
                    Spacer()
                    if prompt.text.isEmpty {
                        Button {
                            prompt.text = PromptInjectConfig.template
                        } label: {
                            ActionCapsule(text: "填入模板", prominent: false)
                        }
                        .glassButton()
                    }
                    Button {
                        prompt.save()
                        saved = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { saved = false }
                    } label: {
                        ActionCapsule(text: saved ? "已保存" : "保存", symbol: "checkmark")
                    }
                    .glassButton()
                }
            }

            PanelCard(
                title: "出站请求指纹脱敏",
                subtitle: "上游按逐字匹配拦请求时，改写那几个会误触的模板句",
                icon: "shield.lefthalf.filled"
            ) {
                Toggle(isOn: Binding(
                    get: { sanitizer.enabled },
                    set: { on in
                        sanitizer.enabled = on
                        sanitizer.save()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("开启脱敏")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(sanitizer.enabled
                             ? "命中 \(sanitizer.activeRuleCount()) 条规则的文本会被改写"
                             : "原样转发，命中指纹时上游可能回 400")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }

                GlassDivider()

                Button {
                    showRules.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showRules ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text(showRules ? "收起规则" : "看看具体改了什么")
                            .font(.system(size: 11.5))
                    }
                    .foregroundColor(Theme.accent)
                }
                .glassButton()

                if showRules {
                    ForEach(Array(RequestSanitizer.rules.enumerated()), id: \.offset) { _, rule in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 5) {
                                Text(rule.note)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(Theme.foreground(scheme))
                                if rule.systemOnly {
                                    TagChip(text: "仅 system", color: Theme.violet)
                                }
                            }
                            Text("\(rule.needle.prefix(46))… → \(rule.replacement.prefix(46))…")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Theme.muted(scheme))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        GlassDivider()
                    }
                }

                Text("只改出站请求体里的文本：不碰设备身份、不改 TLS、不动机器码。桌面端默认开着，因为不改这些模板句时请求会直接被 400 拒掉。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            PanelCard(title: "生效行为", icon: "bolt") {
                InfoRow(label: "关闭", value: "原样转发，客户端 system 不变")
                InfoRow(label: "追加", value: "客户端 system + 换行 + 我们的文本")
                InfoRow(label: "替换", value: "丢掉客户端 system，只发我们的")
                GlassDivider()
                Text("改完立即生效，下一个请求就带上，不需要重启服务。只影响聊天转发，不影响 /v1/models 和健康检查。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            PanelCard(title: "和桌面端怎么对应", icon: "arrow.left.arrow.right") {
                InfoRow(label: "passthrough", value: "→ 关闭")
                InfoRow(label: "append", value: "→ 追加")
                InfoRow(label: "custom + file", value: "→ 替换")
                GlassDivider()
                Text("桌面端改完必须重启网关进程；这里不用。两处是独立的，手机端这一份只作用于经这台手机转发的请求。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            // iOS 15 `TextEditor` paints its own opaque background that no
            // SwiftUI modifier can reach. Clearing it app-wide is acceptable
            // here because this is the only text view in the app.
            UITextView.appearance().backgroundColor = .clear
        }
    }
}

// MARK: - 身份伪装

/// Outbound identity: what the upstream believes is calling.
///
/// Mirrors the desktop gateway's `headers.go`. The header shape is not cosmetic
/// — a bare bearer token gets 401 even when valid, because the upstream checks
/// the client shape first.
///
/// The TLS half of the desktop's disguise (`tlsmimic.go`) has no counterpart
/// here: iOS pins the ClientHello to Apple's TLS stack.
struct DisguisePage: View {
    @EnvironmentObject var identity: IdentityProfile
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    @State private var showPreview = true

    /// What the next request will actually carry, merged the same way
    /// `UpstreamClient.headers` merges it.
    private var preview: [(String, String)] {
        var h: [String: String] = [
            "Authorization": "Bearer <accessToken>",
            "X-Device-Token": "<deviceToken>",
            "Accept": "application/json",
            "Content-Type": "application/json",
            "X-Client-Product": upstream.clientProduct,
            "X-Client-Version": upstream.clientVersion,
            "X-Client-Platform": upstream.clientPlatform,
            "X-IDE-Name": upstream.ideName,
            "X-IDE-Type": upstream.ideType,
            "X-IDE-Version": upstream.ideVersion
        ]
        if !upstream.userId.isEmpty { h["X-User-Id"] = upstream.userId }
        for (k, v) in identity.headerBlock() { h[k] = v }
        return h.sorted { $0.key.lowercased() < $1.key.lowercased() }
            .map { ($0.key, $0.value) }
    }

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(
                title: "身份档位",
                subtitle: "上游先看请求形状，再看令牌。形状不对，令牌有效也会 401",
                icon: "theatermasks"
            ) {
                Picker("", selection: Binding(
                    get: { identity.tier },
                    set: { t in
                        identity.tier = t
                        identity.save()
                    }
                )) {
                    ForEach(IdentityProfile.Tier.allCases) { t in
                        Text(t.label).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(identity.tier.detail)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                GlassDivider()

                InfoRow(label: "UA", value: identity.effectiveUserAgent, mono: true)
                InfoRow(label: "X-Product", value: identity.tier == .minimal ? "不发送" : IdentityProfile.productType)
                InfoRow(label: "汇总", value: identity.summary)
            }

            PanelCard(title: "附加头", icon: "slider.horizontal.3") {
                Toggle(isOn: Binding(
                    get: { identity.stainlessHeaders },
                    set: { on in identity.stainlessHeaders = on; identity.save() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("X-Stainless 组")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text("内置 CLI 经 OpenAI SDK 发请求时会带这一组；缺了形状就对不上")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                GlassDivider()

                Toggle(isOn: Binding(
                    get: { identity.forwardHeaders },
                    set: { on in identity.forwardHeaders = on; identity.save() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("转发链头（XFF）")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text("X-Forwarded-For / X-Real-IP / X-Client-IP；默认关，因为手机没有真实代理链")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                GlassDivider()

                GlassDivider()

                Toggle(isOn: Binding(
                    get: { upstream.allowModelTraining },
                    set: { on in
                        upstream.allowModelTraining = on
                        upstream.save()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许上游用对话做模型优化")
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(upstream.allowModelTraining
                             ? "X-Private-Data: false —— 主动放开"
                             : "X-Private-Data: true —— 默认拒绝，同官方桌面端")
                            .font(.system(size: 10.5))
                            .foregroundColor(upstream.allowModelTraining ? Theme.warning : Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                FieldRow(
                    label: "自定义 User-Agent",
                    text: Binding(
                        get: { identity.customUA },
                        set: { identity.customUA = $0; identity.save() }
                    ),
                    placeholder: "留空 = 按档位自动生成"
                )
            }

            PanelCard(title: "下一个请求会带什么", icon: "doc.text.magnifyingglass") {
                Button {
                    showPreview.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showPreview ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                        Text(showPreview ? "收起" : "展开完整头列表")
                            .font(.system(size: 11.5))
                    }
                    .foregroundColor(Theme.accent)
                }
                .glassButton()

                if showPreview {
                    ForEach(Array(preview.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 6) {
                            Text(row.0)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Theme.accent)
                                .frame(width: 170, alignment: .leading)
                            Text(row.1)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Theme.muted(scheme))
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }

            PanelCard(
                title: "iOS 上做不到的三项",
                subtitle: "不是没写，是平台没有这个接口",
                icon: "exclamationmark.shield"
            ) {
                ForEach(Array(IdentityProfile.unsupported.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 9))
                                .foregroundColor(Theme.danger)
                            Text(item.0)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Theme.foreground(scheme))
                        }
                        Text(item.1)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    GlassDivider()
                }
                Text("桌面端靠 tlsmimic.go 复刻 Electron 的 ClientHello（JA3 1a3153f3…）。iOS 的 URLSession 走 Apple 自己的 TLS 栈，Network.framework 也只能设版本和密码套件，JA3 由系统决定、App 无接口。")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.faint(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

}

// MARK: - 密钥

/// The API key clients present to this local gateway.
///
/// Distinct from the upstream token in 号池: that one authenticates *this phone
/// to WorkBuddy*, this one authenticates *a client to this phone*. Conflating
/// them is the usual source of "why is my key rejected" confusion.
struct KeysPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme

    @State private var reveal = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(title: "本地网关密钥", subtitle: "客户端连这台手机时用", icon: "key.horizontal") {
                HStack(spacing: 8) {
                    Text(reveal ? settings.gatewayKey : masked(settings.gatewayKey))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Theme.foreground(scheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Button {
                        UIPasteboard.general.string = settings.gatewayKey
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                    } label: {
                        ActionCapsule(text: copied ? "已复制" : "复制", prominent: false)
                    }
                    .glassButton()
                }

                GlassDivider()

                Toggle(isOn: Binding(
                    get: { settings.requireKey },
                    set: { on in
                        settings.requireKey = on
                        settings.save()
                        engine.applyKey(settings.gatewayKey, require: on)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("要求客户端携带密钥")
                            .font(.system(size: 13.5))
                            .foregroundColor(Theme.foreground(scheme))
                        Text(settings.requireKey
                             ? "缺 Authorization 的请求会被 401 挡掉"
                             : "当前任意 Authorization 都能通过")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }

                GlassDivider()

                HStack(spacing: 8) {
                    Button {
                        reveal.toggle()
                    } label: {
                        ActionCapsule(text: reveal ? "隐藏" : "显示", symbol: reveal ? "eye.slash" : "eye", prominent: false)
                    }
                    .glassButton()

                    Button {
                        settings.gatewayKey = AppSettings.makeKey()
                        settings.save()
                        engine.applyKey(settings.gatewayKey, require: settings.requireKey)
                    } label: {
                        ActionCapsule(text: "重新生成", symbol: "arrow.triangle.2.circlepath", prominent: false)
                    }
                    .glassButton()

                    Spacer()
                }

                FieldRow(
                    label: "密钥备注",
                    text: Binding(
                        get: { settings.keyNote },
                        set: { v in
                            settings.keyNote = v
                            settings.save()
                        }
                    ),
                    placeholder: "例如：Mac 上的编辑器 / 备用"
                )

                Text("改密钥后，正在用旧密钥的客户端会立刻连不上，需要同步更新。")
                    .font(.system(size: 10))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }

            PanelCard(title: "客户端怎么填", icon: "doc.text") {
                Text("Base URL 用概览页那个地址；API Key 填上面这串。多数 OpenAI 兼容客户端只支持自定义 Base URL 和 Key 两项。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                GlassDivider()
                InfoRow(label: "本机地址", value: engine.baseURL, mono: true)
                InfoRow(label: "校验", value: settings.requireKey ? "开启" : "关闭")
            }
        }
    }

    private func masked(_ s: String) -> String {
        guard s.count > 12 else { return String(repeating: "•", count: max(4, s.count)) }
        return "\(s.prefix(6))\(String(repeating: "•", count: 8))\(s.suffix(4))"
    }
}

// MARK: - 运行日志

/// Full engine log. 请求记录 shows what clients asked for; this shows what the
/// gateway itself did — startup, rebinding, upstream probes, errors.
struct RuntimeLogPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @Environment(\.colorScheme) private var scheme

    @State private var copiedAll = false
    @State private var filter = 0
    @State private var shareURL: URL?
    @State private var showShare = false

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(
                title: "系统日志",
                subtitle: "共 \(engine.logs.count) 条 · 上限 \(engine.logLimit) 条 · 保留最近 \(GatewayEngine.logRetentionDays) 天",
                icon: "text.alignleft"
            ) {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = engine.logs.joined(separator: "\n")
                        copiedAll = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedAll = false }
                    } label: {
                        ActionCapsule(text: copiedAll ? "已复制" : "复制全部", symbol: "doc.on.doc", prominent: false)
                    }
                    .glassButton()
                    .disabled(engine.logs.isEmpty)

                    Button {
                        engine.clearLogs()
                    } label: {
                        ActionCapsule(text: "清空", symbol: "trash", prominent: false)
                    }
                    .glassButton()
                    .disabled(engine.logs.isEmpty)

                    Button {
                        exportLogs()
                    } label: {
                        ActionCapsule(text: "导出", symbol: "square.and.arrow.up", prominent: false)
                    }
                    .glassButton()
                    .disabled(engine.logs.isEmpty)

                    Spacer()
                }

                GlassDivider()

                Picker("", selection: $filter) {
                    Text("全部").tag(0)
                    Text("仅错误").tag(1)
                    Text("仅上游").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                GlassDivider()

                if filteredLogs.isEmpty {
                    EmptyHint(
                        symbol: "doc.text.magnifyingglass",
                        title: "还没有日志",
                        detail: "启动服务、收发请求、探测上游都会写到这里。"
                    )
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(filteredLogs.suffix(200).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(lineColor(line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    /// Writes the visible log ring to a .log file and hands it to the share sheet.
    ///
    /// A header block goes first so the file states its own version and window —
    /// otherwise a pasted log says nothing about which build produced it.
    private func exportLogs() {
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var lines: [String] = [
            "WorkBuddy 网关 · 系统日志",
            "导出时间: \(stamp.string(from: Date()))",
            "记录窗口: 最近 \(GatewayEngine.logRetentionDays) 天 / 最多 \(engine.logLimit) 条",
            "服务: \(engine.isRunning ? "运行中" : "已停止") · 端口 \(engine.appliedPort)",
            "上游: \(engine.upstreamOk ? "可用" : "未验证") · \(engine.upstreamStatus)",
            "账号: \(engine.accountName.isEmpty ? "未配置" : engine.accountName)",
            String(repeating: "-", count: 48),
            ""
        ]
        lines.append(contentsOf: engine.logs)

        let body = lines.joined(separator: "\n")
        let name = "wb-gateway-\(Int(Date().timeIntervalSince1970)).log"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            shareURL = url
            showShare = true
            engine.appendLog("已导出日志 \(engine.logs.count) 条")
        } catch {
            engine.appendLog("导出失败：\(error.localizedDescription)")
        }
    }

    private var filteredLogs: [String] {
        switch filter {
        case 1:
            return engine.logs.filter {
                $0.contains("失败") || $0.contains("错误") || $0.contains("error")
                    || $0.contains("401") || $0.contains("403")
            }
        case 2:
            return engine.logs.filter { $0.contains("上游") }
        default:
            return engine.logs
        }
    }

    private func lineColor(_ line: String) -> Color {
        if line.contains("失败") || line.contains("错误") || line.contains("error") {
            return Theme.danger
        }
        if line.contains("401") || line.contains("403") { return Theme.warning }
        return Theme.muted(scheme)
    }
}

// MARK: - 网络 / 代理

/// Network facts and per-endpoint diagnostics.
///
/// There is no proxy switch here on purpose: iOS routes `URLSession` through the
/// system proxy automatically, and an app cannot override that. What this screen
/// can do is tell you *which* endpoint is failing, which is the actual question
/// behind "为什么连不上".
struct NetworkPage: View {
    @EnvironmentObject var engine: GatewayEngine
    @EnvironmentObject var upstream: UpstreamConfig
    @Environment(\.colorScheme) private var scheme

    private var lanAddresses: [String] { engine.lanAddresses }

    var body: some View {
        VStack(spacing: 12) {
            PanelCard(
                title: "本机地址",
                subtitle: "不同来源用不同地址，别混着填",
                icon: "wifi.router"
            ) {
                InfoRow(label: "回环（本机）", value: engine.baseURL, mono: true)

                ForEach(Array(lanAddresses.enumerated()), id: \.offset) { _, ip in
                    InfoRow(label: "局域网", value: "http://\(ip):\(engine.appliedPort)/v1", mono: true)
                }

                ForEach(Array(engine.tailscaleAddresses.enumerated()), id: \.offset) { _, ip in
                    InfoRow(label: "Tailscale", value: "http://\(ip):\(engine.appliedPort)/v1", mono: true)
                }

                if lanAddresses.isEmpty && engine.tailscaleAddresses.isEmpty {
                    Text("只检测到回环地址：没连 WiFi，也没开 Tailscale。这种状态下只有本机上的 App 能访问。")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                GlassDivider()

                InfoRow(label: "监听端口", value: "\(engine.appliedPort)")
                InfoRow(label: "状态", value: engine.isRunning ? "运行中" : "已停止")
            }

            PanelCard(
                title: "可达性自检",
                subtitle: "从每个地址请求一次 /healthz，判断权限到底通没通",
                icon: "checkmark.shield"
            ) {
                if engine.reachability.isEmpty {
                    Text("还没测过。回环一定能通；如果局域网那条失败而回环成功，说明「本地网络」权限被拒了——这时系统不会弹窗，只会静默失败。")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.muted(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(engine.reachability.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(row["ok"] == "1" ? Theme.success : Theme.danger)
                                .frame(width: 6, height: 6)
                                .padding(.top, 4)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(row["kind"] ?? "—")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(Theme.foreground(scheme))
                                    Text(row["ip"] ?? "")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(Theme.muted(scheme))
                                }
                                Text(row["detail"] ?? "")
                                    .font(.system(size: 10))
                                    .foregroundColor(Theme.muted(scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        GlassDivider()
                    }
                }

                Button {
                    engine.checkReachability()
                } label: {
                    ActionCapsule(
                        text: engine.reachabilityBusy ? "检测中…" : "开始自检",
                        symbol: "bolt.horizontal.circle"
                    )
                }
                .glassButton()
                .disabled(engine.reachabilityBusy || !engine.isRunning)
            }

            PanelCard(title: "上游连通性", subtitle: "逐个端点探测，定位是哪一层拦住了", icon: "antenna.radiowaves.left.and.right") {
                if !upstream.isConfigured {
                    EmptyHint(
                        symbol: "person.crop.circle.badge.questionmark",
                        title: "还没有凭据",
                        detail: "去号池添加账号后，这里会逐个端点测给你看。",
                        tint: Theme.warning
                    )
                } else {
                    if engine.endpointChecks.isEmpty {
                        Text("点下面的按钮开始探测")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.muted(scheme))
                    } else {
                        ForEach(Array(engine.endpointChecks.enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(checkColor(row["ok"] == "1").opacity(0.9))
                                    .frame(width: 6, height: 6)
                                    .padding(.top, 4)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row["path"] ?? "—")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(Theme.foreground(scheme))
                                    Text(row["summary"] ?? "")
                                        .font(.system(size: 10))
                                        .foregroundColor(Theme.muted(scheme))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 4)
                                Text(row["status"] ?? "")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundColor(checkColor(row["ok"] == "1"))
                            }
                            GlassDivider()
                        }
                    }

                    Button {
                        engine.checkEndpoints()
                    } label: {
                        ActionCapsule(
                            text: engine.endpointChecks.isEmpty ? "开始探测" : "重新探测",
                            symbol: "bolt.horizontal",
                            prominent: true
                        )
                    }
                    .glassButton()
                }
            }

            PanelCard(title: "代理说明", icon: "arrow.triangle.swap") {
                Text("iOS 里 URLSession 跟随系统代理，App 无法单独指定。要让上游走代理，只能在系统 Wi-Fi 设置里配 HTTP 代理，或者用全局 VPN。这里不做假开关。")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.muted(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                GlassDivider()
                InfoRow(label: "上游地址", value: upstream.baseURL, mono: true)
                InfoRow(label: "HTTPS", value: upstream.normalizedBase?.scheme == "https" ? "是" : "否")
            }
        }
    }

    private func checkColor(_ ok: Bool) -> Color {
        ok ? Theme.success : Theme.danger
    }
}

