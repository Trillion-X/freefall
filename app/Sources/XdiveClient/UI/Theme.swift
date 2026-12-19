import AppKit
import SwiftUI

/// xdive design tokens mapped strictly to Trillion's canonical `screen-look`
/// resolved palettes (`trillion` light + `trillion-black` dark from
/// `tools/screen-look/read-data/resolve-screen-look-palette.js`) and
/// `look-readability.json` contrast floors.
public enum Theme {
    /// True when `app` resolves to a dark appearance. Passing only dark names to
    /// `bestMatch(from:)` always returned non-nil even in light mode, rendering
    /// white text on light Liquid Glass.
    public static func isDark(_ app: NSAppearance) -> Bool {
        let match = app.bestMatch(from: [
            .aqua, .vibrantLight, .accessibilityHighContrastAqua,
            .darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua,
        ])
        return match == .darkAqua || match == .vibrantDark || match == .accessibilityHighContrastDarkAqua
    }

    /// Light/dark colour from two hex values (alpha optional).
    static func dynamic(_ light: UInt32, _ dark: UInt32, la: CGFloat = 1, da: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            isDark(app) ? NSColor(hex: dark, alpha: da) : NSColor(hex: light, alpha: la)
        })
    }

    /// Canonical `screen-look` palette tokens (`trillion` light / `trillion-black` dark).
    public enum Palette {
        // Primary accent (`--accent-primary` / `--button-primary-bg`, Trillion thread red `#FF1D1D`).
        public static let canopy = dynamic(0xFF1D1D, 0xFF1D1D)
        public static let canopyHi = dynamic(0xFF4141, 0xFF4141)
        public static let canopyDeep = dynamic(0xE01212, 0xE01212)
        public static let canopySoft = dynamic(0xFF1D1D, 0xFF1D1D, la: 0.11, da: 0.18)
        public static let buttonPrimaryText = Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)

        // Semantic tones (`--color-info`, `--color-warning`, `--color-error`, `--color-success`).
        // `--color-error` stays distinct from `--accent-primary` per `one-look-rules.json`.
        public static let sky = dynamic(0x2563EB, 0x6AA8FF)
        public static let hold = dynamic(0xB45309, 0xF59E0B)
        public static let holdDeep = dynamic(0x92400E, 0xD97706)
        public static let cutaway = dynamic(0xB42318, 0xFF6B6B)
        public static let landed = dynamic(0x16865C, 0x4FCF94)
        public static let landedSoft = dynamic(0x16865C, 0x4FCF94, la: 0.14, da: 0.18)

        // Single ink ladder (`--ink`: `#191919` light / `#FFFFFF` dark; WCAG-verified steps).
        public static let ink = dynamic(0x191919, 0xFFFFFF)
        public static let ink2 = dynamic(0x191919, 0xFFFFFF, la: 0.74, da: 0.80)      // `--text-secondary` (7.3:1 light / 11.4:1 dark)
        public static let ink3 = dynamic(0x191919, 0xFFFFFF, la: 0.60, da: 0.64)      // `--text-muted` (4.6:1 light / 7.2:1 dark)
        public static let hairline = dynamic(0x191919, 0xFFFFFF, la: 0.10, da: 0.12)  // `--border-primary` (`--ink-4`)
        public static let hairlineStrong = dynamic(0x191919, 0xFFFFFF, la: 0.16, da: 0.18) // `--border-secondary` (`--ink-5`)
        public static let focusBorder = dynamic(0x191919, 0xFFFFFF, la: 0.90, da: 0.90)    // `--border-focus`

        // Surfaces (`--surface-base`, `--surface-1..3`) & Liquid Glass translucent layers.
        public static let surfaceBase = dynamic(0xF4F0E8, 0x000000)
        public static let surface = dynamic(0xFFFDF8, 0x141414)
        public static let surfaceRaised = dynamic(0xFFFEFC, 0x1C1C1C)
        public static let surfaceSunken = dynamic(0xF4F0E8, 0x0D0D0D)
        public static let glassWell = dynamic(0x191919, 0xFFFFFF, la: 0.045, da: 0.065)  // `--glass-bg-input` / `--ink-2..3`
        public static let glassElevated = dynamic(0xFFFFFF, 0xFFFFFF, la: 0.95, da: 0.14) // `--surface-3` / `--ink-4..5`
        public static let glassHover = dynamic(0x191919, 0xFFFFFF, la: 0.065, da: 0.095) // `--glass-bg-hover` / `--ink-3`
        public static let glassBorder = dynamic(0x191919, 0xFFFFFF, la: 0.11, da: 0.14)  // `--border-primary`
        public static let glassRim = dynamic(0xFFFFFF, 0xFFFFFF, la: 0.80, da: 0.18)     // `--surface-edge` specular rim
        public static let materialTint = dynamic(0xFFFDF8, 0x141414, la: 0.82, da: 0.84) // Liquid Glass translucency veil
        /// Grounded, high-contrast Liquid Glass backing for the menu-bar popover (96% opacity
        /// deep obsidian `#141416` in dark / crisp pure `#FFFFFF` in light, layered over a
        /// native macOS `.popover` blur backdrop) so text never washes out or turns see-through
        /// over bright webpages while WindowServer renders an unclipped native popover shadow.
        public static let popoverGlassBacking = dynamic(0xFFFFFF, 0x141416, la: 0.96, da: 0.96)
        public static let stratos = Color(nsColor: NSColor(hex: 0x0D0D0D))

        // Button face depth tokens (`resolveScreenLookButton` / `ButtonLook.swift`).
        public static let buttonSheenTop = Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.16)
        public static let buttonSheenBottom = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.10)
        public static let buttonEdge = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.22)
        public static let buttonHighlight = Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.30)
        public static let buttonPressedHighlight = Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 0.12)
        public static let buttonContact = Color(.sRGB, red: 0.098, green: 0.098, blue: 0.098, opacity: 0.16)
        public static let buttonShadow = Color(.sRGB, red: 0.098, green: 0.098, blue: 0.098, opacity: 0.14)

        // Optical Liquid Glass prism refraction spectrum (derived from screen-look
        // semantic spectrum: champagne-hold, thread-red canopy, iridescent violet, cobalt-sky).
        public static let prismWarm = dynamic(0xF5D08A, 0xFFE4A3, la: 0.30, da: 0.34)
        public static let prismCoral = dynamic(0xFF1D1D, 0xFF3B30, la: 0.16, da: 0.26)
        public static let prismViolet = dynamic(0x7C4DFF, 0x8B5CF6, la: 0.14, da: 0.24)
        public static let prismCobalt = dynamic(0x2563EB, 0x3B82F6, la: 0.16, da: 0.28)
        public static let emblemFill = dynamic(0x191919, 0x16161A)
        public static let emblemInk = Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 1)
    }

    public enum Gradient {
        public static func colors(for s: BuddyState) -> [Color] {
            switch s {
            case .waiting, .paused: return [Palette.hold.opacity(0.85), Palette.hold, Palette.holdDeep]
            case .error: return [Palette.cutaway.opacity(0.85), Palette.cutaway, Palette.cutaway]
            default: return [Palette.canopyHi, Palette.canopy, Palette.canopyDeep]
            }
        }
        public static func body(for s: BuddyState) -> LinearGradient {
            LinearGradient(colors: colors(for: s), startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        /// Altitude: high (cool) to horizon (warm), for onboarding art.
        public static let altitude = LinearGradient(
            colors: [Color(nsColor: NSColor(hex: 0x8DB3EC)), Color(nsColor: NSColor(hex: 0xC9D3EA)), Color(nsColor: NSColor(hex: 0xF6C9A8)), Color(nsColor: NSColor(hex: 0xF4A27C))],
            startPoint: .top, endPoint: .bottom)
    }

    public enum Typography {
        public static let display = Font.system(size: 26, weight: .semibold)
        public static let title = Font.system(size: 15, weight: .semibold)
        public static let headline = Font.system(size: 13, weight: .semibold)
        public static let body = Font.system(size: 13)
        public static let bubble = Font.system(size: 13.5, weight: .medium)
        public static let label = Font.system(size: 12, weight: .semibold)
        public static let callout = Font.system(size: 12)
        public static let caption = Font.system(size: 11, weight: .medium)
        public static let mono = Font.system(size: 11, weight: .regular).monospacedDigit()
        public static let monoStrong = Font.system(size: 11, weight: .semibold).monospacedDigit()
    }

    /// Strict concentric corner ladder derived from `screen-look` (`nestedCorner(outer, gap) = max(0, outer - gap)`).
    /// Outer popover (24pt) − 12pt padding = 12pt cards/wells;
    /// 12pt track − 3pt padding = 9pt segments;
    /// 12pt ask well − 6pt inset = 6pt inner controls/badges;
    /// 8pt standalone buttons/chips (`--radius-lg`). Zero capsules or circles on buttons.
    public enum Radius {
        public static func nested(in outer: CGFloat, gap: CGFloat) -> CGFloat { max(0, outer - gap) }

        public static let popover: CGFloat = 24
        public static let bubble: CGFloat = 14
        public static let window: CGFloat = 12
        public static let card: CGFloat = nested(in: popover, gap: Space.popoverPadding) // 12
        public static let field: CGFloat = nested(in: popover, gap: Space.popoverPadding) // 12
        public static let segment: CGFloat = nested(in: field, gap: 3) // 9
        public static let button: CGFloat = 8
        public static let innerControl: CGFloat = nested(in: field, gap: 6) // 6
        public static let chip: CGFloat = 6
        public static let keycap: CGFloat = 6
    }

    public enum Space {
        public static let s4: CGFloat = 4, s6: CGFloat = 6, s8: CGFloat = 8, s12: CGFloat = 12
        public static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        public static let popoverPadding: CGFloat = 12
    }

    public enum Motion {
        public static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        static func spring(_ r: Double, _ d: Double) -> Animation {
            reduce ? .easeOut(duration: 0.2) : .spring(response: r, dampingFraction: d)
        }
        public static var snappy: Animation { spring(0.28, 0.82) }
        public static var buddy: Animation { spring(0.42, 0.72) }
        public static var soft: Animation { spring(0.55, 0.90) }
        public static var pop: Animation { spring(0.32, 0.60) }
    }

    public enum Duration {
        public static let micro = 0.12, fast = 0.18, base = 0.24, slow = 0.40
    }

    public enum Buddy {
        public static let size: CGFloat = 28
        public static let tip = CGPoint(x: 3, y: 3)
        public static let tipToCenter = CGSize(width: 13, height: 13)
        public static let restOffset = CGSize(width: 24, height: 20)
        public static let breathPeriod: Double = 3.6
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) / speed.factor }

        /// How fast the companion glides to a target (Settings > Drawings).
        public enum Speed: String, CaseIterable, Sendable {
            case slow, normal, fast
            public var factor: Double { self == .slow ? 0.65 : self == .fast ? 1.6 : 1 }
        }
        nonisolated(unsafe) public static var speed: Speed = .normal
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
        public static let pillGap: CGFloat = 22
    }

    public enum Accessibility {
        public static var increaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
        public static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    }
}

