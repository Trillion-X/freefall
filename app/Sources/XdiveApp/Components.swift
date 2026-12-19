import XdiveClient
import XdiveCore
import SwiftUI

typealias P = Theme.Palette
typealias T = Theme.Typography

/// Sculptural geometric `xdive` brand emblem: precision twin-chevron Dive-X
/// set inside an obsidian optical jewel with a subtle prismatic specular rim.
struct XdiveMark: View {
    var size: CGFloat = 22
    var body: some View {
        let corner = max(5, round(size * 0.28))
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let prismRim = AngularGradient(
            colors: [
                P.emblemInk.opacity(0.42),
                P.hold.opacity(0.65),
                P.canopy.opacity(0.75),
                P.sky.opacity(0.70),
                P.emblemInk.opacity(0.28),
                P.emblemInk.opacity(0.42),
            ],
            center: .center,
            angle: .degrees(-35)
        )
        ZStack {
            shape.fill(P.emblemFill)
            // Soft internal optical refraction sheen in the top-right corner
            shape.fill(
                RadialGradient(
                    colors: [P.prismWarm.opacity(0.55), P.prismCobalt.opacity(0.25), Color.clear],
                    center: .topTrailing,
                    startRadius: 0,
                    endRadius: size * 0.95
                )
            )
            shape.fill(LinearGradient(colors: [P.buttonSheenTop, P.buttonSheenBottom], startPoint: .top, endPoint: .bottom))
            shape.strokeBorder(prismRim, lineWidth: 0.75)
            XdiveLogoShape()
                .fill(
                    LinearGradient(
                        colors: [P.emblemInk, P.emblemInk.opacity(0.86)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .padding(size * 0.21)
        }
        .frame(width: size, height: size)
        .shadow(color: P.buttonContact, radius: 1.5, y: 1)
        .accessibilityHidden(true)
    }
}

/// Backward-compatible alias for `XdiveMark` so every legacy call site wears the real `xdive` logo.
struct DropMark: View {
    var size: CGFloat = 16
    var body: some View {
        XdiveMark(size: size)
    }
}

struct Keycap: View {
    let text: String
    var lit = false
    var body: some View {
        Text(text)
            .font(T.mono)
            .foregroundStyle(P.ink2)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous).fill(P.glassWell))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous).stroke(lit ? P.canopy : P.glassBorder, lineWidth: lit ? 1.25 : 0.5))
    }
}

/// Single-row balanced mode selector on a translucent Liquid Glass track.
/// Zero dead whitespace, zero internal jargon ("Keep mouse", "Guide", "Take over").
/// Concentric geometry: 12pt track − 3pt padding = 9pt segments.
struct ModeSegments: View {
    @Binding var mode: InputMode
    var driveAllowed: Bool
    @State private var hovered: InputMode?

    private let modes: [InputMode] = [.background, .guide, .drive]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(modes, id: \.self) { m in
                let selected = mode == m
                let disabled = m == .drive && !driveAllowed
                Button { if !disabled { mode = m } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: m.symbol)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        Text(m.plainLabel)
                            .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(disabled ? P.ink3.opacity(0.6) : (selected ? P.ink : P.ink2))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background {
                        if selected {
                            GlassSurfaceBackground(elevated: true, cornerRadius: Theme.Radius.segment)
                        } else if hovered == m && !disabled {
                            RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous)
                                .fill(P.glassHover)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.segment, style: .continuous))
                }
                .buttonStyle(TactilePressStyle())
                .disabled(disabled)
                .onHover { isOver in hovered = isOver ? m : (hovered == m ? nil : hovered) }
                .help(disabled ? "Enable Take over in Settings first" : m.note)
                .accessibilityLabel(m.plainLabel)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .glassControlFace(elevated: false, cornerRadius: Theme.Radius.field)
        .animation(Theme.Motion.snappy, value: mode)
    }
}

extension InputMode {
    var symbol: String {
        switch self {
        case .dryRun: return "eye"
        case .background: return "square.stack"
        case .drive: return "cursorarrow"
        case .guide: return "hand.point.up.left"
        }
    }
    /// Internal/legacy mode title preserved for onboarding compatibility tests.
    var title: String {
        switch self {
        case .dryRun: return "Dry-run"
        case .background: return "Background"
        case .drive: return "Drive"
        case .guide: return "Guide"
        }
    }
    /// Plain human wording shown in the popover drawer (zero internal jargon).
    var plainLabel: String {
        switch self {
        case .background: return "Keep mouse"
        case .guide: return "Guide"
        case .drive: return "Take over"
        case .dryRun: return "Preview"
        }
    }
    var note: String {
        switch self {
        case .dryRun: return "Shows what it would do. Nothing is clicked."
        case .background: return "Acts in your apps while you keep working. Your pointer stays put."
        case .drive: return "Uses your real mouse and keyboard. Move to take over."
        case .guide: return "Explains, points and draws. You do the clicking; it never acts."
        }
    }
}

