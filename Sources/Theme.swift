import SwiftUI

/// Design tokens mirrored from the WorkBuddy2API web panel.
/// The panel uses oklch colors from HeroUI/Tailwind; these are the sRGB
/// equivalents taken from the compiled stylesheet.
enum Theme {

    // MARK: - colors

    static let accent  = Color(hex: 0x3987E5)   // oklch(62.04% .195 253.83)
    static let success = Color(hex: 0x1BAF7A)   // oklch(73.29% .1935 150.81)
    static let warning = Color(hex: 0xEDA100)   // oklch(78.19% .1585 72.33)
    static let danger  = Color(hex: 0xE34948)   // oklch(65.32% .2328 25.74)

    // MARK: - adaptive surfaces

    static func background(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x0F0F11) : Color(hex: 0xF7F7F7)
    }

    static func surface(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x1F1F24) : Color.white
    }

    static func border(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x2E2E34) : Color(hex: 0xEFEFEF)
    }

    static func foreground(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0xF2F2F4) : Color(hex: 0x111114)
    }

    static func muted(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0xA5A5AD) : Color(hex: 0x6F6F78)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

// MARK: - shared components

/// Rounded card that matches the panel's `.card` look.
struct PanelCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var title: String? = nil
    var subtitle: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || subtitle != nil {
                VStack(alignment: .leading, spacing: 3) {
                    if let title = title {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.foreground(scheme))
                    }
                    if let subtitle = subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.muted(scheme))
                    }
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface(scheme))
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.border(scheme), lineWidth: 1)
        )
    }
}

/// Small status pill, e.g. "运行中" / "已停止".
struct StatusPill: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14))
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

/// Label / value row used inside cards.
struct InfoRow: View {
    @Environment(\.colorScheme) private var scheme
    let label: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(Theme.muted(scheme))
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12))
                .foregroundColor(Theme.foreground(scheme))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
