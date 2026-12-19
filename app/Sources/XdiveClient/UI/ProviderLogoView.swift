import SwiftUI

/// Canonical provider & harness brand resolver for crisp authentic geometric vector marks
/// across Onboarding, Settings, and `LivingActorAvatar` corner badges.
public enum ProviderBrand: String, CaseIterable, Sendable, Equatable {
    case openai
    case anthropic
    case gemini
    case antigravity
    case opencode
    case pi
    case hermes
    case cursor
    case t3Code = "t3-code"
    case windsurf
    case aider
    case goose
    case zed
    case ollama
    case mlx
    case openrouter
    case deepseek
    case groq
    case local
    case custom

    /// Human-readable brand label.
    public var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .antigravity: return "Antigravity"
        case .opencode: return "OpenCode"
        case .pi: return "Pi"
        case .hermes: return "Hermes"
        case .cursor: return "Cursor"
        case .t3Code: return "T3 Code"
        case .windsurf: return "Windsurf"
        case .aider: return "Aider"
        case .goose: return "Goose"
        case .zed: return "Zed"
        case .ollama: return "Ollama"
        case .mlx: return "MLX"
        case .openrouter: return "OpenRouter"
        case .deepseek: return "DeepSeek"
        case .groq: return "Groq"
        case .local: return "Local"
        case .custom: return "Custom"
        }
    }

    /// Resolves any provider name, harness id, model name, or CLI slug into a canonical `ProviderBrand`.
    public static func resolve(_ raw: String?) -> ProviderBrand? {
        guard let raw else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return nil }

        // Direct exact matches first.
        switch cleaned {
        case "openai", "chatgpt", "chatgpt plan", "codex", "gpt": return .openai
        case "anthropic", "claude", "claude-code", "claude code": return .anthropic
        case "gemini", "google", "google-gemini", "google gemini": return .gemini
        case "antigravity", "agy": return .antigravity
        case "opencode", "open-code": return .opencode
        case "pi", "pi-agent": return .pi
        case "hermes": return .hermes
        case "cursor", "cursor-agent": return .cursor
        case "t3", "t3-code", "t3 code", "t3code": return .t3Code
        case "windsurf", "codeium": return .windsurf
        case "aider": return .aider
        case "goose": return .goose
        case "zed", "zed-acp", "zed (acp)": return .zed
        case "ollama": return .ollama
        case "mlx", "mlx-local", "mlx local", "apple-mlx": return .mlx
        case "openrouter", "open-router": return .openrouter
        case "deepseek": return .deepseek
        case "groq": return .groq
        case "local", "lm-studio", "lm studio", "lmstudio", "muse-glimmer-local", "muse-glimmer", "muse-glimmer-1.5-30b", "on-device", "demo": return .local
        case "custom", "custom-mcp", "custom-acp", "custom-openai-compatible", "cline", "roo-code", "mastra": return .custom
        default: break
        }

        // Token / substring inference for actor IDs (e.g. "ai:claude:a", "actor:codex:1", "Claude Code in xdive").
        let tokens = cleaned.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        if tokens.contains("antigravity") || tokens.contains("agy") { return .antigravity }
        if tokens.contains("claude") || tokens.contains("anthropic") || tokens.contains("sonnet") || tokens.contains("opus") || tokens.contains("haiku") {
            return .anthropic
        }
        if tokens.contains("openai") || tokens.contains("chatgpt") || tokens.contains("codex") || tokens.contains("gpt") {
            return .openai
        }
        if tokens.contains("gemini") || tokens.contains("google") { return .gemini }
        if tokens.contains("opencode") { return .opencode }
        if tokens.contains("hermes") { return .hermes }
        if tokens.contains("cursor") { return .cursor }
        if tokens.contains("windsurf") { return .windsurf }
        if tokens.contains("aider") { return .aider }
        if tokens.contains("goose") { return .goose }
        if tokens.contains("zed") { return .zed }
        if tokens.contains("ollama") { return .ollama }
        if tokens.contains("mlx") { return .mlx }
        if tokens.contains("openrouter") { return .openrouter }
        if tokens.contains("deepseek") { return .deepseek }
        if tokens.contains("groq") { return .groq }
        if tokens.contains("t3") || tokens.contains("t3code") { return .t3Code }
        if tokens.contains("pi") { return .pi }
        if tokens.contains("local") || tokens.contains("lmstudio") || tokens.contains("glimmer") { return .local }
        if tokens.contains("mcp") || tokens.contains("acp") || tokens.contains("custom") || tokens.contains("cline") || tokens.contains("roo") || tokens.contains("mastra") {
            return .custom
        }
        return nil
    }

    /// Infers a provider brand from an explicit provider tag, actor id, or actor display name.
    public static func infer(actorId: String, actorName: String? = nil, explicitProvider: String? = nil) -> ProviderBrand? {
        if let explicit = resolve(explicitProvider) { return explicit }
        if let fromId = resolve(actorId) { return fromId }
        if let fromName = resolve(actorName) { return fromName }
        return nil
    }
}

