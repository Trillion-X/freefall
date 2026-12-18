import AppKit
import XdiveClient
import XdiveCore
import SwiftUI

// Decorative Liquid Glass art & interactive Lightspeed Proof for onboarding.
// Decorative art is hidden from VoiceOver; every fact it shows is also in text.

/// Interactive Lightspeed Proof contrasting `xdive` (instant sub-second voice/prewarmed execution
/// + parallel agents) vs traditional copy-paste cloud chatbots — zero wall of text, pure visceral
/// visual proof (`reduceMotion`-safe and static-shot-safe!).
struct LightspeedProofView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingStatic) private var isStatic
    @State private var cycleEpoch: Date = Date()
    @State private var replayHover = false

    private let cycleDuration: Double = 4.6

    /// Decisive visual moment (1.65 s into a 4.6 s cycle):
    /// `xdive` has finished cleanly in 0.3 s across Hear/Plan/Act while copy-paste chat is still switching tabs.
    private static let staticSnapshotPhase: Double = 1.65

    private func elapsed(at date: Date) -> Double {
        if reduceMotion || isStatic { return Self.staticSnapshotPhase }
        let raw = max(0, date.timeIntervalSince(cycleEpoch))
        return raw.truncatingRemainder(dividingBy: cycleDuration)
    }

    var body: some View {
        let paused = reduceMotion || isStatic
        return TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { ctx in
            let t = elapsed(at: ctx.date)
            proofCard(at: t)
        }
    }

    private func proofCard(at t: Double) -> some View {
        // xdive finishes in 0.35s with smooth ease-out cubic deceleration; parallel micro-lanes fire together.
        let xdiveRaw = min(1.0, max(0.0, t / 0.36))
        let xdiveProgress = 1.0 - pow(1.0 - xdiveRaw, 3.0)
        let xdiveDone = xdiveRaw >= 0.99

        // Traditional copy-paste chatbot crawls through 4 tedious manual stages over ~4.2s.
        let legacyProgress = min(0.86, max(0.04, t / 4.8))
        let legacyStage: String = {
            if t < 1.0 { return "Screenshot…" }
            if t < 2.2 { return "Switch tab…" }
            if t < 3.4 { return "Paste & wait…" }
            return "Still typing…"
        }()

        let prismGradient = LinearGradient(
            colors: [P.hold, P.canopyHi, P.sky, P.landed],
            startPoint: .leading,
            endPoint: .trailing
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    XdiveMark(size: 16)
                    Text("Lightspeed")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(P.ink)
                }
                Text("Sub-second voice + parallel agents")
                    .font(.system(size: 11.5))
                    .foregroundStyle(P.ink2)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Button {
                    cycleEpoch = Date()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(P.landed)
                        Text("50× faster")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(P.ink)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .glassControlFace(elevated: true, hovered: replayHover, cornerRadius: Theme.Radius.chip)
                }
                .buttonStyle(TactilePressStyle())
                .onHover { replayHover = $0 }
                .accessibilityHidden(true)
            }

            // Lane 1: xdive — 3 parallel prismatic threads (Hear / Plan / Act) snapping to Done in 0.3s
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("xdive")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                        .frame(width: 92, alignment: .leading)

                    GeometryReader { geo in
                        let fullW = max(12, geo.size.width)
                        let beamW = max(8, fullW * CGFloat(xdiveProgress))
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(P.glassWell)

                            // Ambient luminous beam bloom
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(prismGradient)
                                .frame(width: beamW)
                                .opacity(0.32)
                                .blur(radius: 5)

                            // Three parallel sub-agent micro-tracks firing concurrently
                            VStack(spacing: 2) {
                                ForEach(0..<3, id: \.self) { lane in
                                    let stagger = max(0.0, min(1.0, (xdiveProgress - Double(lane) * 0.06) / max(0.2, 1.0 - Double(lane) * 0.06)))
                                    Capsule()
                                        .fill(prismGradient)
                                        .frame(width: max(6, fullW * CGFloat(stagger)), height: 2.5)
                                        .opacity(0.92)
                                }
                            }
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(height: 16)

                    HStack(spacing: 4) {
                        if xdiveDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(P.landed)
                        }
                        Text(xdiveDone ? "0.3 s" : String(format: "%.1f s", t))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(xdiveDone ? P.landed : P.ink)
                    }
                    .frame(width: 58, alignment: .trailing)
                }

                // Lane 2: Copy-paste chatbot — sluggish single-threaded sequential crawl
                HStack(spacing: 6) {
                    Text("Copy-paste AI")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(P.ink3)
                        .frame(width: 92, alignment: .leading)

                    GeometryReader { geo in
                        let fullW = max(12, geo.size.width)
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(P.glassWell)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(P.ink3.opacity(0.34))
                                .frame(width: max(10, fullW * CGFloat(legacyProgress)))
                            Text(legacyStage)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(P.ink2)
                                .padding(.leading, 7)
                                .lineLimit(1)
                        }
                    }
                    .frame(height: 16)

                    Text("~18 s")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(P.ink3)
                        .frame(width: 58, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                    .fill(P.glassWell)
                Ellipse()
                    .fill(P.prismCobalt.opacity(0.55))
                    .frame(width: 120, height: 48)
                    .blur(radius: 26)
                    .offset(x: 16, y: -18)
                Ellipse()
                    .fill(P.prismWarm.opacity(0.45))
                    .frame(width: 96, height: 40)
                    .blur(radius: 24)
                    .offset(x: -54, y: -16)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [P.glassRim.opacity(0.65), P.glassBorder, P.glassBorder.opacity(0.4)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .accessibilityElement(children: .ignore)
        .obLabel("Lightspeed comparison: xdive finishes in 0.3 seconds with voice and parallel agents compared to about 18 seconds in copy-paste chat.")
    }
}

