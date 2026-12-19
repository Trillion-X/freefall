import AppKit
import Foundation
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Collectible Badges Engine

/// Deterministic real milestones earned by actual `xdive` usage (stored in local state, never fabricated).
enum CollectibleBadge: String, CaseIterable, Identifiable, Codable, Sendable {
    case firstVoice = "first_voice"
    case zeroMouseFlow = "zero_mouse_flow"
    case multiAgentConductor = "multi_agent_conductor"
    case voiceSignature = "voice_signature"
    case liveSurfaceHost = "live_surface_host"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstVoice: return "First Voice"
        case .zeroMouseFlow: return "Zero-Mouse Flow"
        case .multiAgentConductor: return "Multi-Agent Conductor"
        case .voiceSignature: return "Voice Signature"
        case .liveSurfaceHost: return "Live Surface Host"
        }
    }

    var milestoneDescription: String {
        switch self {
        case .firstVoice: return "Spoke your first live command"
        case .zeroMouseFlow: return "Completed a background action without moving the cursor"
        case .multiAgentConductor: return "Worked with 3+ live agents simultaneously"
        case .voiceSignature: return "Enrolled personal voice signature"
        case .liveSurfaceHost: return "Shared a live screen surface with another computer"
        }
    }

    var symbol: String {
        switch self {
        case .firstVoice: return "waveform"
        case .zeroMouseFlow: return "square.stack"
        case .multiAgentConductor: return "person.3"
        case .voiceSignature: return "person.wave.2"
        case .liveSurfaceHost: return "display.2"
        }
    }

    /// Canonical spectral hue position matching `HoloCard.jsx`'s `hue(t)` spectrum.
    var spectralPhase: Double {
        switch self {
        case .firstVoice: return 0.95          // electric cobalt-indigo
        case .zeroMouseFlow: return 0.72       // ice cyan
        case .multiAgentConductor: return 0.35 // warm champagne gold
        case .voiceSignature: return 0.06      // prismatic rose-coral
        case .liveSurfaceHost: return 0.84     // azure cyan-cobalt
        }
    }
}

/// Real observable signals extracted from `AppState` and active profile state.
struct MembershipMilestoneSignals: Equatable, Sendable {
    var hasSpokenCommand: Bool = false
    var hasCompletedBackgroundAction: Bool = false
    var liveAgentCount: Int = 0
    var hasVoiceSignature: Bool = false
    var hasHostedLiveSurface: Bool = false
}

/// Deterministic evaluation & local persistence for unlockable collectible badges.
enum CollectibleBadgeEngine {
    static let unlockedBadgesKey = "xdive.membership.unlockedBadges"
    static let memberNumberKey = "xdive.membership.memberNumber"
    static let peakAgentsKey = "xdive.membership.peakLiveAgents"

    /// Evaluates real milestone signals and merges with previously earned badges.
    /// Never invents unlocks when signals are absent.
    static func evaluate(
        signals: MembershipMilestoneSignals,
        previouslyUnlocked: Set<CollectibleBadge> = []
    ) -> Set<CollectibleBadge> {
        var unlocked = previouslyUnlocked
        if signals.hasSpokenCommand {
            unlocked.insert(.firstVoice)
        }
        if signals.hasCompletedBackgroundAction {
            unlocked.insert(.zeroMouseFlow)
        }
        if signals.liveAgentCount >= 3 {
            unlocked.insert(.multiAgentConductor)
        }
        if signals.hasVoiceSignature {
            unlocked.insert(.voiceSignature)
        }
        if signals.hasHostedLiveSurface {
            unlocked.insert(.liveSurfaceHost)
        }
        return unlocked
    }

    static func loadUnlocked(from store: UserDefaults) -> Set<CollectibleBadge> {
        guard let raw = store.stringArray(forKey: unlockedBadgesKey) else { return [] }
        return Set(raw.compactMap(CollectibleBadge.init(rawValue:)))
    }

    static func saveUnlocked(_ badges: Set<CollectibleBadge>, to store: UserDefaults) {
        let ordered = CollectibleBadge.allCases.filter { badges.contains($0) }.map(\.rawValue)
        store.set(ordered, forKey: unlockedBadgesKey)
    }

    /// Evaluates live signals against local store, persists newly earned milestones, and returns the updated set.
    @discardableResult
    static func sync(signals: MembershipMilestoneSignals, in store: UserDefaults) -> Set<CollectibleBadge> {
        let existing = loadUnlocked(from: store)
        let peak = max(store.integer(forKey: peakAgentsKey), signals.liveAgentCount)
        if peak > store.integer(forKey: peakAgentsKey) {
            store.set(peak, forKey: peakAgentsKey)
        }
        var mergedSignals = signals
        mergedSignals.liveAgentCount = peak
        let updated = evaluate(signals: mergedSignals, previouslyUnlocked: existing)
        if updated != existing {
            saveUnlocked(updated, to: store)
        }
        return updated
    }