/// Crisp, authentic geometric SwiftUI vector brand logos for all AI providers and local agent harnesses.
/// Engineered to stay razor-sharp at both `10pt` (`LivingActorAvatar` corner badge) and `20pt+` (Onboarding & Settings).
public struct ProviderLogoView: View {
    public let brand: ProviderBrand
    public let size: CGFloat
    public let monochrome: Bool
    public let foreground: Color?

    @Environment(\.colorScheme) private var colorScheme

    public init(
        provider: String,
        size: CGFloat = 18,
        monochrome: Bool = false,
        foreground: Color? = nil
    ) {
        self.brand = ProviderBrand.resolve(provider) ?? .custom
        self.size = size
        self.monochrome = monochrome
        self.foreground = foreground
    }

    public init(
        brand: ProviderBrand,
        size: CGFloat = 18,
        monochrome: Bool = false,
        foreground: Color? = nil
    ) {
        self.brand = brand
        self.size = size
        self.monochrome = monochrome
        self.foreground = foreground
    }

    private var isDark: Bool { colorScheme == .dark }

    private static func srgb(_ hex: UInt32, opacity: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    private var resolvedSolidColor: Color {
        if let foreground { return foreground }
        if monochrome { return isDark ? Color.white.opacity(0.92) : Self.srgb(0x18181B) }
        switch brand {
        case .openai: return isDark ? Color.white.opacity(0.95) : Self.srgb(0x101214)
        case .anthropic: return Self.srgb(0xD97757)
        case .gemini: return Self.srgb(0x5B8DEF)
        case .antigravity: return Self.srgb(0x5C7CFA)
        case .opencode: return isDark ? Self.srgb(0xF6B73C) : Self.srgb(0xD97706)
        case .pi: return Self.srgb(0xE85D9C)
        case .hermes: return Self.srgb(0x22B8CF)
        case .cursor: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x1E293B)
        case .t3Code: return Self.srgb(0xA855F7)
        case .windsurf: return Self.srgb(0x14B8A6)
        case .aider: return Self.srgb(0x22C55E)
        case .goose: return Self.srgb(0xF97316)
        case .zed: return Self.srgb(0x3B82F6)
        case .ollama: return isDark ? Color.white.opacity(0.92) : Self.srgb(0x1F2937)
        case .mlx: return Self.srgb(0x8B5CF6)
        case .openrouter: return Self.srgb(0x6366F1)
        case .deepseek: return Self.srgb(0x4D6BFE)
        case .groq: return Self.srgb(0xF55036)
        case .local: return isDark ? Self.srgb(0x94A3B8) : Self.srgb(0x475569)
        case .custom: return isDark ? Self.srgb(0xA1A1AA) : Self.srgb(0x52525B)
        }
    }

    private var strokeWeight: CGFloat {
        max(1.05, size * 0.088)
    }

