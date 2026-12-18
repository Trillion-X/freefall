import AppKit
import SwiftUI

/// Legacy geometric teardrop shape retained only for backward symbol compatibility.
public struct DropShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let k = rect.width / 28
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.move(to: p(3, 3))
        path.addLine(to: p(18.43, 7.34))
        let c = p(16, 16)
        let a0 = atan2(7.34 - 16, 18.43 - 16)
        let a1 = atan2(18.43 - 16, 7.34 - 16)
        path.addArc(center: c, radius: 9 * k, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Inner micro-glyph: pause bars, check or "!" when a non-listening state needs a clear icon.
struct BuddyGlyph: View {
    let state: BuddyState
    var body: some View {
        Group {
            switch state {
            case .paused, .waiting:
                HStack(spacing: 2.2) {
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.0, height: 6.5)
                    RoundedRectangle(cornerRadius: 0.8).frame(width: 2.0, height: 6.5)
                }
            case .error:
                Text("!").font(.system(size: 10, weight: .heavy))
            case .done:
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy))
            default:
                EmptyView()
            }
        }
        .foregroundStyle(Theme.Palette.ink)
        .transition(.scale.combined(with: .opacity))
    }
}

/// On-screen companion presence — Trillion X Liquid Glass + LivingSignal halo (replaces legacy Freefall red teardrop).
/// Renders the canonical hollow multi-strand `LivingOrbView` when listening/active, and a calm dimensional
/// prismatic Liquid Glass micro-beacon at rest.
public struct BuddyView: View {
    public let state: BuddyState
    public var micLevel: Double = 0
    public var time: Double = 0
    public var breath: Double = 0
    public var burst: Double? = nil  // seconds since a done burst started

    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0, burst: Double? = nil) {
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
    }

    private var stateAccent: Color {
        switch state {
        case .waiting, .paused: return Theme.Palette.hold
        case .error: return Theme.Palette.cutaway
        case .done: return Theme.Palette.landed
        case .listening, .working, .thinking: return Theme.Palette.canopy
        case .idle: return Theme.Palette.prismCobalt
        }
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        let level = LivingSignalMath.clamp01(state == .listening ? max(0.32, micLevel) : (state == .working || state == .thinking ? 0.28 : 0.10))
        let bands: [Double] = (0..<12).map { i in
            let wave = reduce ? 0.7 : (0.65 + 0.35 * sin(time * 4.6 + Double(i) * 0.55))
            return LivingSignalMath.clamp01(level * wave)
        }
        ZStack {
            if let b = burst, b < 0.6 {
                Circle()
                    .stroke(Theme.Palette.landed.opacity(0.65 * (1 - b / 0.6)), lineWidth: 1.5)
                    .frame(width: 24, height: 24)
                    .scaleEffect(0.7 + 1.5 * (b / 0.6))
            }

            if state == .listening || state == .thinking || state == .working {
                // Canonical hollow ~20-thread prismatic silk halo — no solid disk, no legacy red drop.
                LivingOrbView(
                    level: level,
                    bands: bands,
                    time: time,
                    strandCount: 16,
                    strength: state == .listening ? 0.92 : 0.74,
                    reduceMotion: reduce
                )
                .frame(width: 32, height: 32)
            } else {
                // Calm dimensional Liquid Glass micro-orb at rest / waiting / done / error.
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Theme.Palette.prismWarm.opacity(0.55),
                                        stateAccent.opacity(0.70),
                                        Theme.Palette.prismCobalt.opacity(0.50),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.25
                            )
                    )
                    .shadow(color: stateAccent.opacity(0.28), radius: 7, y: 2)
            }

            BuddyGlyph(state: state)
        }
        .frame(width: 32, height: 32)
        .scaleEffect(1 + 0.03 * breath)
        .offset(y: -1.2 * breath)
        .animation(.easeInOut(duration: Theme.Duration.fast), value: state)
        .accessibilityHidden(true)
    }
}

/// Borderless tonal Liquid Glass surface helper shared across overlay pills and floating screen-layer cards.
private struct LiquidOverlaySurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let material: Material
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(material)
                    shape.fill(Theme.Palette.glassWell.opacity(0.42))
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [
                        Color.clear,
                        Theme.Palette.glassRim.opacity(0.85),
                        Color.clear,
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 0.75)
                .padding(.horizontal, max(8, radius * 0.6))
                .allowsHitTesting(false)
            }
            .clipShape(shape)
            .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
    }
}

/// Floating Liquid Glass status capsule under the companion:
/// Shows a compact living wave when listening (zero redundant "Listening" text),
/// or calm state text + quiet stop control while working/thinking.
public struct LabelPill: View {
    public let state: BuddyState
    public let text: String
    public var time: Double = 0
    public var micLevel: Double = 0
    public var onStop: () -> Void