/// Liquid Glass chip on the atmospheric onboarding header band.
private struct SkyChip: View {
    let text: String
    var icon: String?
    var on = false
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
            Text(text).font(.system(size: 12.5, weight: .semibold))
            if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(P.landed) }
        }
        .foregroundStyle(P.ink)
        .padding(.horizontal, 12).frame(height: 30)
        .glassControlFace(elevated: true, cornerRadius: Theme.Radius.button)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .strokeBorder(on ? P.landed.opacity(0.55) : Color.clear, lineWidth: 1.25)
        )
        .fixedSize()
    }
}

/// A small Liquid Glass preview window on the onboarding header band.
private struct MiniWindow<Content: View>: View {
    var width: CGFloat
    var height: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Circle().fill(P.cutaway.opacity(0.85)).frame(width: 7, height: 7)
                Circle().fill(P.hold.opacity(0.85)).frame(width: 7, height: 7)
                Circle().fill(P.landed.opacity(0.85)).frame(width: 7, height: 7)
            }
            .padding(.leading, 10).padding(.top, 9)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(P.glassBorder, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
    }
}

private func lines(_ widths: [CGFloat]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        ForEach(widths.indices, id: \.self) { i in Capsule().fill(P.hairlineStrong).frame(width: widths[i], height: 5) }
    }
}

struct ShareArt: View {
    let recipients: [String]
    let privateApp: String?
    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                if privateApp != nil {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.stratos.opacity(0.82))
                        .frame(width: 150, height: 96).offset(x: -46, y: -18)
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.stratos.opacity(0.82))
                        .frame(width: 120, height: 80).offset(x: 62, y: 26)
                }
                MiniWindow(width: 190, height: 112) {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(P.glassWell).frame(width: 56, height: 72)
                        lines([96, 80, 104, 60])
                    }
                    .padding(10)
                }
                Text(privateApp.map { "Only \($0)" } ?? "Your screen")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.ink)
                    .padding(.horizontal, 10).frame(height: 22)
                    .glassControlFace(elevated: true, cornerRadius: Theme.Radius.chip)
                    .offset(y: 64)
            }
            HStack(spacing: 6) {
                ForEach(0..<5, id: \.self) { _ in Circle().fill(P.ink2.opacity(0.55)).frame(width: 4.5, height: 4.5) }
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 11)).foregroundStyle(P.ink2)
            }
            VStack(alignment: .leading, spacing: 8) {
                if recipients.isEmpty {
                    SkyChip(text: "This Mac only", icon: "desktopcomputer", on: true)
                } else {
                    ForEach(recipients.prefix(3), id: \.self) { SkyChip(text: $0, icon: "building.2.fill") }
                }
            }
        }
    }
}