    public var body: some View {
        ZStack {
            markView
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var markView: some View {
        switch brand {
        case .openai:
            OpenAIBloomShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.0, size * 0.082), lineCap: .round, lineJoin: .round)
                )

        case .anthropic:
            ClaudeSparkShape()
                .fill(resolvedSolidColor)

        case .gemini:
            if foreground != nil || monochrome {
                GeminiStarShape()
                    .fill(resolvedSolidColor)
            } else {
                GeminiStarShape()
                    .fill(
                        LinearGradient(
                            colors: [Self.srgb(0x4E86F7), Self.srgb(0x8F6BF9), Self.srgb(0xD9659A)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }

        case .antigravity:
            if foreground != nil || monochrome {
                ZStack {
                    AntigravityWingShape().fill(resolvedSolidColor)
                    AntigravityOrbitShape().stroke(
                        resolvedSolidColor.opacity(0.88),
                        style: StrokeStyle(lineWidth: max(0.9, size * 0.072), lineCap: .round)
                    )
                }
            } else {
                let grad = LinearGradient(
                    colors: [Self.srgb(0x38BDF8), Self.srgb(0x5B7CFA), Self.srgb(0x9B5CF6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                ZStack {
                    AntigravityWingShape().fill(grad)
                    AntigravityOrbitShape().stroke(
                        grad,
                        style: StrokeStyle(lineWidth: max(0.9, size * 0.072), lineCap: .round)
                    )
                }
            }

        case .opencode:
            ZStack {
                OpenCodeFrameShape()
                    .stroke(
                        resolvedSolidColor,
                        style: StrokeStyle(lineWidth: strokeWeight, lineCap: .round, lineJoin: .round)
                    )
                OpenCodeCoreShape()
                    .fill(resolvedSolidColor)
            }

        case .pi:
            PiMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.15, size * 0.105), lineCap: .round, lineJoin: .round)
                )

        case .hermes:
            HermesWingShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.1, size * 0.095), lineCap: .round, lineJoin: .round)
                )

        case .cursor:
            ZStack {
                CursorCubeOuterShape()
                    .stroke(
                        resolvedSolidColor,
                        style: StrokeStyle(lineWidth: max(0.95, size * 0.078), lineCap: .round, lineJoin: .round)
                    )
                CursorCubeTopFacetShape()
                    .fill(resolvedSolidColor.opacity(0.92))
                CursorCubeRightFacetShape()
                    .fill(resolvedSolidColor.opacity(0.38))
            }

        case .t3Code:
            T3CodeMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.15, size * 0.102), lineCap: .round, lineJoin: .round)
                )

        case .windsurf:
            WindsurfWaveShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.15, size * 0.102), lineCap: .round, lineJoin: .round)
                )

        case .aider:
            AiderMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.15, size * 0.102), lineCap: .round, lineJoin: .round)
                )

        case .goose:
            GooseMarkShape()
                .fill(resolvedSolidColor)

        case .zed:
            ZedMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.2, size * 0.105), lineCap: .round, lineJoin: .round)
                )

        case .ollama:
            OllamaMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.0, size * 0.088), lineCap: .round, lineJoin: .round)
                )

        case .mlx:
            MLXMarkShape()
                .fill(resolvedSolidColor)

        case .openrouter:
            OpenRouterMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.1, size * 0.095), lineCap: .round, lineJoin: .round)
                )

        case .deepseek:
            DeepSeekMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.15, size * 0.098), lineCap: .round, lineJoin: .round)
                )

        case .groq:
            GroqMarkShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.25, size * 0.115), lineCap: .round, lineJoin: .round)
                )

        case .local:
            LocalChipShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.0, size * 0.085), lineCap: .round, lineJoin: .round)
                )

        case .custom:
            CustomConstellationShape()
                .stroke(
                    resolvedSolidColor,
                    style: StrokeStyle(lineWidth: max(1.0, size * 0.088), lineCap: .round, lineJoin: .round)
                )
        }
    }
}

/// Crisp circular mini provider badge anchored at `.bottomTrailing` of a `LivingActorAvatar`.
/// Carries a clean high-contrast cutout halo ring so the brand mark pops at 9–12pt.
public struct ProviderCornerBadge: View {
    public let brand: ProviderBrand
    public let badgeSize: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(brand: ProviderBrand, badgeSize: CGFloat) {
        self.brand = brand
        self.badgeSize = badgeSize
    }

    private var isDark: Bool { colorScheme == .dark }