/// Tactile press scale (0.96, 140ms ease-out), respecting Reduce Motion.
struct TactilePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Compact glass icon-or-pill button with hover highlight, press scale, tooltip and a11y label.
struct GlassActionButton: View {
    let icon: String
    var label: String? = nil
    let tooltip: String
    var destructive = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                if let label {
                    Text(label)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(destructive && hovered ? P.cutaway : (hovered ? P.ink : P.ink2))
            .padding(.horizontal, label == nil ? 0 : 6)
            .frame(minWidth: 28, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(hovered ? (destructive ? P.cutaway.opacity(0.12) : P.glassHover) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(label ?? tooltip)
    }
}

/// 16 pt disciplined monochrome status glyph for a step or task:
/// done = quiet monochrome check, active = single accent pulse dot,
/// waiting = crisp monochrome ring + dot, todo = hairline outline, failed = error cross.
struct StepGlyph: View {
    let status: Step.Status
    var time: Double = 0
    var body: some View {
        ZStack {
            switch status {
            case .done:
                Circle().fill(P.glassElevated)
                Circle().stroke(P.glassBorder, lineWidth: 0.75)
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(P.ink2)
            case .active:
                Circle().fill(P.glassElevated)
                Circle().stroke(P.hairlineStrong, lineWidth: 1.25).padding(0.75)
                Circle().fill(P.canopy).frame(width: 5.5, height: 5.5)
                    .opacity(Theme.Motion.reduce ? 1 : 0.5 + 0.5 * cos(time * 4))
            case .waiting:
                Circle().fill(P.glassElevated)
                Circle().stroke(P.ink, lineWidth: 1.5).padding(1)
                Circle().fill(P.ink).frame(width: 4.5, height: 4.5)
            case .todo:
                Circle().stroke(P.hairlineStrong, lineWidth: 1.1).padding(1.25)
            case .failed:
                Circle().fill(P.glassElevated)
                Circle().stroke(P.cutaway.opacity(0.65), lineWidth: 1.0).padding(0.75)
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).foregroundStyle(P.cutaway)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let text: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(text).font(T.caption).foregroundStyle(P.ink3)
            Spacer()
            trailing
        }
    }
}

/// ONE canonical Liquid Glass surface primitive: tonal depth first, zero double borders.
/// Quiet controls rely on clean tonal separation alone; elevated/selected controls add
/// a whisper-soft top-only specular catchlight (fading to clear by 35% height) + contact shadow.
struct GlassSurfaceBackground: View {
    var elevated: Bool = false
    var hovered: Bool = false
    var cornerRadius: CGFloat = Theme.Radius.button

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(elevated ? P.glassElevated : (hovered ? P.glassHover : P.glassWell))
                .shadow(color: elevated ? P.buttonContact : .clear, radius: elevated ? 2 : 0, y: elevated ? 1 : 0)
            if elevated {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [P.glassRim.opacity(0.65), P.glassRim.opacity(0.14), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            }
        }
    }
}

/// Shared Trillion `screen-look` button face (`ButtonFace.swift` / `resolveScreenLookButton`):
/// continuous rounded rectangle (never a capsule), fill, top-to-bottom sheen, 1pt border,
/// top inside highlight line, and contact + soft drop shadow.
extension View {
    func glassControlFace(elevated: Bool = false, hovered: Bool = false, cornerRadius: CGFloat = Theme.Radius.button) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(GlassSurfaceBackground(elevated: elevated, hovered: hovered, cornerRadius: cornerRadius))
            .contentShape(shape)
    }

