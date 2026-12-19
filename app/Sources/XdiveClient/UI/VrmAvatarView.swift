import CoreGraphics
import Foundation
import SwiftUI

/// Local availability status of a `.vrm` humanoid asset from `styles.json`.
public enum VrmLocalAssetStatus: Sendable, Equatable {
    case cached(URL)
    case streamViaStage(modelId: String)

    public var isCachedLocally: Bool {
        if case .cached = self { return true }
        return false
    }

    public var statusNote: String {
        switch self {
        case .cached:
            return "Ready locally"
        case .streamViaStage:
            return "Streams via 3D stage"
        }
    }
}

/// Deterministic traits for a 3D VRM avatar backed by `styles.json` (`seed-san`, `vrm1-constraint-twist`, etc.).
public struct VrmActorTraits: Sendable, Equatable {
    public struct Palette: Sendable, Equatable {
        public let backdropLight: UInt32
        public let backdropDark: UInt32
        public let hairPrimary: UInt32
        public let hairHighlight: UInt32
        public let hairShadow: UInt32
        public let outfitPrimary: UInt32
        public let outfitAccent: UInt32
        public let irisHex: UInt32
        public let rimHex: UInt32
    }

    public let actorId: String
    public let hash: UInt32
    public let modelId: String
    public let modelName: String
    public let palette: Palette
    public let hasBobHair: Bool
    public let blink: LivingCharacterTraits.BlinkSchedule

    public static let seedSanPalette = Palette(
        backdropLight: 0xE2F3F0,
        backdropDark: 0x182B2E,
        hairPrimary: 0x359691,
        hairHighlight: 0x7CE0D3,
        hairShadow: 0x1D5C5C,
        outfitPrimary: 0x263445,
        outfitAccent: 0x52D1B8,
        irisHex: 0x2A8A88,
        rimHex: 0x8EF5E8
    )

    public static let vrm1Palette = Palette(
        backdropLight: 0xE4E9FB,
        backdropDark: 0x1B2138,
        hairPrimary: 0x4A63B8,
        hairHighlight: 0x90AAFF,
        hairShadow: 0x27356E,
        outfitPrimary: 0x2B2F44,
        outfitAccent: 0x7A9BFF,
        irisHex: 0x4360CC,
        rimHex: 0xA8C0FF
    )

    public static let coralStagePalette = Palette(
        backdropLight: 0xF9E8EC,
        backdropDark: 0x301D28,
        hairPrimary: 0xB85A77,
        hairHighlight: 0xF29BB4,
        hairShadow: 0x6E2D45,
        outfitPrimary: 0x33273A,
        outfitAccent: 0xF2849E,
        irisHex: 0xA84569,
        rimHex: 0xFFB8CE
    )

    public static func forActor(
        _ id: String,
        registry: AvatarStyleRegistry = .shared,
        modelIdOverride: String? = nil
    ) -> VrmActorTraits {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = trimmed.isEmpty ? "xdive" : trimmed
        let h = LivingCharacterTraits.fnv1a32(key)

        let vrmRows = registry.vrmEntries
        let selectedRow: AvatarStyleEntry? = {
            if let override = modelIdOverride?.lowercased(),
               let match = vrmRows.first(where: { $0.id.lowercased() == override }) {
                return match
            }
            if modelIdOverride != nil {
                return nil
            }
            guard !vrmRows.isEmpty else { return nil }
            return vrmRows[Int((h >> 3) % UInt32(vrmRows.count))]
        }()

        let modelId = selectedRow?.id ?? (modelIdOverride ?? "seed-san")
        let modelName = selectedRow?.name ?? (modelId == "vrm1-constraint-twist" ? "VRM1" : "Seed-san")

        let palette: Palette
        let hasBobHair: Bool
        if modelId.lowercased().contains("coral") {
            palette = coralStagePalette
            hasBobHair = true
        } else if modelId.lowercased().contains("seed") {
            palette = seedSanPalette
            hasBobHair = true
        } else if modelId.lowercased().contains("vrm1") {
            palette = vrm1Palette
            hasBobHair = false
        } else {
            let pool = [seedSanPalette, vrm1Palette, coralStagePalette]
            palette = pool[Int((h >> 9) % UInt32(pool.count))]
            hasBobHair = (h & 1) == 0
        }

        let phaseFrac = Double((h >> 11) & 0xFF) / 255.0
        let schedule = LivingCharacterTraits.BlinkSchedule(
            firstSec: phaseFrac * 2.0,
            intervalSec: 3.1 + Double((h >> 4) & 0x0F) * 0.08,
            durationSec: 0.14
        )
        return VrmActorTraits(
            actorId: key,
            hash: h,
            modelId: modelId,
            modelName: modelName,
            palette: palette,
            hasBobHair: hasBobHair,
            blink: schedule
        )
    }