/// What the Drop shows. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .paused: return "Paused"
        case .error: return "Error"
        case .done: return "Done"
        }
    }

    public var dot: Color {
        switch self {
        case .waiting, .paused: return Theme.Palette.hold
        case .error: return Theme.Palette.cutaway
        case .done: return Theme.Palette.landed
        default: return Theme.Palette.canopy
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// Material that honours Reduce Transparency and Increase Contrast.
public struct FloatingSurface<S: Shape>: ViewModifier {
    let shape: S
    let material: Material
    public func body(content: Content) -> some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
            || ProcessInfo.processInfo.environment["FREEFALL_SOLID"] == "1"
        content
            .background {
                if solid {
                    shape.fill(Theme.Palette.surface)
                } else {
                    shape.fill(material).overlay(shape.fill(Theme.Palette.materialTint))
                }
            }
            .overlay(shape.stroke(Theme.Accessibility.increaseContrast ? Theme.Palette.ink.opacity(0.35) : Theme.Palette.hairline,
                                  lineWidth: Theme.Accessibility.increaseContrast ? 1 : 0.5))
            .shadow(color: .black.opacity(0.16), radius: 9, y: 6)
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
    }
}

extension View {
    public func floatingSurface<S: Shape>(_ shape: S, material: Material = .ultraThinMaterial) -> some View {
        modifier(FloatingSurface(shape: shape, material: material))
    }
}

/// Crisp geometric `xdive` vector monogram on a 24×24 coordinate grid:
/// an upper downward dive chevron (`V`) mirrored by a lower chevron (`^`)
/// separated by a razor-sharp waist gap to form a kinetic geometric `X`.
/// Scales cleanly from 16pt menu-bar template icons up to large brand marks.
public struct XdiveLogoShape: Shape {
    public init() {}

    public static let upperChevronPoints: [(CGFloat, CGFloat)] = [
        (3.6, 3.2), (8.0, 3.2), (12.0, 7.4), (16.0, 3.2), (20.4, 3.2), (12.0, 12.0),
    ]

    public static let lowerChevronPoints: [(CGFloat, CGFloat)] = [
        (3.6, 20.8), (12.0, 12.0), (20.4, 20.8), (16.0, 20.8), (12.0, 16.6), (8.0, 20.8),
    ]

    public func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24
        let sy = rect.height / 24
        func pt(_ raw: (CGFloat, CGFloat)) -> CGPoint {
            CGPoint(x: rect.minX + raw.0 * sx, y: rect.minY + raw.1 * sy)
        }
        var path = Path()
        for polygon in [Self.upperChevronPoints, Self.lowerChevronPoints] {
            guard let first = polygon.first else { continue }
            path.move(to: pt(first))
            for raw in polygon.dropFirst() {
                path.addLine(to: pt(raw))
            }
            path.closeSubpath()
        }
        return path
    }
}