    private static func srgb(_ hex: UInt32, opacity: Double = 1.0) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    public var body: some View {
        let fillSurface = isDark ? Self.srgb(0x17181E) : Self.srgb(0xFFFDF9)
        let cutoutRing = isDark ? Self.srgb(0x0E0F14) : Self.srgb(0xF6F2EA)
        let hairline = isDark ? Color.white.opacity(0.22) : Self.srgb(0x1C1917, opacity: 0.18)
        let logoSize = max(6.2, badgeSize * 0.68)

        ZStack {
            Circle()
                .fill(fillSurface)
            ProviderLogoView(brand: brand, size: logoSize)
        }
        .frame(width: badgeSize, height: badgeSize)
        .overlay(
            Circle()
                .strokeBorder(hairline, lineWidth: 0.5)
        )
        .background(
            Circle()
                .stroke(cutoutRing, lineWidth: max(1.4, badgeSize * 0.22))
        )
        .shadow(color: .black.opacity(isDark ? 0.45 : 0.12), radius: 1.5, y: 0.5)
        .accessibilityHidden(true)
    }
}

// MARK: - Authentic Geometric Brand Shapes

/// OpenAI / ChatGPT: authentic 6-petal interlocking hexagonal blossom knot.
/// Exact closed-form 6-fold geometry: 6 congruent circular outer lobes (`D = 0.258`, `R = 0.156`)
/// meeting cleanly at their outer intersections with straight tangent legs forming the crisp inner hexagon.
private struct OpenAIBloomShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let cx = rect.midX
        let cy = rect.midY
        let d = side * 0.258
        let r = side * 0.156
        let apothem = d * CGFloat(sqrt(3.0) * 0.5) - r
        let hexVertexR = apothem / CGFloat(sqrt(3.0) * 0.5)
        // Exact half-chord angle where adjacent lobe circles intersect: cos(delta) = (d/2)/r
        let delta = acos(min(0.999, max(-0.999, Double(d * 0.5 / r))))

        var path = Path()
        for k in 0..<6 {
            let theta = Double(k) * (Double.pi / 3.0) + (Double.pi / 6.0)
            let ox = cx + d * CGFloat(cos(theta))
            let oy = cy + d * CGFloat(sin(theta))

            // Inner hexagon vertex at angle (theta - pi/3)
            let vAngle = theta - (Double.pi / 3.0)
            let vx = cx + hexVertexR * CGFloat(cos(vAngle))
            let vy = cy + hexVertexR * CGFloat(sin(vAngle))

            // Tangent point on circle O_k at angle (theta + 5*pi/6)
            let startAngle = theta + (5.0 * Double.pi / 6.0)
            let tx = ox + r * CGFloat(cos(startAngle))
            let ty = oy + r * CGFloat(sin(startAngle))

            // Outer intersection with neighboring lobe circle O_{k-1}: angle (theta - 2*pi/3 + delta)
            let endAngle = theta - (2.0 * Double.pi / 3.0) + delta

            path.move(to: CGPoint(x: vx, y: vy))
            path.addLine(to: CGPoint(x: tx, y: ty))
            // In CG/SwiftUI coordinates (Y-down), clockwise: true sweeps decreasing math angle.
            path.addArc(
                center: CGPoint(x: ox, y: oy),
                radius: r,
                startAngle: .radians(startAngle),
                endAngle: .radians(endAngle),
                clockwise: true
            )
        }
        return path
    }
}

/// Anthropic / Claude: authentic 12-ray asymmetric geometric starburst/spark mark.
private struct ClaudeSparkShape: Shape {
    private static let rayLengths: [Double] = [
        0.47, 0.36, 0.45, 0.34, 0.48, 0.35,
        0.46, 0.37, 0.47, 0.33, 0.45, 0.38,
    ]
    private static let angleOffsets: [Double] = [
        0.00, 0.04, -0.02, 0.03, -0.03, 0.02,
        0.01, -0.04, 0.02, -0.02, 0.03, -0.01,
    ]

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let cx = rect.midX
        let cy = rect.midY
        let coreR = side * 0.135
        let baseHalfW = side * 0.042
        let tipHalfW = side * 0.024

        var path = Path()
        path.addEllipse(in: CGRect(x: cx - coreR, y: cy - coreR, width: coreR * 2, height: coreR * 2))

