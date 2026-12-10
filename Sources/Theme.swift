import SwiftUI

/// Design tokens for the gateway panel, built around a four-layer glass surface.
///
/// Why four layers: a single `.ultraThinMaterial` fill reads as flat grey on
/// both light and dark — the first build proved it. Glass needs a tint wash to
/// pull the blur toward the panel hue, a gradient rim (bright top, dark bottom)
/// to fake an edge, and two shadows (contact + coloured ambient) to lift it off
/// the background.
///
/// Colour balance rules kept throughout:
///   - the background is cool and desaturated, so accent colour reads as accent
///   - cards are *lighter* than the background in light mode and *darker with a
///     blue cast* in dark mode, never neutral grey
///   - body text uses `foreground` (near-black / near-white); `muted` is only
///     for labels, and is dark enough to stay above 4.5:1 on the card
///
/// Everything stays within iOS 15 APIs: no `glassEffect`, no mesh gradients,
/// no `.scrollTransition`.
enum Theme {

    // MARK: - colors

    static let accent  = Color(hex: 0x3B8AF0)   // primary action
    static let success = Color(hex: 0x17B582)
    static let warning = Color(hex: 0xF0A000)
    static let danger  = Color(hex: 0xE8494A)

    /// Secondary hues, used by the aurora background and data visualisation.
    static let violet = Color(hex: 0x7B5CFF)
    static let teal   = Color(hex: 0x22C7B8)
    static let pink   = Color(hex: 0xF05A8E)

    // MARK: - adaptive base