    /// Reads real milestone evidence directly from `AppState` and an optional `PersonProfileSummary`.
    @MainActor
    static func signals(from state: AppState, profile: PersonProfileSummary? = nil) -> MembershipMilestoneSignals {
        let hasSayStep = state.tasks.contains { task in
            task.steps.contains { step in
                step.line.lowercased().hasPrefix("say ") || step.text.lowercased().hasPrefix("heard ")
            }
        }
        let hasSpoken = hasSayStep || state.live || state.listening || (state.answer?.isEmpty == false)

        let hasBackgroundDone = state.tasks.contains { task in
            task.state == "done" && task.mode == InputMode.background.rawValue
        }

        let liveActors = state.actors.filter { !$0.id.hasPrefix("actor:claude:hist-") }.count
        let concurrentAgents = max(liveActors, state.agentNames.count)

        let voiceEnrolled = (profile?.voiceSignature.completed ?? false) || (profile?.voiceSamplesCount ?? 0) > 0

        let hostedSurface = (state.consent.accepted != nil) && (
            !state.brainURL.contains("127.0.0.1") && !state.brainURL.contains("localhost")
            || (state.captureMode == .app && !state.privateApp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        )

        return MembershipMilestoneSignals(
            hasSpokenCommand: hasSpoken,
            hasCompletedBackgroundAction: hasBackgroundDone,
            liveAgentCount: concurrentAgents,
            hasVoiceSignature: voiceEnrolled,
            hasHostedLiveSurface: hostedSurface
        )
    }

    /// Reads or initializes the local deterministic member number (defaults to `1` → `#0001`).
    static func memberNumber(in store: UserDefaults) -> Int {
        let stored = store.integer(forKey: memberNumberKey)
        if stored >= 1 {
            return stored
        }
        store.set(1, forKey: memberNumberKey)
        return 1
    }
}

// MARK: - Holographic Physics & Canonical React Bits Tokens

/// Pure tilt, light, and spectral foil math faithful to our merged
/// `tools/ui/show/react-bits/HoloCard.jsx` reference.
enum HoloTiltPhysics {
    static let maxTiltDegrees: Double = 12.0
    static let perspective: CGFloat = 0.52
    static let restingLight = CGPoint(x: 0.34, y: 0.24)
    static let showcaseLight = CGPoint(x: 0.26, y: 0.20)
    static let cardSize = CGSize(width: 320, height: 200)
    static let cardCornerRadius: CGFloat = 20

    /// Clamps normalized pointer `[0, 1]²` and returns 3D rotation `(x: pitch, y: yaw)` in degrees,
    /// strictly bounded to `±maxDegrees` and zeroed when `reduceMotion` is active.
    static func tilt(
        for normalizedPoint: CGPoint,
        maxDegrees: Double = maxTiltDegrees,
        reduceMotion: Bool = false
    ) -> (x: Double, y: Double) {
        guard !reduceMotion, maxDegrees > 0 else { return (0, 0) }
        let clampedX = clamp(Double(normalizedPoint.x), min: 0.0, max: 1.0)
        let clampedY = clamp(Double(normalizedPoint.y), min: 0.0, max: 1.0)
        let rawX = (0.5 - clampedY) * 2.0 * maxDegrees
        let rawY = (clampedX - 0.5) * 2.0 * maxDegrees
        return (
            x: clamp(rawX, min: -maxDegrees, max: maxDegrees),
            y: clamp(rawY, min: -maxDegrees, max: maxDegrees)
        )
    }

    /// Dynamic drop shadow offset matching `HoloCard.jsx`:
    /// `translate(-tiltY * 0.7, tiltX * 0.7)`.
    static func shadowOffset(tiltX: Double, tiltY: Double) -> CGSize {
        CGSize(width: -tiltY * 0.7, height: tiltX * 0.7)
    }