struct PermissionsArt: View {
    let granted: [Bool]
    var body: some View {
        HStack(spacing: 24) {
            tile("hand.tap.fill", "Act", granted[0])
            tile("rectangle.dashed.badge.record", "See", granted[1])
            tile("mic.fill", "Hear", granted[2])
        }
    }

    func tile(_ icon: String, _ word: String, _ on: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(on ? P.landed : P.ink)
                .frame(width: 72, height: 72)
                .glassControlFace(elevated: true, cornerRadius: 16)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(on ? P.landed : P.ink3)
                        .background(Circle().fill(P.surface))
                        .offset(x: 6, y: -6)
                }
            Text(word)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(P.ink)
                .padding(.horizontal, 10).frame(height: 22)
                .glassControlFace(elevated: false, cornerRadius: Theme.Radius.chip)
        }
    }
}

/// The practice directory with xdive doing the search (first try).
struct PracticeStage: View {
    let phase: GuidePhase

    static let card = CGRect(x: 150, y: 22, width: 380, height: 126)
    static let field = CGPoint(x: 150 + 16 + 150, y: 22 + 14 + 17 + 10 + 14)
    static let search = CGPoint(x: 150 + 16 + 230 + 8 + 66, y: 22 + 14 + 17 + 10 + 20)
    static let rest = CGPoint(x: 610, y: 116)

    var query: String { phase.rawValue >= GuidePhase.typing.rawValue ? "Jev" : "" }
    var result: String { phase == .done ? "Results for Jev: Jev Lindqvist" : "No search yet" }

    var target: CGPoint {
        switch phase {
        case .idle, .asked: return Self.rest
        case .clickField, .typing: return Self.field
        case .pressSearch, .done: return Self.search
        }
    }

    var buddy: BuddyState {
        switch phase {
        case .idle: return .idle
        case .asked: return .thinking
        case .clickField, .typing, .pressSearch: return .working
        case .done: return .done
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    Circle().fill(P.cutaway.opacity(0.85)).frame(width: 8, height: 8)
                    Circle().fill(P.hold.opacity(0.85)).frame(width: 8, height: 8)
                    Circle().fill(P.landed.opacity(0.85)).frame(width: 8, height: 8)
                    Text("Practice: Directory").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink).padding(.leading, 8)
                }
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(P.ink2)
                        Text(query.isEmpty ? "Search people" : query).font(.system(size: 12.5))
                            .foregroundStyle(query.isEmpty ? P.ink2 : P.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 9).frame(width: 230, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(P.glassWell))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(phase == .clickField || phase == .typing ? P.canopy : P.glassBorder,
                                    lineWidth: phase == .clickField || phase == .typing ? 1.75 : 0.75)
                    )
                    Text("Search").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink)
                        .frame(width: 76, height: 28)
                        .glassControlFace(elevated: true, cornerRadius: 7)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(phase == .pressSearch ? P.canopy : Color.clear, lineWidth: 1.75)
                        )
                }
                HStack(spacing: 6) {
                    if phase == .done {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(P.landed)
                    }
                    Text(result).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(P.ink2)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
            .frame(width: Self.card.width, height: Self.card.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(P.glassBorder, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.20), radius: 18, y: 10)
            .offset(x: Self.card.minX, y: Self.card.minY)

            if phase == .asked {
                Text("\u{201C}Search the directory for Jev\u{201D}")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.ink)
                    .padding(.horizontal, 12).frame(height: 30)
                    .glassControlFace(elevated: true, cornerRadius: Theme.Radius.button)
                    .fixedSize()
                    .offset(x: 470, y: 64)
            }
            BuddyView(state: buddy).scaleEffect(1.4)
                .frame(width: 28, height: 28)
                .offset(x: target.x - 4, y: target.y - 4)
            if phase.running && phase != .asked {
                Text(phase.caption).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.buttonPrimaryText)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(P.canopy))
                    .fixedSize()
                    .offset(x: target.x + 30, y: target.y + 22)
            }
        }
        .frame(width: 720, height: OnboardingView.practiceHeight)
    }
}