    func buttonFace(primary: Bool, pressed: Bool, cornerRadius: CGFloat = Theme.Radius.button) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background {
                if primary {
                    ZStack {
                        shape.fill(pressed ? P.canopyDeep : P.canopy)
                            .shadow(color: P.buttonContact, radius: 0.5, y: 1)
                            .shadow(color: P.buttonShadow, radius: 4, y: 3)
                        shape.fill(LinearGradient(colors: [P.buttonSheenTop, P.buttonSheenBottom], startPoint: .top, endPoint: .bottom))
                        shape.inset(by: 0.5).stroke(pressed ? P.buttonPressedHighlight : P.buttonHighlight, lineWidth: 1)
                            .offset(y: 1)
                            .mask(shape)
                        shape.strokeBorder(P.buttonEdge, lineWidth: 1)
                    }
                } else {
                    GlassSurfaceBackground(elevated: true, cornerRadius: cornerRadius)
                }
            }
            .contentShape(shape)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(P.buttonPrimaryText)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .buttonFace(primary: true, pressed: configuration.isPressed)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct SecondaryButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(P.ink)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .buttonFace(primary: false, pressed: configuration.isPressed)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct LinkButton: ButtonStyle {
    var color: Color = P.ink2
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(T.callout).foregroundStyle(color).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Canonical divider-free Liquid Glass card container for stacked `UnifiedActionRow` lists
/// (shared by Settings > Profiles and Onboarding > Pick your agent).
struct UnifiedActionCard<Content: View>: View {
    var spacing: CGFloat = 4
    var showBorder: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        VStack(spacing: spacing) {
            content()
        }
        .padding(6)
        .background {
            if showBorder {
                ZStack {
                    shape.fill(P.glassWell)
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [P.glassRim.opacity(0.55), P.glassBorder, P.glassBorder.opacity(0.45)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
            } else {
                GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card)
            }
        }
        .clipShape(shape)
    }
}

/// Monochrome SF Symbol glyph styled for `UnifiedActionRow`'s 32×32 icon tile.
struct UnifiedRowSymbolIcon: View {
    let symbol: String
    var selected: Bool = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(selected ? P.buttonPrimaryText : P.ink)
    }
}

/// Uniform continuous rounded-square secondary action button for `UnifiedActionRow`.
struct UnifiedRowSecondaryAction: View {
    let title: String
    var minWidth: CGFloat = 72
    var accessibilityLabelText: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(minWidth: minWidth)
        }
        .buttonStyle(SecondaryButton())
        .accessibilityLabel(accessibilityLabelText ?? title)
    }
}

/// Canonical divider-free action row shared across Settings > Profiles and Onboarding:
/// uniform 32×32 continuous rounded-square icon tile, crisp left title + optional plain status
/// (`Ready` / `Not set up`), subtle rounded hover well (`Theme.Radius.button`), and uniform
/// right-aligned control slot.
struct UnifiedActionRow<Icon: View, Trailing: View>: View {
    let title: String
    var status: String? = nil
    var statusActive: Bool = false
    var selected: Bool = false
    var verticalPadding: CGFloat = 6
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let trailing: () -> Trailing

    @State private var hovered = false

    var body: some View {
        HStack(spacing: Theme.Space.s12) {
            icon()
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(selected ? P.canopy : P.glassElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .strokeBorder(selected ? Color.clear : P.glassBorder, lineWidth: 0.5)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)

                if let status {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusActive ? P.landed : P.ink3.opacity(0.45))
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(status)
                            .font(T.callout)
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: Theme.Space.s8)

            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, verticalPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(hovered ? P.glassHover : Color.clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .onHover { hovered = $0 }
    }
}

extension UnifiedActionRow where Icon == UnifiedRowSymbolIcon, Trailing == UnifiedRowSecondaryAction {
    init(
        symbol: String,
        title: String,
        status: String? = nil,
        statusActive: Bool = false,
        actionTitle: String,
        actionMinWidth: CGFloat = 72,
        actionAccessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.status = status
        self.statusActive = statusActive
        self.selected = false
        self.verticalPadding = 6
        self.icon = { UnifiedRowSymbolIcon(symbol: symbol, selected: false) }
        self.trailing = {
            UnifiedRowSecondaryAction(
                title: actionTitle,
                minWidth: actionMinWidth,
                accessibilityLabelText: actionAccessibilityLabel,
                action: action
            )
        }
    }
}

/// Canonical concentric rounded-square Trillion switch track matching `Theme.Radius.button`:
/// 44×22pt `RoundedRectangle(cornerRadius: 7, style: .continuous)` track with 2pt inset,
/// concentric 22×18pt `RoundedRectangle(cornerRadius: 5, style: .continuous)` thumb
/// (`outerRadius 7 - inset 2 = innerRadius 5`) translating 0 ↔ 18pt, 2.8× sliding two-stop
/// gradient track, crisp outlined off-track + dimmed flat off-thumb, layered on-thumb
/// elevation shadows, and cubic-bezier(0.26, 0.75, 0.38, 0.45) motion (250ms on / 125ms off).
struct CanopySwitchTrack: View {
    let isOn: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var switchMuted: Color {
        P.ink3.opacity(0.22)
    }

    private var offBorder: Color {
        P.ink3.opacity(0.55)
    }