    public static func localAssetStatus(for modelId: String, fileManager: FileManager = .default) -> VrmLocalAssetStatus {
        let home = fileManager.homeDirectoryForCurrentUser
        let safeId = modelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = [
            home.appendingPathComponent(".xdive/avatars/vrm/\(safeId).vrm"),
            home.appendingPathComponent("Library/Caches/xdive/vrm/\(safeId).vrm"),
        ]
        for url in candidates where fileManager.fileExists(atPath: url.path) {
            return .cached(url)
        }
        return .streamViaStage(modelId: safeId)
    }
}

/// Stylized studio-lit 3D humanoid bust preview for VRM avatars (`seed-san`, `vrm1-constraint-twist`).
/// Renders crisply natively even before the 10MB `.vrm` asset is streamed by `show-an-ai-as-a-living-face`.
public struct VrmAvatarView: View {
    public let actorId: String
    public let modelIdOverride: String?
    public let size: CGFloat
    public let speaking: Bool
    public let speechLevel: Double
    public let lookOverride: CGPoint?
    public let blinkOverride: Double?
    public let mouthOverride: Double?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.livingAvatarStatic) private var staticShot

    public init(
        actorId: String,
        modelIdOverride: String? = nil,
        size: CGFloat = 38,
        speaking: Bool = false,
        speechLevel: Double = 0,
        lookOverride: CGPoint? = nil,
        blinkOverride: Double? = nil,
        mouthOverride: Double? = nil
    ) {
        self.actorId = actorId
        self.modelIdOverride = modelIdOverride
        self.size = size
        self.speaking = speaking
        self.speechLevel = speechLevel
        self.lookOverride = lookOverride
        self.blinkOverride = blinkOverride
        self.mouthOverride = mouthOverride
    }

    private var traits: VrmActorTraits {
        VrmActorTraits.forActor(actorId, modelIdOverride: modelIdOverride)
    }

    public var body: some View {
        let paused = reduceMotion || staticShot
        let activeTraits = traits
        return TimelineView(.animation(paused: paused)) { ctx in
            let now = ctx.date.timeIntervalSinceReferenceDate
            let look = lookOverride ?? (paused ? CGPoint(x: 0.08, y: -0.04) : CGPoint(
                x: 0.22 * sin(now * 0.45 + Double(activeTraits.hash & 0xFF) * 0.05),
                y: 0.10 * cos(now * 0.35 + Double((activeTraits.hash >> 8) & 0xFF) * 0.05)
            ))
            let blink = blinkOverride ?? (paused ? 0 : LivingCharacterMotion.blinkWeight(
                at: abs(now.truncatingRemainder(dividingBy: 3600)),
                schedule: activeTraits.blink
            ))
            let mouth = mouthOverride ?? (speaking ? (paused ? 0.48 : LivingCharacterMotion.mouthAperture(
                speaking: true,
                speechLevel: speechLevel,
                time: now,
                seed: activeTraits.hash,
                reduceMotion: reduceMotion
            )) : 0)

            Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, canvasSize in
                Self.drawVrmBust(
                    in: &context,
                    size: canvasSize,
                    traits: activeTraits,
                    isDark: colorScheme == .dark,
                    look: look,
                    blink: blink,
                    mouthOpen: mouth,
                    speaking: speaking,
                    suppressInternalBorder: false
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    public static func drawVrmBust(
        in context: inout GraphicsContext,
        size: CGSize,
        traits: VrmActorTraits,
        isDark: Bool,
        look: CGPoint,
        blink: Double,
        mouthOpen: Double,
        speaking: Bool,
        suppressInternalBorder: Bool = false
    ) {
        let side = min(size.width, size.height)
        guard side > 1 else { return }
        let s = side / 100.0
        let ox = (size.width - side) * 0.5
        let oy = (size.height - side) * 0.5

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
        }

        let p = traits.palette
        let ringInset: CGFloat = suppressInternalBorder ? 0.0 : (speaking ? 3.5 : 2.0)
        let circleRect = rect(ringInset, ringInset, 100 - ringInset * 2, 100 - ringInset * 2)
        let circlePath = Path(ellipseIn: circleRect)

        // 1. Studio 3D stage radial backdrop
        let bgOuter = srgb(isDark ? p.backdropDark : p.backdropLight)
        let bgInner = srgb(p.rimHex, opacity: isDark ? 0.28 : 0.42)
        context.fill(circlePath, with: .color(bgOuter))
        context.fill(
            circlePath,
            with: .radialGradient(
                Gradient(colors: [bgInner, Color.clear]),
                center: pt(36, 28),
                startRadius: 2 * s,
                endRadius: 58 * s
            )
        )

        // 2. Sculpted 3D humanoid bust clipped inside studio sphere
        context.drawLayer { layer in
            layer.clip(to: circlePath)

            // Back hair volume with 3D specular gradient
            var backHair = Path()
            if traits.hasBobHair {
                backHair.move(to: pt(20, 74))
                backHair.addCurve(to: pt(50, 14), control1: pt(16, 34), control2: pt(28, 14))
                backHair.addCurve(to: pt(80, 74), control1: pt(72, 14), control2: pt(84, 34))
                backHair.addQuadCurve(to: pt(50, 82), control: pt(68, 84))
                backHair.addQuadCurve(to: pt(20, 74), control: pt(32, 84))
            } else {
                backHair.move(to: pt(24, 62))
                backHair.addCurve(to: pt(50, 15), control1: pt(20, 32), control2: pt(30, 15))
                backHair.addCurve(to: pt(76, 62), control1: pt(70, 15), control2: pt(80, 32))
                backHair.addLine(to: pt(72, 68))
                backHair.addLine(to: pt(28, 68))
            }
            backHair.closeSubpath()
            layer.fill(
                backHair,
                with: .linearGradient(
                    Gradient(colors: [srgb(p.hairHighlight), srgb(p.hairPrimary), srgb(p.hairShadow)]),
                    startPoint: pt(34, 14),
                    endPoint: pt(66, 82)
                )
            )

            // Sculpted shoulders & VRM jacket collar
            var torso = Path()
            torso.move(to: pt(16, 102))
            torso.addQuadCurve(to: pt(42, 77), control: pt(24, 80))
            torso.addLine(to: pt(58, 77))
            torso.addQuadCurve(to: pt(84, 102), control: pt(76, 80))
            torso.closeSubpath()
            layer.fill(
                torso,
                with: .linearGradient(
                    Gradient(colors: [srgb(p.outfitPrimary), srgb(0x141722)]),
                    startPoint: pt(50, 76),
                    endPoint: pt(50, 102)
                )
            )

            // Crisp jacket accent V-trim
            var trim = Path()
            trim.move(to: pt(42, 78))
            trim.addLine(to: pt(50, 91))
            trim.addLine(to: pt(58, 78))
            layer.stroke(trim, with: .color(srgb(p.outfitAccent)), style: StrokeStyle(lineWidth: max(1.0, 2.6 * s), lineCap: .round, lineJoin: .round))

            // Neck with ambient occlusion shadow
            let neck = Path(roundedRect: rect(44.5, 67, 11, 14), cornerRadius: 4 * s)
            layer.fill(
                neck,
                with: .linearGradient(
                    Gradient(colors: [srgb(0xE0BDA7), srgb(0xF8E2D4)]),
                    startPoint: pt(50, 67),
                    endPoint: pt(50, 81)
                )
            )

            // 3D-shaded anime/VRM head silhouette
            var face = Path()
            face.move(to: pt(29, 44))
            face.addCurve(to: pt(71, 44), control1: pt(29, 23), control2: pt(71, 23))
            face.addCurve(to: pt(50, 72), control1: pt(71, 61), control2: pt(61, 71))
            face.addCurve(to: pt(29, 44), control1: pt(39, 71), control2: pt(29, 61))
            face.closeSubpath()
            layer.fill(
                face,
                with: .radialGradient(
                    Gradient(colors: [srgb(0xFFF3EB), srgb(0xFCE4D6), srgb(0xE7C5B3)]),
                    center: pt(44, 42),
                    startRadius: 3 * s,
                    endRadius: 34 * s
                )
            )

            // Soft 3D cheek blush
            let blushColor = srgb(0xF29AA0, opacity: 0.34)
            layer.fill(Path(ellipseIn: rect(33, 53.5, 7.5, 4.0)), with: .color(blushColor))
            layer.fill(Path(ellipseIn: rect(59.5, 53.5, 7.5, 4.0)), with: .color(blushColor))

            // Expressive VRM anime eyes with iris gradient, gaze, specular catchlight & blink
            let gazeDx = CGFloat(look.x) * 2.4
            let gazeDy = CGFloat(look.y) * 1.6
            let eyeScaleY = CGFloat(max(0.08, 1.0 - blink))
            let eyeY: CGFloat = 49.0
            let lashW = max(0.85, 2.2 * s)

            if blink >= 0.78 {
                for ex: CGFloat in [40.5, 59.5] {
                    var lid = Path()
                    lid.move(to: pt(ex - 4.4, eyeY + 0.8))
                    lid.addQuadCurve(to: pt(ex + 4.4, eyeY + 0.8), control: pt(ex, eyeY + 3.4))
                    layer.stroke(lid, with: .color(srgb(0x23202A)), style: StrokeStyle(lineWidth: lashW, lineCap: .round))
                }
            } else {
                for ex: CGFloat in [40.5, 59.5] {
                    let sclera = Path(ellipseIn: rect(ex - 4.6, eyeY - 4.8 * eyeScaleY, 9.2, 9.6 * eyeScaleY))
                    layer.fill(sclera, with: .color(.white))

                    let ix = ex + gazeDx
                    let iy = eyeY + gazeDy
                    let irisRect = rect(ix - 3.1, iy - 3.7 * eyeScaleY, 6.2, 7.4 * eyeScaleY)
                    layer.fill(
                        Path(ellipseIn: irisRect),
                        with: .linearGradient(
                            Gradient(colors: [srgb(0x1D1E2C), srgb(p.irisHex), srgb(p.hairHighlight)]),
                            startPoint: pt(ix, iy - 3.6),
                            endPoint: pt(ix, iy + 3.6)
                        )
                    )

                    // Crisp upper eyelash
                    var lash = Path()
                    lash.move(to: pt(ex - 5.0, eyeY - 3.2 * eyeScaleY))
                    lash.addQuadCurve(to: pt(ex + 5.0, eyeY - 3.0 * eyeScaleY), control: pt(ex, eyeY - 6.0 * eyeScaleY))
                    layer.stroke(lash, with: .color(srgb(0x1E1B26)), style: StrokeStyle(lineWidth: lashW, lineCap: .round))

                    // Specular anime catchlight
                    if blink < 0.45 {
                        layer.fill(
                            Path(ellipseIn: rect(ix - 1.8, iy - 2.3 * eyeScaleY, 2.2, 2.2 * eyeScaleY)),
                            with: .color(.white.opacity(0.95))
                        )
                    }
                }
            }

            // Mouth (lip-sync or warm VRM smile)
            let mouthY: CGFloat = 61.5
            if mouthOpen > 0.05 {
                let mRx = CGFloat(2.8 + 2.2 * mouthOpen)
                let mRy = CGFloat(1.4 + 3.8 * mouthOpen)
                layer.fill(Path(ellipseIn: rect(50 - mRx, mouthY - mRy, mRx * 2, mRy * 2)), with: .color(srgb(0x7A3A48)))
            } else {
                var smile = Path()
                smile.move(to: pt(46.2, mouthY))
                smile.addQuadCurve(to: pt(53.8, mouthY), control: pt(50, mouthY + 2.6))
                layer.stroke(smile, with: .color(srgb(0x7A4B4E)), style: StrokeStyle(lineWidth: max(0.7, 1.6 * s), lineCap: .round))
            }

            // Sculpted front bangs + anime halo sheen
            var bangs = Path()
            bangs.move(to: pt(24, 46))
            bangs.addCurve(to: pt(50, 17), control1: pt(24, 24), control2: pt(34, 17))
            bangs.addCurve(to: pt(76, 46), control1: pt(66, 17), control2: pt(76, 24))
            bangs.addLine(to: pt(71, 47))
            bangs.addQuadCurve(to: pt(62, 34), control: pt(68, 36))
            bangs.addLine(to: pt(57, 43))
            bangs.addLine(to: pt(51, 33))
            bangs.addLine(to: pt(44, 43))
            bangs.addLine(to: pt(38, 34))
            bangs.addQuadCurve(to: pt(29, 47), control: pt(32, 36))
            bangs.closeSubpath()
            layer.fill(
                bangs,
                with: .linearGradient(
                    Gradient(colors: [srgb(p.hairHighlight), srgb(p.hairPrimary), srgb(p.hairShadow)]),
                    startPoint: pt(35, 17),
                    endPoint: pt(65, 48)
                )
            )

            // Studio specular hair crown rim highlight
            var sheen = Path()
            sheen.move(to: pt(34, 28))
            sheen.addQuadCurve(to: pt(63, 27), control: pt(48, 22))
            layer.stroke(sheen, with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: max(0.9, 2.2 * s), lineCap: .round))
        }

        // 3. Crisp studio sphere rim border
        if !suppressInternalBorder {
            let rim = speaking
                ? srgb(p.outfitAccent, opacity: 0.92)
                : (isDark ? srgb(p.rimHex, opacity: 0.32) : srgb(p.hairShadow, opacity: 0.24))
            context.stroke(
                circlePath,
                with: .color(rim),
                lineWidth: speaking ? max(1.0, side * 0.055) : max(0.65, side * 0.028)
            )
        }
    }

    private static func srgb(_ hex: UInt32, opacity: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }
}