        for i in 0..<12 {
            let angle = (Double(i) / 12.0) * Double.pi * 2.0 - Double.pi * 0.5 + Self.angleOffsets[i]
            let len = side * CGFloat(Self.rayLengths[i])
            let ca = CGFloat(cos(angle))
            let sa = CGFloat(sin(angle))
            let nx = -sa
            let ny = ca

            let bR = coreR * 0.72
            let p1 = CGPoint(x: cx + ca * bR + nx * baseHalfW, y: cy + sa * bR + ny * baseHalfW)
            let p2 = CGPoint(x: cx + ca * len + nx * tipHalfW, y: cy + sa * len + ny * tipHalfW)
            let tip = CGPoint(x: cx + ca * (len + tipHalfW * 0.9), y: cy + sa * (len + tipHalfW * 0.9))
            let p3 = CGPoint(x: cx + ca * len - nx * tipHalfW, y: cy + sa * len - ny * tipHalfW)
            let p4 = CGPoint(x: cx + ca * bR - nx * baseHalfW, y: cy + sa * bR - ny * baseHalfW)

            path.move(to: p1)
            path.addLine(to: p2)
            path.addQuadCurve(to: p3, control: tip)
            path.addLine(to: p4)
            path.closeSubpath()
        }
        return path
    }
}

/// Google Gemini: authentic smooth concave-sided 4-point diamond star.
private struct GeminiStarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        let top = pt(0.50, 0.04)
        let right = pt(0.96, 0.50)
        let bottom = pt(0.50, 0.96)
        let left = pt(0.04, 0.50)
        let center = pt(0.50, 0.50)

        path.move(to: top)
        path.addQuadCurve(to: right, control: center)
        path.addQuadCurve(to: bottom, control: center)
        path.addQuadCurve(to: left, control: center)
        path.addQuadCurve(to: top, control: center)
        path.closeSubpath()
        return path
    }
}

/// Antigravity: sculptural sweeping A-delta ascending wing.
private struct AntigravityWingShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.50, 0.07))
        path.addCurve(to: pt(0.87, 0.87), control1: pt(0.65, 0.28), control2: pt(0.79, 0.58))
        path.addQuadCurve(to: pt(0.70, 0.87), control: pt(0.78, 0.90))
        path.addCurve(to: pt(0.50, 0.42), control1: pt(0.64, 0.68), control2: pt(0.57, 0.52))
        path.addCurve(to: pt(0.30, 0.87), control1: pt(0.43, 0.52), control2: pt(0.36, 0.68))
        path.addQuadCurve(to: pt(0.13, 0.87), control: pt(0.22, 0.90))
        path.addCurve(to: pt(0.50, 0.07), control1: pt(0.21, 0.58), control2: pt(0.35, 0.28))
        path.closeSubpath()
        return path
    }
}

/// Antigravity: tilted orbital arc sweeping cleanly across the delta wing.
private struct AntigravityOrbitShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.08, 0.68))
        path.addCurve(to: pt(0.92, 0.42), control1: pt(0.26, 0.78), control2: pt(0.72, 0.66))
        return path
    }
}

/// OpenCode: crisp geometric terminal brackets framing an inner code diamond.
private struct OpenCodeFrameShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.33, 0.24))
        path.addLine(to: pt(0.11, 0.50))
        path.addLine(to: pt(0.33, 0.76))
        path.move(to: pt(0.67, 0.24))
        path.addLine(to: pt(0.89, 0.50))
        path.addLine(to: pt(0.67, 0.76))
        return path
    }
}

private struct OpenCodeCoreShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.50, 0.34))
        path.addLine(to: pt(0.64, 0.50))
        path.addLine(to: pt(0.50, 0.66))
        path.addLine(to: pt(0.36, 0.50))
        path.closeSubpath()
        return path
    }
}

/// Pi: crisp mathematical π glyph with graceful top crossbar and flared right leg.
private struct PiMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.14, 0.32))
        path.addQuadCurve(to: pt(0.86, 0.26), control: pt(0.46, 0.22))
        path.move(to: pt(0.36, 0.28))
        path.addQuadCurve(to: pt(0.28, 0.82), control: pt(0.35, 0.60))
        path.move(to: pt(0.64, 0.27))
        path.addCurve(to: pt(0.76, 0.80), control1: pt(0.62, 0.62), control2: pt(0.65, 0.83))
        return path
    }
}