    /// Smoothstep helper matching GLSL `smoothstep(edge0, edge1, x)`.
    static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = clamp((x - edge0) / (edge1 - edge0), min: 0.0, max: 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    /// Canonical spectral ramp ported directly from `HoloCard.jsx`'s `vec3 hue(float t)`:
    /// Cobalt → Cyan → Mint → Warm Gold → Amber → Rose.
    static func spectralRGB(_ t: Double) -> (r: Double, g: Double, b: Double) {
        let half = (t * 0.5) - floor(t * 0.5)
        let u = abs(half * 2.0 - 1.0)

        func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ k: Double) -> (Double, Double, Double) {
            (a.0 + (b.0 - a.0) * k, a.1 + (b.1 - a.1) * k, a.2 + (b.2 - a.2) * k)
        }

        var c = mix((0.10, 0.25, 1.00), (0.00, 0.85, 1.00), smoothstep(0.00, 0.25, u))
        c = mix(c, (0.25, 1.00, 0.20), smoothstep(0.25, 0.45, u))
        c = mix(c, (1.00, 0.92, 0.05), smoothstep(0.45, 0.65, u))
        c = mix(c, (1.00, 0.45, 0.05), smoothstep(0.65, 0.85, u))
        c = mix(c, (0.95, 0.12, 0.30), smoothstep(0.85, 1.00, u))
        return c
    }

    static func spectralColor(_ t: Double, opacity: Double = 1.0) -> Color {
        let rgb = spectralRGB(t)
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: opacity)
    }

    static func clamp(_ value: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(hi, Swift.max(lo, value))
    }
}

// MARK: - Membership Card Data Model

struct HoloMembershipCardModel: Equatable, Sendable {
    var memberName: String
    var memberNumber: Int
    var hardwareTier: String
    var profile: PersonProfileSummary?
    var unlockedBadges: Set<CollectibleBadge>

    var formattedMemberNumber: String {
        Self.formatMemberNumber(memberNumber)
    }

    var unlockedCount: Int {
        unlockedBadges.count
    }

    /// Deterministic `#0001`-style member number formatting (values `<= 0` normalize to `#0001`).
    static func formatMemberNumber(_ number: Int) -> String {
        let normalized = max(1, number)
        return String(format: "#%04d", normalized)
    }

    /// Detects the host Mac's real local compute tier.
    static func detectHardwareTier() -> String {
        #if arch(arm64)
        return "Apple Silicon · Neural Engine"
        #else
        return "Mac · Local Engine"
        #endif
    }

    /// Builds a live model from `AppState`, optional `PersonProfileSummary`, and local defaults store.
    @MainActor
    static func build(
        from state: AppState,
        profile: PersonProfileSummary? = nil,
        store: UserDefaults = AppState.store
    ) -> HoloMembershipCardModel {
        let signals = CollectibleBadgeEngine.signals(from: state, profile: profile)
        let unlocked = CollectibleBadgeEngine.sync(signals: signals, in: store)
        let candidateName = (profile?.name ?? state.activeProfileName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = !candidateName.isEmpty ? candidateName : (!fallbackName.isEmpty ? fallbackName : "Member")
        return HoloMembershipCardModel(
            memberName: resolvedName,
            memberNumber: CollectibleBadgeEngine.memberNumber(in: store),
            hardwareTier: detectHardwareTier(),
            profile: profile,
            unlockedBadges: unlocked
        )
    }

    /// Deterministic sample model used by `--shot holo-card` and PNG export tests.
    @MainActor
    static func previewSample(
        unlocked: Set<CollectibleBadge> = [.firstVoice, .zeroMouseFlow, .voiceSignature]
    ) -> HoloMembershipCardModel {
        let sampleProfile = ProfileSetupController.previewSample().activeProfile
        return HoloMembershipCardModel(
            memberName: sampleProfile?.name ?? "Alex Mercer",
            memberNumber: 1,
            hardwareTier: "Apple Silicon · Neural Engine",
            profile: sampleProfile,
            unlockedBadges: unlocked
        )
    }
}

// MARK: - Holographic Foil Surface Layers

/// Multi-layer iridescent foil specular sheen + micro-grain holographic diagonal refraction
/// driven live by normalized pointer/light coordinates and tilt angle.
private struct HoloFoilOverlayCanvas: View {
    let light: CGPoint
    let tiltX: Double
    let tiltY: Double
    let isDark: Bool
    let awake: Double

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let lx = Double(light.x)
            let ly = Double(light.y)

            // Sweep vector echoing HoloCard.jsx (`dot(sweep, vec2(0.8, 0.6))`)
            let sweepX = (lx - 0.5) * 1.45 + tiltY * 0.045
            let sweepY = (ly - 0.5) * 1.45 - tiltX * 0.045
            // Bias phase so resting showcase hits cobalt -> cyan -> rose-violet prism instead of green/olive
            let basePhase = 1.12 + sweepX * 0.8 + sweepY * 0.6