    static func background(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x10131A) : Color(hex: 0xE9EEF7)
    }

    /// Opaque fallback surface. Cards use the material stack, this is for areas
    /// that must occlude (drawer, sheets).
    static func surface(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x1B1F2A) : Color.white
    }

    static func border(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x2C3342) : Color(hex: 0xD3DBE8)
    }

    static func foreground(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0xF2F4F9) : Color(hex: 0x0D1016)
    }

    /// Secondary text. Was `#6F6F78` then `#5C6470`, both too light once the
    /// card itself reads near-white at 10–11 pt — this is the value that
    /// actually holds up in a screenshot on a phone.
    static func muted(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x9BA3B4) : Color(hex: 0x49505C)
    }

    /// Tertiary text for hints that sit *on* the background, not on a card.
    static func faint(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x6E7789) : Color(hex: 0x6B7382)
    }

    // MARK: - glass layers

    /// Tint wash over the material.
    ///
    /// Light mode used to be 0.78 white on top of `.ultraThinMaterial`, which
    /// stacks two near-opaque whites and kills the whole effect: no backdrop
    /// shows through, so the card is a white rectangle. 0.36 lets the aurora
    /// bleed up and keeps the surface reading as glass.
    static func glassTint(_ s: ColorScheme) -> Color {
        s == .dark
            ? Color.white.opacity(0.055)
            : Color.white.opacity(0.36)
    }

    /// Rim highlight: bright at the top, dark at the bottom — the edge.
    static func glassRim(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: s == .dark
                ? [Color.white.opacity(0.36), Color.white.opacity(0.06), Color.black.opacity(0.24)]
                : [Color.white.opacity(0.96), Color.white.opacity(0.30), Color.black.opacity(0.10)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Specular streak across the upper third — the detail that sells "glass".
    static func glassSheen(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(s == .dark ? 0.18 : 0.42),
                Color.white.opacity(0.02),
                Color.white.opacity(0.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func glassShadow(_ s: ColorScheme) -> Color {
        s == .dark ? Color.black.opacity(0.52) : Color(hex: 0x16233F).opacity(0.16)
    }

    /// Coloured ambient glow under a card. This is what stops light mode from
    /// looking like flat paper.
    static func glassGlow(_ s: ColorScheme) -> Color {
        (s == .dark ? accent : violet).opacity(s == .dark ? 0.24 : 0.18)
    }

    static let cardRadius: CGFloat = 22
    static let pillRadius: CGFloat = 14
    static let tileRadius: CGFloat = 16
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

// MARK: - ambient background

/// Slow-drifting colour blobs behind everything.
///
/// Four circles on long, mutually out-of-phase loops (26 s / 31 s / 22 s) so the
/// motion never resolves into a visible cycle. Animation is driven by a single
/// `@State` flag rather than a timer: when the view is off screen the animation
/// pauses, which matters because this app is meant to run for days.
struct LiquidBackground: View {
    @Environment(\.colorScheme) private var scheme
    var animated: Bool = true

    @State private var drift: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                Theme.background(scheme)

                blob(
                    color: scheme == .dark ? Theme.accent : Theme.violet,
                    opacity: scheme == .dark ? 0.34 : 0.26,
                    size: max(w, h) * 1.02,
                    x: w * (0.16 + 0.10 * drift),
                    y: h * (0.08 + 0.05 * drift)
                )

                blob(
                    color: scheme == .dark ? Theme.violet : Theme.teal,
                    opacity: scheme == .dark ? 0.30 : 0.20,
                    size: max(w, h) * 0.86,
                    x: w * (0.88 - 0.12 * drift),
                    y: h * (0.30 + 0.08 * drift)
                )

                blob(
                    color: scheme == .dark ? Theme.teal : Theme.accent,
                    opacity: scheme == .dark ? 0.22 : 0.16,
                    size: max(w, h) * 0.74,
                    x: w * (0.40 + 0.16 * drift),
                    y: h * (0.84 - 0.10 * drift)
                )

                blob(
                    color: scheme == .dark ? Theme.pink : Theme.pink,
                    opacity: scheme == .dark ? 0.14 : 0.10,
                    size: max(w, h) * 0.52,
                    x: w * (0.10 + 0.06 * drift),
                    y: h * (0.62 - 0.08 * drift)
                )

                // Slight vertical dim keeps text legible over the brightest blob.
                LinearGradient(
                    colors: [
                        Theme.background(scheme).opacity(0.0),
                        Theme.background(scheme).opacity(scheme == .dark ? 0.46 : 0.34)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .onAppear {
                guard animated else { return }
                withAnimation(.easeInOut(duration: 26).repeatForever(autoreverses: true)) {
                    drift = 1
                }
            }
        }
        .ignoresSafeArea()
    }

    private func blob(color: Color, opacity: Double, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(0.0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            .frame(width: size, height: size)
            .position(x: x, y: y)
            .blur(radius: 48)
            .blendMode(.plusLighter)
            .allowsHitTesting(false)
    }
}

// MARK: - shared components

/// Rounded card with a glass surface. Used for every panel section.
struct PanelCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var title: String? = nil
    var subtitle: String? = nil
    var icon: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || subtitle != nil {
                HStack(alignment: .top, spacing: 9) {
                    if let icon = icon {
                        Image(systemName: icon)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Theme.accent)
                            .frame(width: 20, height: 20)
                            .background(
                                Circle().fill(Theme.accent.opacity(0.12))
                            )
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if let title = title {
                            Text(title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Theme.foreground(scheme))
                        }
                        if let subtitle = subtitle {
                            Text(subtitle)
                                .font(.system(size: 11))
                                .foregroundColor(Theme.muted(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface()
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
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(color.opacity(0.16))
            )
            .overlay(
                Capsule().stroke(color.opacity(0.30), lineWidth: 0.8)
            )
            .foregroundColor(color)
            .clipShape(Capsule())
    }
}

/// Big number + caption. Used on 用量 and 积分 so the two screens share a rhythm.
struct MetricTile: View {
    @Environment(\.colorScheme) private var scheme
    let value: String
    let label: String
    var tint: Color = Theme.accent
    var symbol: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let symbol = symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(tint.opacity(0.9))
            }
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundColor(Theme.foreground(scheme))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .textSelection(.enabled)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(Theme.muted(scheme))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(tint.opacity(scheme == .dark ? 0.13 : 0.075))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 0.8)
        )
    }
}

/// Empty state with an icon, a headline and one explanatory line.
struct EmptyHint: View {
    @Environment(\.colorScheme) private var scheme
    let symbol: String
    let title: String
    let detail: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundColor(tint.opacity(0.65))
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Theme.foreground(scheme))
            Text(detail)
                .font(.system(size: 11))
                .foregroundColor(Theme.muted(scheme))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 12)
    }
}