/// Hermes: sleek triple-feather aerodynamic speed wing mark.
private struct HermesWingShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.14, 0.44))
        path.addQuadCurve(to: pt(0.88, 0.20), control: pt(0.46, 0.18))
        path.move(to: pt(0.18, 0.62))
        path.addQuadCurve(to: pt(0.80, 0.42), control: pt(0.48, 0.40))
        path.move(to: pt(0.26, 0.78))
        path.addQuadCurve(to: pt(0.68, 0.64), control: pt(0.48, 0.64))
        return path
    }
}

/// Cursor: crisp isometric 3D cube with directional faceted top & right faces.
private struct CursorCubeOuterShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.50, 0.08))
        path.addLine(to: pt(0.87, 0.29))
        path.addLine(to: pt(0.87, 0.71))
        path.addLine(to: pt(0.50, 0.92))
        path.addLine(to: pt(0.13, 0.71))
        path.addLine(to: pt(0.13, 0.29))
        path.closeSubpath()
        path.move(to: pt(0.50, 0.50))
        path.addLine(to: pt(0.50, 0.92))
        return path
    }
}

private struct CursorCubeTopFacetShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.50, 0.08))
        path.addLine(to: pt(0.87, 0.29))
        path.addLine(to: pt(0.50, 0.50))
        path.addLine(to: pt(0.13, 0.29))
        path.closeSubpath()
        return path
    }
}

private struct CursorCubeRightFacetShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.87, 0.29))
        path.addLine(to: pt(0.87, 0.71))
        path.addLine(to: pt(0.50, 0.92))
        path.addLine(to: pt(0.50, 0.50))
        path.closeSubpath()
        return path
    }
}

/// T3 Code: architectural T stem paired with stepped 3 bars.
private struct T3CodeMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        // T
        path.move(to: pt(0.12, 0.24))
        path.addLine(to: pt(0.50, 0.24))
        path.move(to: pt(0.31, 0.24))
        path.addLine(to: pt(0.31, 0.80))
        // 3
        path.move(to: pt(0.58, 0.24))
        path.addLine(to: pt(0.84, 0.24))
        path.addLine(to: pt(0.68, 0.49))
        path.addQuadCurve(to: pt(0.85, 0.65), control: pt(0.86, 0.49))
        path.addQuadCurve(to: pt(0.58, 0.79), control: pt(0.84, 0.82))
        return path
    }
}

/// Windsurf: twin sweeping crest ribbons.
private struct WindsurfWaveShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.12, 0.64))
        path.addCurve(to: pt(0.88, 0.28), control1: pt(0.36, 0.22), control2: pt(0.58, 0.68))
        path.move(to: pt(0.16, 0.82))
        path.addCurve(to: pt(0.84, 0.54), control1: pt(0.38, 0.46), control2: pt(0.60, 0.84))
        return path
    }
}

/// Aider: paired geometric forward chevrons.
private struct AiderMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.20, 0.78))
        path.addLine(to: pt(0.48, 0.22))
        path.addLine(to: pt(0.66, 0.58))
        path.move(to: pt(0.48, 0.78))
        path.addLine(to: pt(0.82, 0.78))
        return path
    }
}

/// Goose: minimalist origami flight silhouette.
private struct GooseMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.10, 0.34))
        path.addLine(to: pt(0.56, 0.42))
        path.addLine(to: pt(0.92, 0.28))
        path.addLine(to: pt(0.62, 0.60))
        path.addLine(to: pt(0.74, 0.84))
        path.addLine(to: pt(0.42, 0.62))
        path.closeSubpath()
        return path
    }
}

/// Zed: crisp diagonal lightning-Z slash.
private struct ZedMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.20, 0.20))
        path.addLine(to: pt(0.80, 0.20))
        path.addLine(to: pt(0.20, 0.80))
        path.addLine(to: pt(0.80, 0.80))
        return path
    }
}