            // 1. Primary narrow diagonal holographic prism band — spans full cobalt/cyan/violet/rose/gold
            //    iridescence across the specular sweep while keeping dark obsidian / crisp pearl pure outside.
            let peakRibbon = isDark ? (0.14 + 0.12 * awake) : (0.12 + 0.10 * awake)
            let ribbonStops: [Gradient.Stop] = [
                .init(color: .clear, location: 0.00),
                .init(color: .clear, location: 0.14),
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 0.00, opacity: peakRibbon * 0.65), location: 0.26), // cobalt
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 0.28, opacity: peakRibbon * 0.92), location: 0.38), // cyan
                .init(color: Color.white.opacity(isDark ? (0.08 + 0.08 * awake) : (0.34 + 0.16 * awake)), location: 0.48), // specular core
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 0.92, opacity: peakRibbon * 0.86), location: 0.60), // rose-magenta
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 1.18, opacity: peakRibbon * 0.60), location: 0.74), // amber-violet edge
                .init(color: .clear, location: 0.90),
                .init(color: .clear, location: 1.00),
            ]
            let diagonalShift = CGFloat((lx - 0.5) * 0.48 * Double(w))
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(stops: ribbonStops),
                    startPoint: CGPoint(x: -w * 0.06 + diagonalShift, y: -h * 0.15),
                    endPoint: CGPoint(x: w * 1.04 + diagonalShift, y: h * 1.15)
                )
            )

            // 2. Secondary counter-diagonal interference sheen (subtle cool-prism cross-refraction)
            let peakCross = isDark ? (0.09 + 0.07 * awake) : (0.09 + 0.06 * awake)
            let secondaryStops: [Gradient.Stop] = [
                .init(color: .clear, location: 0.00),
                .init(color: .clear, location: 0.26),
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 0.08, opacity: peakCross), location: 0.40),
                .init(color: Color.white.opacity(isDark ? (0.06 + 0.06 * awake) : (0.28 + 0.12 * awake)), location: 0.50),
                .init(color: HoloTiltPhysics.spectralColor(basePhase + 0.98, opacity: peakCross * 0.9), location: 0.60),
                .init(color: .clear, location: 0.76),
                .init(color: .clear, location: 1.00),
            ]
            let sweepOffset = CGFloat((lx - 0.5) * 0.55 + (ly - 0.5) * 0.35)
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(stops: secondaryStops),
                    startPoint: CGPoint(x: w * (-0.18 + sweepOffset), y: h * 0.95),
                    endPoint: CGPoint(x: w * (0.95 + sweepOffset), y: h * -0.15)
                )
            )

            // 3. Subtle micro-grain holographic diagonal etch lines (precision diffraction grating)
            var grating = Path()
            let spacing: CGFloat = 5.0
            let span = w + h
            var x: CGFloat = -h
            while x < span {
                grating.move(to: CGPoint(x: x, y: 0))
                grating.addLine(to: CGPoint(x: x + h * 0.72, y: h))
                x += spacing
            }
            ctx.stroke(
                grating,
                with: .linearGradient(
                    Gradient(colors: [
                        Color.white.opacity(isDark ? 0.012 : 0.03),
                        Color.white.opacity(isDark ? (0.055 + 0.03 * awake) : (0.12 + 0.05 * awake)),
                        HoloTiltPhysics.spectralColor(basePhase + 0.24, opacity: isDark ? 0.065 : 0.055),
                        Color.white.opacity(isDark ? 0.012 : 0.025),
                    ]),
                    startPoint: CGPoint(x: w * CGFloat(lx), y: 0),
                    endPoint: CGPoint(x: w * CGFloat(1.0 - lx), y: h)
                ),
                lineWidth: 0.45
            )

            // 4. Focused specular sheen + tight crystalline hotspot following pointer (`sheen` + `shine`)
            let lightPoint = CGPoint(x: w * CGFloat(lx), y: h * CGFloat(ly))
            let sheenRadius = max(w, h) * 0.38
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(isDark ? (0.14 + 0.09 * awake) : (0.46 + 0.14 * awake)),
                        HoloTiltPhysics.spectralColor(basePhase + 0.16, opacity: isDark ? 0.08 : 0.07),
                        Color.clear,
                    ]),
                    center: lightPoint,
                    startRadius: 0,
                    endRadius: sheenRadius
                )
            )

            let hotspotRadius = max(w, h) * 0.13
            ctx.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(isDark ? (0.18 + 0.10 * awake) : (0.56 + 0.14 * awake)),
                        Color.clear,
                    ]),
                    center: lightPoint,
                    startRadius: 0,
                    endRadius: hotspotRadius
                )
            )

            // 5. Micro-foil crystalline glints along the outer bezel (inspired by HoloCard's `sparkles`)
            let sparkleCount = 26
            for i in 0..<sparkleCount {
                let seed = Double(i) * 1.61803398875
                let fracX = (sin(seed * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1.0)
                let fracY = (sin(seed * 78.233) * 19341.1234).truncatingRemainder(dividingBy: 1.0)
                let ux = abs(fracX)
                let uy = abs(fracY)
                // Keep glints gently concentrated toward upper/outer metallic zones
                let px = CGFloat(0.05 + ux * 0.90) * w
                let py = CGFloat(0.06 + uy * 0.88) * h
                let dx = Double(px / w) - lx
                let dy = Double(py / h) - ly
                let dist = sqrt(dx * dx + dy * dy)
                let flash = max(0.0, 1.0 - dist * 2.2)
                if flash > 0.05 {
                    let dotR = CGFloat(0.65 + 0.75 * flash)
                    let tint = HoloTiltPhysics.spectralColor(basePhase + seed, opacity: (isDark ? 0.55 : 0.42) * flash * (0.45 + 0.55 * awake))
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)),
                        with: .color(tint)
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Holographic 3D Membership Card View

/// 320×200pt credit-card aspect ratio, continuous 20pt corners, 60fps pointer-tracking 3D tilt
/// (±12° on X/Y, respecting `accessibilityReduceMotion`), Dark Obsidian Foil & Light Pearl Foil,
/// living `PersonalSignatureOrb` watermark, Name, Member Number, Hardware Tier, and Badges row.
struct HoloMembershipCard: View {
    let model: HoloMembershipCardModel
    var isStatic: Bool = false
    var enable3DTransform: Bool = true
    var overrideLight: CGPoint? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewState private var pointer: CGPoint = HoloTiltPhysics.restingLight
    @ViewState private var isHovering: Bool = false

    private var isDark: Bool { colorScheme == .dark }

    private var activeLight: CGPoint {
        if let overrideLight { return overrideLight }
        if isStatic { return HoloTiltPhysics.showcaseLight }
        return isHovering ? pointer : HoloTiltPhysics.restingLight
    }

    private var activeTilt: (x: Double, y: Double) {
        guard enable3DTransform, !isStatic, !reduceMotion, isHovering else { return (0, 0) }
        return HoloTiltPhysics.tilt(for: pointer, reduceMotion: reduceMotion)
    }

    private var foilAwake: Double {
        if isStatic { return 0.78 }
        if reduceMotion { return 0.42 }
        if !isHovering { return 0.34 }
        let mag = sqrt(activeTilt.x * activeTilt.x + activeTilt.y * activeTilt.y) / HoloTiltPhysics.maxTiltDegrees
        return 0.45 + 0.55 * min(1.0, mag)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HoloTiltPhysics.cardCornerRadius, style: .continuous)
        let tilt = activeTilt
        let shadowShift = HoloTiltPhysics.shadowOffset(tiltX: tilt.x, tiltY: tilt.y)
        let primaryInk: Color = isDark
            ? Color(.sRGB, red: 0.98, green: 0.98, blue: 0.99, opacity: 1)
            : Color(.sRGB, red: 0.10, green: 0.10, blue: 0.12, opacity: 1)
        let secondaryInk: Color = isDark
            ? Color(.sRGB, red: 0.92, green: 0.94, blue: 0.98, opacity: 0.68)
            : Color(.sRGB, red: 0.12, green: 0.12, blue: 0.15, opacity: 0.64)
        let subtleBorder: Color = isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)

        ZStack {
            // Layer 1: Dark Obsidian Foil or Light Pearl Foil metallic substrate
            shape.fill(baseFoilGradient)

            // Layer 2: Subtle architectural concentric micro-ring + living PersonalSignatureOrb watermark
            orbWatermarkLayer

            // Layer 3: Multi-layer iridescent foil specular sheen + micro-grain diagonal refraction
            HoloFoilOverlayCanvas(
                light: activeLight,
                tiltX: tilt.x,
                tiltY: tilt.y,
                isDark: isDark,
                awake: foilAwake
            )

            // Layer 4: Crisp card typography & collectible badge row
            VStack(alignment: .leading, spacing: 0) {
                // Header row: xdive brand mark + deterministic member number
                HStack(alignment: .center, spacing: 8) {
                    XdiveMark(size: 22)
                    Text("xdive")
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(primaryInk)

                    Spacer(minLength: 8)

                    Text(model.formattedMemberNumber)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(primaryInk.opacity(0.92))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isDark ? Color.white.opacity(0.08) : Color.white.opacity(0.72))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(subtleBorder, lineWidth: 0.75)
                        )
                }

                Spacer(minLength: 10)

                // Member identity + local compute tier
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.memberName)
                        .font(.system(size: 19, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                        Text(model.hardwareTier)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                    }
                }
                .padding(.bottom, 14)

                // Footer: Earned collectible badges row + count
                HStack(alignment: .center, spacing: 6) {
                    HStack(spacing: 5) {
                        ForEach(CollectibleBadge.allCases) { badge in
                            let earned = model.unlockedBadges.contains(badge)
                            cardBadgeGlyph(badge: badge, earned: earned, primaryInk: primaryInk, secondaryInk: secondaryInk)
                        }
                    }

                    Spacer(minLength: 8)

                    Text("\(model.unlockedCount)/\(CollectibleBadge.allCases.count) BADGES")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .tracking(0.6)
                        .monospacedDigit()
                        .foregroundStyle(secondaryInk)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)

            // Layer 5: Top bevel catchlight + dynamic prismatic foil outer rim
            shape.inset(by: 0.75)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.30 : 0.90),
                            Color.white.opacity(0.0),
                        ],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 0.9
                )
            shape.strokeBorder(prismaticRimGradient, lineWidth: 1.0)
        }
        .frame(width: HoloTiltPhysics.cardSize.width, height: HoloTiltPhysics.cardSize.height)
        .clipShape(shape)
        .background {
            if enable3DTransform {
                shape
                    .fill(Color.black.opacity(isDark ? 0.45 : 0.14))
                    .blur(radius: isHovering ? 18 : 13)
                    .scaleEffect(isHovering ? 0.94 : 0.91)
                    .offset(
                        x: shadowShift.width,
                        y: (isHovering ? 10 : 8) + shadowShift.height
                    )
            }
        }
        .scaleEffect(enable3DTransform && isHovering && !reduceMotion && !isStatic ? 1.022 : 1.0)
        .rotation3DEffect(
            .degrees(tilt.x),
            axis: (x: 1, y: 0, z: 0),
            perspective: HoloTiltPhysics.perspective
        )
        .rotation3DEffect(
            .degrees(tilt.y),
            axis: (x: 0, y: 1, z: 0),
            perspective: HoloTiltPhysics.perspective
        )
        .animation(
            reduceMotion || isStatic ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.72),
            value: pointer
        )
        .animation(
            reduceMotion || isStatic ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.78),
            value: isHovering
        )
        .onContinuousHover(coordinateSpace: .local) { phase in
            guard !isStatic else { return }
            switch phase {
            case .active(let location):
                let nx = HoloTiltPhysics.clamp(Double(location.x / HoloTiltPhysics.cardSize.width), min: 0, max: 1)
                let ny = HoloTiltPhysics.clamp(Double(location.y / HoloTiltPhysics.cardSize.height), min: 0, max: 1)
                pointer = CGPoint(x: nx, y: ny)
                if !isHovering { isHovering = true }
            case .ended:
                isHovering = false
                pointer = HoloTiltPhysics.restingLight
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "xdive membership card for \(model.memberName), member \(model.formattedMemberNumber), \(model.hardwareTier), \(model.unlockedCount) of \(CollectibleBadge.allCases.count) collectible badges unlocked"
        )
    }

    private var baseFoilGradient: LinearGradient {
        if isDark {
            // Deep Dark Obsidian Foil
            return LinearGradient(
                stops: [
                    .init(color: Color(.sRGB, red: 0.055, green: 0.062, blue: 0.090, opacity: 1), location: 0.0),
                    .init(color: Color(.sRGB, red: 0.035, green: 0.040, blue: 0.058, opacity: 1), location: 0.50),
                    .init(color: Color(.sRGB, red: 0.074, green: 0.082, blue: 0.118, opacity: 1), location: 1.0),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            // Luminous Light Pearl Foil
            return LinearGradient(
                stops: [
                    .init(color: Color(.sRGB, red: 0.996, green: 0.994, blue: 0.988, opacity: 1), location: 0.0),
                    .init(color: Color(.sRGB, red: 0.952, green: 0.950, blue: 0.946, opacity: 1), location: 0.52),
                    .init(color: Color(.sRGB, red: 0.976, green: 0.974, blue: 0.970, opacity: 1), location: 1.0),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var orbWatermarkLayer: some View {
        ZStack {
            // Living PersonalSignatureOrb watermark gracefully set into the right optical field
            PersonalSignatureOrb(
                profile: model.profile,
                fallbackBands: [0.42, 0.72, 0.88, 0.76, 0.61, 0.54, 0.68, 0.44],
                size: 132
            )
            .environment(\.profileShotStatic, isStatic || reduceMotion)
            .opacity(isDark ? 0.52 : 0.44)
            .offset(x: 92, y: 12)
            .allowsHitTesting(false)
        }
    }

    private var prismaticRimGradient: AngularGradient {
        let angleDegrees = -35.0 + Double(activeLight.x - 0.5) * 90.0 - Double(activeLight.y - 0.5) * 60.0
        let alpha = isDark ? 0.58 : 0.46
        return AngularGradient(
            colors: [
                Color.white.opacity(isDark ? 0.42 : 0.85),
                HoloTiltPhysics.spectralColor(0.16, opacity: alpha),
                HoloTiltPhysics.spectralColor(0.46, opacity: alpha * 0.88),
                HoloTiltPhysics.spectralColor(0.76, opacity: alpha),
                Color.white.opacity(isDark ? 0.22 : 0.55),
                Color.white.opacity(isDark ? 0.42 : 0.85),
            ],
            center: .center,
            angle: .degrees(angleDegrees)
        )
    }

    private func cardBadgeGlyph(
        badge: CollectibleBadge,
        earned: Bool,
        primaryInk: Color,
        secondaryInk: Color
    ) -> some View {
        let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return ZStack {
            if earned {
                tile.fill(isDark ? Color.white.opacity(0.11) : Color.white.opacity(0.84))
                tile.fill(
                    LinearGradient(
                        colors: [
                            HoloTiltPhysics.spectralColor(badge.spectralPhase, opacity: isDark ? 0.24 : 0.16),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                tile.strokeBorder(
                    LinearGradient(
                        colors: [
                            HoloTiltPhysics.spectralColor(badge.spectralPhase, opacity: isDark ? 0.70 : 0.52),
                            Color.white.opacity(isDark ? 0.22 : 0.45),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
            } else {
                tile.fill(isDark ? Color.white.opacity(0.03) : Color.black.opacity(0.035))
                tile.strokeBorder(isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.10), lineWidth: 0.65)
            }

            Image(systemName: badge.symbol)
                .font(.system(size: 10.5, weight: earned ? .semibold : .regular))
                .foregroundStyle(earned ? primaryInk : secondaryInk.opacity(0.42))
        }
        .frame(width: 24, height: 24)
        .help("\(badge.title) — \(badge.milestoneDescription)\(earned ? " (Unlocked)" : " (Locked)")")
        .accessibilityHidden(true)
    }
}

// MARK: - 3× Retina PNG Exporter

enum HoloMembershipCardExporter {
    static let exportScale: CGFloat = 3.0

    /// Renders `HoloMembershipCard` at 3× Retina scale (`960×600px`) into PNG bytes for clipboard or Desktop sharing.
    @MainActor
    static func renderPNGData(
        model: HoloMembershipCardModel,
        colorScheme: ColorScheme,
        scale: CGFloat = exportScale
    ) -> Data? {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let card = HoloMembershipCard(
            model: model,
            isStatic: true,
            enable3DTransform: false,
            overrideLight: HoloTiltPhysics.showcaseLight
        )
        .environment(\.colorScheme, colorScheme)
        .environment(\.profileShotStatic, true)

        let renderer = ImageRenderer(content: card)
        renderer.scale = scale

        var rendered: CGImage?
        (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            rendered = renderer.cgImage
        }
        guard let cgImage = rendered else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }

    @MainActor
    @discardableResult
    static func copyToPasteboard(
        model: HoloMembershipCardModel,
        colorScheme: ColorScheme,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        guard let data = renderPNGData(model: model, colorScheme: colorScheme) else { return false }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
        if let image = NSImage(data: data) {
            pasteboard.writeObjects([image])
        }
        return true
    }

    @MainActor
    static func saveToDesktop(
        model: HoloMembershipCardModel,
        colorScheme: ColorScheme,
        directory: URL? = nil
    ) -> URL? {
        guard let data = renderPNGData(model: model, colorScheme: colorScheme) else { return nil }
        let targetDir = directory
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeNumber = String(format: "%04d", max(1, model.memberNumber))
        let filename = "xdive-member-\(safeNumber).png"
        let destination = targetDir.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            try data.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }
}

// MARK: - Membership Card Sheet & Collectible Badge Shelf

/// Full Membership Card modal & showcase view: interactive 3D holographic card,
/// 1-click 3× Retina PNG share/copy actions using our unified `TactileButtonFace`
/// (`PrimaryButton` / `SecondaryButton`), and crisp monochrome/iridescent badge shelf.
struct MembershipCardSheet: View {
    let model: HoloMembershipCardModel
    var isStatic: Bool = false
    var showCloseButton: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @ViewState private var feedbackNote: String?

    init(model: HoloMembershipCardModel, isStatic: Bool = false, showCloseButton: Bool = true) {
        self.model = model
        self.isStatic = isStatic
        self.showCloseButton = showCloseButton
    }

    @MainActor
    init(state: AppState, profile: PersonProfileSummary? = nil, store: UserDefaults = AppState.store) {
        self.model = HoloMembershipCardModel.build(from: state, profile: profile, store: store)
        self.isStatic = false
        self.showCloseButton = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s16) {
            // Top bar
            HStack(alignment: .center, spacing: Theme.Space.s12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Membership Card")
                        .font(T.title)
                        .foregroundStyle(P.ink)
                    Text("Tilt to inspect · Earned locally on this Mac")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                }

                Spacer(minLength: Theme.Space.s8)

                if showCloseButton {
                    Button("Done") { dismiss() }
                        .buttonStyle(SecondaryButton())
                }
            }

            // Centered 320×200pt holographic card showcase stage
            VStack(spacing: Theme.Space.s16) {
                HoloMembershipCard(model: model, isStatic: isStatic)
                    .padding(.vertical, 6)

                // 1-Click Shareable 3× PNG export actions — ONE unified TactileButtonFace
                HStack(spacing: Theme.Space.s8) {
                    Button {
                        let copied = HoloMembershipCardExporter.copyToPasteboard(model: model, colorScheme: colorScheme)
                        feedbackNote = copied ? "Copied 960×600 PNG to clipboard" : "Could not copy image"
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Copy Image")
                        }
                    }
                    .buttonStyle(PrimaryButton())

                    Button {
                        if let url = HoloMembershipCardExporter.saveToDesktop(model: model, colorScheme: colorScheme) {
                            feedbackNote = "Saved \(url.lastPathComponent) to Desktop"
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        } else {
                            feedbackNote = "Could not save card"
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                            Text("Share Card")
                        }
                    }
                    .buttonStyle(SecondaryButton())
                }

                if let feedbackNote {
                    Text(feedbackNote)
                        .font(T.caption)
                        .foregroundStyle(P.ink2)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)

            // Crisp monochrome/iridescent Collectible Badges shelf
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                SectionHeader(
                    text: "COLLECTIBLE BADGES",
                    trailing: AnyView(
                        Text("\(model.unlockedCount) of \(CollectibleBadge.allCases.count) unlocked")
                            .font(T.mono)
                            .foregroundStyle(P.ink3)
                    )
                )

                UnifiedActionCard(spacing: 2, showBorder: true) {
                    ForEach(CollectibleBadge.allCases) { badge in
                        badgeShelfRow(badge: badge, unlocked: model.unlockedBadges.contains(badge))
                    }
                }
            }
        }
        .padding(Theme.Space.s20)
        .frame(width: 516, alignment: .topLeading)
        .background(P.surface)
    }

    private func badgeShelfRow(badge: CollectibleBadge, unlocked: Bool) -> some View {
        let isDark = colorScheme == .dark
        let tile = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)

        return HStack(spacing: Theme.Space.s12) {
            ZStack {
                if unlocked {
                    tile.fill(P.glassElevated)
                    tile.fill(
                        LinearGradient(
                            colors: [
                                HoloTiltPhysics.spectralColor(badge.spectralPhase, opacity: isDark ? 0.24 : 0.16),
                                Color.clear,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    tile.strokeBorder(
                        LinearGradient(
                            colors: [
                                HoloTiltPhysics.spectralColor(badge.spectralPhase, opacity: isDark ? 0.65 : 0.45),
                                P.glassBorder,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.9
                    )
                } else {
                    tile.fill(P.glassWell)
                    tile.strokeBorder(P.glassBorder.opacity(0.75), lineWidth: 0.5)
                }

                Image(systemName: badge.symbol)
                    .font(.system(size: 13.5, weight: unlocked ? .semibold : .regular))
                    .foregroundStyle(unlocked ? P.ink : P.ink3.opacity(0.55))
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(badge.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(unlocked ? P.ink : P.ink3)
                    .lineLimit(1)

                Text(badge.milestoneDescription)
                    .font(T.caption)
                    .foregroundStyle(unlocked ? P.ink2 : P.ink3.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Theme.Space.s8)

            HStack(spacing: 5) {
                Circle()
                    .fill(unlocked ? P.landed : P.ink3.opacity(0.32))
                    .frame(width: 6, height: 6)
                Text(unlocked ? "Unlocked" : "Locked")
                    .font(T.caption)
                    .foregroundStyle(unlocked ? P.ink : P.ink3)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(badge.title): \(badge.milestoneDescription), \(unlocked ? "unlocked" : "locked")")
    }
}
