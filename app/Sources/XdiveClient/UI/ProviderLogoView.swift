import AppKit
import SwiftUI

/// Canonical provider & harness brand resolver backed by bundled official brand assets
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

    /// Official bundled PNG resource stem for this brand, or `nil` for unknown/custom user-typed providers.
    public var assetName: String? {
        assetName(isDark: true)
    }

    /// Official bundled PNG resource stem for the given color scheme.
    public func assetName(isDark: Bool) -> String? {
        switch self {
        case .openai: return "openai"
        case .anthropic: return "anthropic"
        case .gemini: return "gemini"
        case .antigravity: return "antigravity"
        case .opencode: return "opencode"
        case .pi: return "pi"
        case .hermes: return isDark ? "hermes-dark" : "hermes-light"
        case .cursor: return "cursor"
        case .t3Code: return "t3-code"
        case .windsurf: return "windsurf"
        case .aider: return "aider"
        case .goose: return "goose"
        case .zed: return "zed"
        case .ollama: return "ollama"
        case .mlx: return "mlx"
        case .openrouter: return "openrouter"
        case .deepseek: return "deepseek"
        case .groq: return "groq"
        case .local: return "local"
        case .custom: return nil
        }
    }

    /// Monochrome vector marks rendered as tinted templates so they stay crisp on both dark and light surfaces.
    public var usesTemplateTinting: Bool {
        switch self {
        case .openai, .opencode, .pi, .cursor, .windsurf, .goose, .zed, .ollama, .mlx, .openrouter, .groq, .local:
            return true
        case .anthropic, .gemini, .antigravity, .hermes, .t3Code, .aider, .deepseek, .custom:
            return false
        }
    }

    /// Full-bleed rounded-square app icons that must retain original colors even on tinted/selected tiles.
    public var preservesOriginalIconColors: Bool {
        switch self {
        case .t3Code, .aider: return true
        default: return false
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

/// Thread-safe loader for official bundled provider logo assets across `swift test`,
/// `swift run`, and packaged `xdive.app` bundles.
public enum ProviderLogoAssets {
    private static let bundleName = "xdive_XdiveClient.bundle"
    private static let lock = NSLock()
    private static nonisolated(unsafe) var cache: [String: NSImage] = [:]

    private final class BundleToken {}

    /// Candidate resource bundles searched in priority order:
    /// 1. `xdive.app/Contents/Resources/xdive_XdiveClient.bundle`
    /// 2. Sibling `xdive_XdiveClient.bundle` next to executable / test bundle
    /// 3. SwiftPM `Bundle.module`
    /// 4. `Bundle.main` fallback
    static func candidateBundles() -> [Bundle] {
        var urls: [URL] = []
        if let res = Bundle.main.resourceURL {
            urls.append(res.appendingPathComponent(bundleName))
        }
        urls.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))
        let classBundle = Bundle(for: BundleToken.self)
        if let res = classBundle.resourceURL {
            urls.append(res.appendingPathComponent(bundleName))
        }
        urls.append(classBundle.bundleURL.deletingLastPathComponent().appendingPathComponent(bundleName))

        var out: [Bundle] = []
        var seen = Set<String>()
        for url in urls {
            let path = url.standardizedFileURL.path
            if seen.insert(path).inserted, let bundle = Bundle(url: url) {
                out.append(bundle)
            }
        }
        #if DEBUG
        let modulePath = Bundle.module.bundleURL.standardizedFileURL.path
        if seen.insert(modulePath).inserted {
            out.append(Bundle.module)
        }
        #endif
        let mainPath = Bundle.main.bundleURL.standardizedFileURL.path
        if seen.insert(mainPath).inserted {
            out.append(Bundle.main)
        }
        return out
    }

    /// Resolves the URL of a bundled logo PNG by stem name.
    public static func url(forAsset named: String) -> URL? {
        for bundle in candidateBundles() {
            if let url = bundle.url(forResource: named, withExtension: "png", subdirectory: "ProviderLogos") {
                return url
            }
            if let url = bundle.url(forResource: named, withExtension: "png") {
                return url
            }
        }
        return nil
    }

    /// Loads and caches the real bundled `NSImage` for a `ProviderBrand`.
    public static func image(for brand: ProviderBrand, isDark: Bool = true) -> NSImage? {
        guard let name = brand.assetName(isDark: isDark) else { return nil }
        return image(named: name)
    }

    /// Loads and caches a bundled logo `NSImage` by resource stem name.
    public static func image(named: String) -> NSImage? {
        lock.lock()
        if let hit = cache[named] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        guard let url = url(forAsset: named), let img = NSImage(contentsOf: url) else {
            return nil
        }

        lock.lock()
        cache[named] = img
        lock.unlock()
        return img
    }
}

/// Renders official bundled brand logos for all AI providers and local agent harnesses.
/// Uses real transparent PNG brand assets at 128×128 (razor-sharp at 10pt badges and 20pt+ rows),
/// with clean monochrome template tinting for single-color marks and a minimal fallback only for `.custom`.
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

    private var resolvedTintColor: Color {
        if let foreground { return foreground }
        if monochrome { return isDark ? Color.white.opacity(0.92) : Self.srgb(0x18181B) }
        switch brand {
        case .openai: return isDark ? Color.white.opacity(0.96) : Self.srgb(0x101214)
        case .anthropic: return Self.srgb(0xD97757)
        case .gemini: return Self.srgb(0x5B8DEF)
        case .antigravity: return Self.srgb(0x5C7CFA)
        case .opencode: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .pi: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .hermes: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .cursor: return isDark ? Color.white.opacity(0.96) : Self.srgb(0x18181B)
        case .t3Code: return Self.srgb(0xA855F7)
        case .windsurf: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .aider: return Self.srgb(0x22C55E)
        case .goose: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .zed: return isDark ? Self.srgb(0x4B8BFF) : Self.srgb(0x084CCF)
        case .ollama: return isDark ? Color.white.opacity(0.96) : Self.srgb(0x18181B)
        case .mlx: return isDark ? Color.white.opacity(0.96) : Self.srgb(0x18181B)
        case .openrouter: return isDark ? Color.white.opacity(0.94) : Self.srgb(0x18181B)
        case .deepseek: return Self.srgb(0x4D6BFE)
        case .groq: return Self.srgb(0xF55036)
        case .local: return isDark ? Color.white.opacity(0.90) : Self.srgb(0x18181B)
        case .custom: return isDark ? Self.srgb(0xA1A1AA) : Self.srgb(0x52525B)
        }
    }

    public var body: some View {
        ZStack {
            if let nsImage = ProviderLogoAssets.image(for: brand, isDark: isDark) {
                let renderAsTemplate = !brand.preservesOriginalIconColors
                    && (brand.usesTemplateTinting || monochrome || foreground != nil)
                if renderAsTemplate {
                    Image(nsImage: nsImage)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(resolvedTintColor)
                } else {
                    Image(nsImage: nsImage)
                        .renderingMode(.original)
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .aspectRatio(contentMode: .fit)
                }
            } else {
                // Clean minimal fallback strictly for unknown user-typed custom providers.
                Image(systemName: "puzzlepiece.extension.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(size * 0.12)
                    .foregroundStyle(resolvedTintColor)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