/// Ollama: minimalist geometric llama head outline (twin ears + rounded snout).
private struct OllamaMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        // Left ear -> forehead -> right ear -> rounded cheeks/chin
        path.move(to: pt(0.30, 0.42))
        path.addCurve(to: pt(0.42, 0.36), control1: pt(0.26, 0.12), control2: pt(0.42, 0.12))
        path.addLine(to: pt(0.58, 0.36))
        path.addCurve(to: pt(0.70, 0.42), control1: pt(0.58, 0.12), control2: pt(0.74, 0.12))
        path.addCurve(to: pt(0.50, 0.86), control1: pt(0.82, 0.60), control2: pt(0.72, 0.86))
        path.addCurve(to: pt(0.30, 0.42), control1: pt(0.28, 0.86), control2: pt(0.18, 0.60))
        // Subtle eyes
        let eyeR = side * 0.032
        path.addEllipse(in: CGRect(x: pt(0.40, 0.56).x - eyeR, y: pt(0.40, 0.56).y - eyeR, width: eyeR * 2, height: eyeR * 2))
        path.addEllipse(in: CGRect(x: pt(0.60, 0.56).x - eyeR, y: pt(0.60, 0.56).y - eyeR, width: eyeR * 2, height: eyeR * 2))
        return path
    }
}

/// MLX: Apple-silicon 2x2 tensor tile matrix.
private struct MLXMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        let tile = side * 0.34
        let cr = side * 0.08
        let coords: [(CGFloat, CGFloat)] = [(0.12, 0.12), (0.54, 0.12), (0.12, 0.54), (0.54, 0.54)]

        var path = Path()
        for (x, y) in coords {
            path.addRoundedRect(
                in: CGRect(x: ox + x * side, y: oy + y * side, width: tile, height: tile),
                cornerSize: CGSize(width: cr, height: cr)
            )
        }
        return path
    }
}

/// OpenRouter: 3-way branching geometric router paths.
private struct OpenRouterMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.14, 0.50))
        path.addLine(to: pt(0.86, 0.50))
        path.move(to: pt(0.40, 0.50))
        path.addQuadCurve(to: pt(0.82, 0.22), control: pt(0.56, 0.24))
        path.move(to: pt(0.40, 0.50))
        path.addQuadCurve(to: pt(0.82, 0.78), control: pt(0.56, 0.76))
        return path
    }
}

/// DeepSeek: sleek curved wave/fin arc.
private struct DeepSeekMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.move(to: pt(0.14, 0.66))
        path.addCurve(to: pt(0.86, 0.42), control1: pt(0.24, 0.20), control2: pt(0.72, 0.16))
        path.addQuadCurve(to: pt(0.26, 0.78), control: pt(0.76, 0.80))
        return path
    }
}

/// Groq: bold circular G-speed arc with crisp horizontal bar.
private struct GroqMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let cx = rect.midX
        let cy = rect.midY
        let r = side * 0.34

        var path = Path()
        path.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: .degrees(-28), endAngle: .degrees(320), clockwise: true)
        path.move(to: CGPoint(x: cx + side * 0.04, y: cy))
        path.addLine(to: CGPoint(x: cx + r, y: cy))
        return path
    }
}

/// Local runtime: minimalist silicon chip with pins.
private struct LocalChipShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        var path = Path()
        path.addRoundedRect(
            in: CGRect(x: ox + 0.24 * side, y: oy + 0.24 * side, width: 0.52 * side, height: 0.52 * side),
            cornerSize: CGSize(width: 0.10 * side, height: 0.10 * side)
        )
        for t in [0.38, 0.62] as [CGFloat] {
            path.move(to: pt(t, 0.10)); path.addLine(to: pt(t, 0.22))
            path.move(to: pt(t, 0.78)); path.addLine(to: pt(t, 0.90))
            path.move(to: pt(0.10, t)); path.addLine(to: pt(0.22, t))
            path.move(to: pt(0.78, t)); path.addLine(to: pt(0.90, t))
        }
        return path
    }
}

/// Custom protocol / MCP / ACP: 3-node connected geometric constellation.
private struct CustomConstellationShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side * 0.5
        let oy = rect.midY - side * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * side, y: oy + y * side) }

        let a = pt(0.50, 0.20)
        let b = pt(0.22, 0.72)
        let c = pt(0.78, 0.72)
        let nodeR = side * 0.10

        var path = Path()
        path.move(to: a); path.addLine(to: b); path.addLine(to: c); path.closeSubpath()
        for node in [a, b, c] {
            path.addEllipse(in: CGRect(x: node.x - nodeR, y: node.y - nodeR, width: nodeR * 2, height: nodeR * 2))
        }
        return path
    }
}