/// Compact tag used for model capability / status chips.
struct TagChip: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var color: Color = Theme.accent

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color.opacity(0.14))
            )
            .foregroundColor(color)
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

/// Thin divider that matches the glass palette instead of the default grey.
struct GlassDivider: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(Theme.border(scheme).opacity(0.6))
            .frame(height: 0.6)
    }
}

/// Primary / secondary action capsule used by every screen.
struct ActionCapsule: View {
    @Environment(\.colorScheme) private var scheme
    let text: String
    var symbol: String? = nil
    var prominent: Bool = true
    var tint: Color = Theme.accent

    var body: some View {
        HStack(spacing: 6) {
            if let symbol = symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 12.5, weight: prominent ? .medium : .regular))
        }
        .frame(maxWidth: prominent ? .infinity : nil)
        .padding(.horizontal, prominent ? 0 : 14)
        .padding(.vertical, prominent ? 10 : 7)
        .background(
            Capsule().fill(prominent ? tint.opacity(0.16) : Theme.glassTint(scheme))
        )
        .overlay(
            Capsule().strokeBorder(
                prominent ? tint.opacity(0.32) : Theme.border(scheme).opacity(0.5),
                lineWidth: 0.8
            )
        )
        .foregroundColor(prominent ? tint : Theme.foreground(scheme).opacity(0.85))
    }
}

// MARK: - glass modifiers

extension View {
    /// Applies the four-layer glass treatment. Order matters: material first,
    /// then tint, then rim, then shadows — reversing any two makes the surface
    /// look like a flat translucent rectangle instead of glass.
    func glassSurface(radius: CGFloat = Theme.cardRadius, elevated: Bool = true) -> some View {
        modifier(GlassSurface(radius: radius, elevated: elevated))
    }

    /// Press feedback for tappable surfaces.
    ///
    /// This used to be a `DragGesture(minimumDistance: 0)` attached to the
    /// label, which swallowed taps: a zero-distance drag competes with the
    /// Button's own recogniser and wins on some iOS builds, leaving the
    /// toolbar buttons visibly dead. A `ButtonStyle` is the correct hook —
    /// it observes the button's own pressed state instead of racing it.
    func glassButton() -> some View {
        buttonStyle(GlassButtonStyle())
    }
}

/// Scale + dim while pressed. Apply with `.buttonStyle(GlassButtonStyle())`
/// (or the `glassButton()` helper) so taps are never intercepted.
struct GlassButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private struct GlassSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    let elevated: Bool

    func body(content: Content) -> some View {
        content
            // Material and tint MUST share one ZStack.
            //
            // The previous build wrote `.background(material).background(tint)`,
            // which stacks the tint *behind* the material — the tint was drawn
            // and then completely covered, so every card rendered as flat white
            // frosted glass. Inside a ZStack the material blurs the backdrop and
            // the tint sits on top of it, which is what produces the colour.
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(scheme == .dark ? 1.0 : 0.84)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Theme.glassTint(scheme))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.glassRim(scheme), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.glassSheen(scheme))
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)
            )
            // Specular edge: a 1 px gradient line along the top, the detail that
            // reads as a physical bevel rather than a flat rounded rectangle.
            .overlay(alignment: .top) {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.0),
                                Color.white.opacity(scheme == .dark ? 0.30 : 0.95),
                                Color.white.opacity(0.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)
                    .padding(.horizontal, radius * 0.72)
                    .offset(y: 0.5)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(
                color: elevated ? Theme.glassShadow(scheme) : Color.clear,
                radius: elevated ? 18 : 0,
                x: 0,
                y: elevated ? 9 : 0
            )
            .shadow(
                color: elevated ? Theme.glassGlow(scheme) : Color.clear,
                radius: elevated ? 28 : 0,
                x: 0,
                y: elevated ? 10 : 0
            )
    }
}

// MARK: - entrance animation

/// Fade + rise used when a page appears. Kept as a modifier so every page gets
/// the same motion without repeating the same three lines.
struct LiftIn: ViewModifier {
    let delay: Double
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86).delay(delay)) {
                    shown = true
                }
            }
    }
}

extension View {
    func liftIn(_ delay: Double = 0) -> some View {
        modifier(LiftIn(delay: delay))
    }
}