    public init(state: BuddyState, text: String, time: Double = 0, micLevel: Double = 0, onStop: @escaping () -> Void) {
        self.state = state
        self.text = text
        self.time = time
        self.micLevel = micLevel
        self.onStop = onStop
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        let level = LivingSignalMath.clamp01(max(0.36, micLevel))
        let bands: [Double] = (0..<12).map { i in
            let spread = 1.0 - abs(Double(i) - 5.5) / 6.5
            let ripple = reduce ? 0.75 : (0.70 + 0.30 * sin(time * 6.2 + Double(i) * 0.65))
            return LivingSignalMath.clamp01(level * spread * ripple)
        }

        HStack(spacing: 8) {
            if state == .listening {
                CenterWaveView(
                    signal: bands,
                    accent: Theme.Palette.canopy,
                    active: true,
                    compact: true,
                    time: time,
                    reduceMotion: reduce
                )
                .frame(width: 72, height: 18)
            } else {
                Circle()
                    .fill(state.dot)
                    .frame(width: 6, height: 6)
                labelText
            }
            Button(action: onStop) {
                ZStack {
                    Circle().fill(Theme.Palette.ink.opacity(0.08))
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Theme.Palette.ink.opacity(0.85))
                        .frame(width: 6.5, height: 6.5)
                }
                .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop task")
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .frame(height: 28)
        .modifier(LiquidOverlaySurface(shape: Capsule(), material: .ultraThinMaterial, radius: 14))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("xdive, \(text)")
    }

    @ViewBuilder var labelText: some View {
        let t = Text(text).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
        if state == .thinking && !Theme.Motion.reduce {
            let phase = time.truncatingRemainder(dividingBy: 1.1) / 1.1
            t.overlay(
                LinearGradient(stops: [.init(color: .clear, location: max(0, phase - 0.25)),
                                       .init(color: Theme.Palette.prismCobalt, location: phase),
                                       .init(color: .clear, location: min(1, phase + 0.25))],
                               startPoint: .leading, endPoint: .trailing)
                    .mask(t)
            )
        } else {
            t.contentTransition(.interpolate)
        }
    }
}

/// Countdown ring + summary + Cancel / Now in sleek tonal Liquid Glass (zero divider clutter).
public struct ConfirmPill: View {
    public let summary: String
    public let remaining: Double
    public let total: Double
    public var hovering = false
    public var onApprove: (BuddyModel.ConfirmSource) -> Void
    public var onCancel: () -> Void

    public init(summary: String, remaining: Double, total: Double, hovering: Bool = false,
                onApprove: @escaping (BuddyModel.ConfirmSource) -> Void, onCancel: @escaping () -> Void)
    {
        self.summary = summary
        self.remaining = remaining
        self.total = total
        self.hovering = hovering
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    public var body: some View {
        let secs = Int(remaining.rounded(.up))
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Theme.Palette.ink.opacity(0.10), lineWidth: 2.0)
                Circle().trim(from: 0, to: total > 0 ? remaining / total : 0)
                    .stroke(Theme.Palette.hold, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(secs)").font(Theme.Typography.monoStrong).foregroundStyle(Theme.Palette.ink)
            }
            .frame(width: 22, height: 22)
            Text(summary).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink).lineLimit(1)
            Text("in \(secs) s").font(Theme.Typography.callout.monospacedDigit()).foregroundStyle(Theme.Palette.ink2)
            Button("Cancel", action: onCancel)
                .buttonStyle(PillTextButton(color: Theme.Palette.ink2, filled: false))
                .keyboardShortcut(.cancelAction)
            // No Return shortcut: a Return still on its way from the agent's
            // own typed line must never approve. Esc still cancels.
            Button("Now") { onApprove(Self.buttonSource()) }
                .buttonStyle(PillTextButton(color: Theme.Palette.ink, filled: true))
        }
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .frame(height: 36)
        .modifier(LiquidOverlaySurface(shape: Capsule(), material: .ultraThinMaterial, radius: 18))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("xdive wants to \(summary.lowercased()) in \(secs) seconds")
        .accessibilityAction(named: "Cancel", onCancel)
        .accessibilityAction(named: "Do it now") { onApprove(.accessibility) }
    }

    /// A click, or a key on the focused button (full keyboard access).
    static func buttonSource() -> BuddyModel.ConfirmSource {
        switch (NSApp as NSApplication?)?.currentEvent?.type {
        case .keyDown?, .keyUp?: return .key
        default: return .click
        }
    }
}

struct PillTextButton: ButtonStyle {
    let color: Color
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.label)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(filled ? Theme.Palette.ink.opacity(configuration.isPressed ? 0.18 : 0.10) : .clear))
            .contentShape(Capsule())
    }
}

/// Legacy speech-tail shape kept for source compatibility; `SpeechBubble` now renders as a clean Liquid Glass Screen Layer card.
public struct BubbleShape: Shape {
    public var tailOnLeft: Bool
    public func path(in r: CGRect) -> Path {
        Path(roundedRect: r, cornerRadius: min(Theme.Radius.card, r.height / 2), style: .continuous)
    }
}

/// Floating Screen Layer speech/transcript card — borderless Trillion X Liquid Glass matching `PlacedItemCard` (no comic-book speech tail).
public struct SpeechBubble: View {
    public let bubble: BuddyModel.Bubble
    public let time: Double
    public let tailOnLeft: Bool

    public var body: some View {
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        HStack(spacing: 4) {
            Text(shown)
                .font(Theme.Typography.bubble)
                .foregroundStyle(bubble.style == .transcript ? Theme.Palette.ink2 : Theme.Palette.ink)
            if bubble.style == .transcript {
                Capsule(style: .continuous)
                    .fill(Theme.Palette.canopy)
                    .frame(width: 2, height: 14)
                    .opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 0.9 : 0.15)
            }
        }
        .lineLimit(4)
        .frame(maxWidth: 260, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .modifier(LiquidOverlaySurface(shape: shape, material: .regularMaterial, radius: Theme.Radius.card))
        .opacity(bubble.opacity(at: time))
        .offset(y: -4 * (1 - bubble.opacity(at: time)))
        .accessibilityHidden(true)
    }
}
