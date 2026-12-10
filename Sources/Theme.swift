import SwiftUI

/// Design tokens mirrored from the WorkBuddy2API web panel, extended with a
/// "liquid glass" surface system.
///
/// The glass look is built from four stacked layers, because a single
/// `.ultraThinMaterial` fill reads as flat grey on both light and dark:
///
///   1. `.ultraThinMaterial`  — real backdrop blur, keeps motion behind cards
///   2. a tint wash           — pushes the blur toward the panel's hue
///   3. a gradient hairline   — bright top edge, dark bottom edge (the "rim")
///   4. two shadows           — contact shadow + coloured ambient glow
///
/// Everything here stays within iOS 15 APIs: no `glassEffect`, no mesh
/// gradients, no `.scrollTransition`.
enum Theme {

    // MARK: - colors

    static let accent  = Color(hex: 0x3987E5)   // oklch(62.04% .195 253.83)
    static let success = Color(hex: 0x1BAF7A)   // oklch(73.29% .1935 150.81)
    static let warning = Color(hex: 0xEDA100)   // oklch(78.19% .1585 72.33)
    static let danger  = Color(hex: 0xE34948)   // oklch(65.32% .2328 25.74)

    /// Secondary accent used by the background aurora only.
    static let violet = Color(hex: 0x7C5CFF)
    static let teal   = Color(hex: 0x2FD3C0)

    // MARK: - adaptive base

    static func background(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x16181F) : Color(hex: 0xF4F6FA)
    }

    static func surface(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x232732) : Color.white
    }

    static func border(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0x343A47) : Color(hex: 0xE6EAF1)
    }

    static func foreground(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0xF5F6F9) : Color(hex: 0x111114)
    }

    static func muted(_ s: ColorScheme) -> Color {
        s == .dark ? Color(hex: 0xADB2BE) : Color(hex: 0x6F6F78)
    }

    // MARK: - glass layers

    /// Tint wash laid over the material so a card never reads as neutral grey.
    static func glassTint(_ s: ColorScheme) -> Color {
        s == .dark
            ? Color.white.opacity(0.085)
            : Color.white.opacity(0.72)
    }

    /// Rim highlight: brighter than the fill at the top, fading out downward.
    static func glassRim(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: s == .dark
                ? [Color.white.opacity(0.34), Color.white.opacity(0.06), Color.black.opacity(0.16)]
                : [Color.white.opacity(0.95), Color.white.opacity(0.35), Color.black.opacity(0.05)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Specular streak across the upper third — the detail that sells "glass".
    static func glassSheen(_ s: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(s == .dark ? 0.20 : 0.55),
                Color.white.opacity(0.0),
                Color.white.opacity(0.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func glassShadow(_ s: ColorScheme) -> Color {
        s == .dark ? Color.black.opacity(0.42) : Color.black.opacity(0.08)
    }

    static func glassGlow(_ s: ColorScheme) -> Color {
        (s == .dark ? accent : violet).opacity(s == .dark ? 0.16 : 0.10)
    }

    /// Corner radius used by every glass surface. One value keeps the rhythm
    /// consistent as cards stack.
    static let cardRadius: CGFloat = 22
    static let pillRadius: CGFloat = 14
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
/// Two circles move on a long, out-of-phase loop (24 s and 31 s) so the motion
/// never resolves into a visible cycle. Animation is driven by a single
/// `@State` flag rather than a timer: when the view is not on screen the
/// animation pauses, which matters because this app is meant to run for days.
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
                    opacity: scheme == .dark ? 0.38 : 0.24,
                    size: max(w, h) * 0.95,
                    x: w * (0.18 + 0.10 * drift),
                    y: h * (0.10 + 0.05 * drift)
                )

                blob(
                    color: scheme == .dark ? Theme.violet : Theme.teal,
                    opacity: scheme == .dark ? 0.32 : 0.18,
                    size: max(w, h) * 0.85,
                    x: w * (0.86 - 0.12 * drift),
                    y: h * (0.34 + 0.08 * drift)
                )

                blob(
                    color: scheme == .dark ? Theme.teal : Theme.accent,
                    opacity: scheme == .dark ? 0.24 : 0.14,
                    size: max(w, h) * 0.70,
                    x: w * (0.42 + 0.16 * drift),
                    y: h * (0.86 - 0.10 * drift)
                )

                // Slight vertical dim keeps text legible over the brightest blob.
                LinearGradient(
                    colors: [
                        Theme.background(scheme).opacity(0.0),
                        Theme.background(scheme).opacity(scheme == .dark ? 0.42 : 0.30)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .onAppear {
                guard animated else { return }
                withAnimation(.easeInOut(duration: 24).repeatForever(autoreverses: true)) {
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
            .blur(radius: 42)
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
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || subtitle != nil {
                VStack(alignment: .leading, spacing: 3) {
                    if let title = title {
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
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
                Capsule().stroke(color.opacity(0.28), lineWidth: 0.8)
            )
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
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.glassTint(scheme))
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
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(
                color: elevated ? Theme.glassShadow(scheme) : Color.clear,
                radius: elevated ? 16 : 0,
                x: 0,
                y: elevated ? 8 : 0
            )
            .shadow(
                color: elevated ? Theme.glassGlow(scheme) : Color.clear,
                radius: elevated ? 22 : 0,
                x: 0,
                y: elevated ? 4 : 0
            )
    }
}

private struct GlassPressable: ViewModifier {
    /// Kept only so old call sites fail loudly instead of silently: the
    /// gesture-based press effect broke tap handling, see `glassButton()`.
    func body(content: Content) -> some View {
        content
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