    private var offThumbFill: Color {
        // Matches `color-mix(in oklch, var(--color-muted-foreground, #737373) 60%, #fff)`
        colorScheme == .dark
            ? Color(.sRGB, red: 0.62, green: 0.62, blue: 0.65, opacity: 1)
            : Color(.sRGB, red: 0.67, green: 0.67, blue: 0.69, opacity: 1)
    }

    private var gradientOffsetX: CGFloat {
        isOn ? 0 : -(CanopySwitch.trackWidth * (CanopySwitch.gradientScale - 1))
    }

    private var thumbOffsetX: CGFloat {
        isOn ? CanopySwitch.thumbTravel : 0
    }

    var body: some View {
        let trackShape = RoundedRectangle(cornerRadius: CanopySwitch.trackCornerRadius, style: .continuous)
        let thumbShape = RoundedRectangle(cornerRadius: CanopySwitch.thumbCornerRadius, style: .continuous)
        let motion = CanopySwitch.motion(isOn: isOn, reduceMotion: reduceMotion)

        ZStack(alignment: .leading) {
            // Sliding 2.8× two-stop gradient track (switchColor 35% -> switchMuted 65%)
            LinearGradient(
                stops: [
                    .init(color: P.canopy, location: 0.35),
                    .init(color: switchMuted, location: 0.65),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: CanopySwitch.trackWidth * CanopySwitch.gradientScale, height: CanopySwitch.trackHeight)
            .offset(x: gradientOffsetX)
            .frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight, alignment: .leading)
            .clipShape(trackShape)

            // Track inset bevel/shadow (on) vs clear 1.5pt muted outline (off)
            if isOn {
                trackShape
                    .strokeBorder(Color.black.opacity(0.05), lineWidth: 1)
                    .frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight)
                trackShape
                    .stroke(Color.black.opacity(0.10), lineWidth: 1.5)
                    .blur(radius: 1.0)
                    .offset(y: 1.5)
                    .frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight)
                    .mask(trackShape.frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight))
            } else {
                trackShape
                    .strokeBorder(offBorder, lineWidth: CanopySwitch.offBorderWidth)
                    .frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight)
            }

            // Concentric 22×18pt rounded-square thumb (r = 5pt inside r = 7pt track with 2pt inset)
            thumbShape
                .fill(isOn ? Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1) : offThumbFill)
                .frame(width: CanopySwitch.thumbWidth, height: CanopySwitch.thumbHeight)
                .shadow(color: isOn ? .black.opacity(0.08) : .clear, radius: 0.5, x: 0, y: 0)
                .shadow(color: isOn ? .black.opacity(0.12) : .clear, radius: 1, x: 0, y: 1)
                .shadow(color: isOn ? .black.opacity(0.18) : .clear, radius: 2.5, x: 0.5, y: 1.5)
                .padding(.leading, CanopySwitch.trackInset)
                .offset(x: thumbOffsetX)
        }
        .frame(width: CanopySwitch.trackWidth, height: CanopySwitch.trackHeight, alignment: .leading)
        .contentShape(trackShape)
        .opacity(isEnabled ? 1.0 : 0.5)
        .animation(motion, value: isOn)
    }
}

/// Canonical concentric rounded-square Trillion switch tinted Canopy in every window state.
struct CanopySwitch: ToggleStyle {
    static let trackWidth: CGFloat = 44
    static let trackHeight: CGFloat = 22
    static let trackCornerRadius: CGFloat = 7
    static let thumbWidth: CGFloat = 22
    static let thumbHeight: CGFloat = 18
    static let thumbCornerRadius: CGFloat = 5
    static let trackInset: CGFloat = 2
    static let gradientScale: CGFloat = 2.8
    static let offBorderWidth: CGFloat = 1.5
    static let onDuration: Double = 0.25
    static let offDuration: Double = 0.125

    static var thumbTravel: CGFloat {
        trackWidth - thumbWidth - (trackInset * 2)
    }

    static func motion(isOn: Bool, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .timingCurve(0.26, 0.75, 0.38, 0.45, duration: isOn ? onDuration : offDuration)
    }

    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Button { configuration.isOn.toggle() } label: {
                CanopySwitchTrack(isOn: configuration.isOn)
            }
            .buttonStyle(.plain)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

struct FormHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(T.caption).foregroundStyle(P.ink3) }
}

func formatDuration(_ s: Double) -> String {
    if s < 10 { return String(format: "%.1f s", s) }
    if s < 60 { return String(format: "%.0f s", s) }
    if s < 3600 { return String(format: "%.0f min", s / 60) }
    return String(format: "%.0f h", s / 3600)
}
