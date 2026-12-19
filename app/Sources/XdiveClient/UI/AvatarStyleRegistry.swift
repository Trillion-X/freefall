import Foundation
import SwiftUI

/// Canonical rendering family of a style row loaded from `styles.json`
/// (`Trillion-X/tool-registry/tools/show-an-ai-as-a-living-face/read-data/styles.json`)
/// or a user-installed avatar style pack.
public enum AvatarStyleKind: Hashable, Sendable, Equatable {
    case illustratedCharacter
    case globs
    case generated
    case vrm
    case custom(String)

    public init(rawKind: String) {
        let normalized = rawKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "illustrated-character", "illustrated_character", "character", "notion":
            self = .illustratedCharacter
        case "globs":
            self = .globs
        case "generated", "agent-shape", "geometric":
            self = .generated
        case "vrm", "vrm1", "3d-vrm":
            self = .vrm
        default:
            self = .custom(normalized.isEmpty ? "custom" : normalized)
        }
    }

    public var rawValue: String {
        switch self {
        case .illustratedCharacter: return "illustrated-character"
        case .globs: return "globs"
        case .generated: return "generated"
        case .vrm: return "vrm"
        case .custom(let raw): return raw
        }
    }
}

/// Raw JSON row decoded directly from `styles.json`.
public struct AvatarStyleEntry: Codable, Hashable, Identifiable, Sendable, Equatable {
    public struct Source: Codable, Hashable, Sendable, Equatable {
        public let url: String?
        public let page: String?
        public let sha256: String?
        public let bytes: Int?
    }

    public struct Licence: Codable, Hashable, Sendable, Equatable {
        public let name: String?
        public let url: String?
        public let creditLine: String?

        enum CodingKeys: String, CodingKey {
            case name
            case url
            case creditLine = "credit_line"
        }
    }

    public let id: String
    public let name: String
    public let kind: String
    public let table: String?
    public let engine: String?
    public let svgDir: String?
    public let defaultGlob: String?
    public let defaultEmotion: String?
    public let emotions: [String]?
    public let source: Source?
    public let licence: Licence?
    public let subtitle: String?

    public var parsedKind: AvatarStyleKind {
        AvatarStyleKind(rawKind: kind)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case table
        case engine
        case svgDir = "svg_dir"
        case defaultGlob = "default_glob"
        case defaultEmotion = "default_emotion"
        case emotions
        case source
        case licence
        case subtitle
    }

    public init(
        id: String,
        name: String,
        kind: String,
        table: String? = nil,
        engine: String? = nil,
        svgDir: String? = nil,
        defaultGlob: String? = nil,
        defaultEmotion: String? = nil,
        emotions: [String]? = nil,
        source: Source? = nil,
        licence: Licence? = nil,
        subtitle: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.table = table
        self.engine = engine
        self.svgDir = svgDir
        self.defaultGlob = defaultGlob
        self.defaultEmotion = defaultEmotion
        self.emotions = emotions
        self.source = source
        self.licence = licence
        self.subtitle = subtitle
    }
}

/// First-class DATA-driven avatar style definition surfaced in Settings and rendered across `xdive`.
public struct AvatarStyleDefinition: Hashable, Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: AvatarStyleKind
    public let title: String
    public let subtitle: String
    public let creditLine: String?
    public let variantIds: [String]
    public let defaultEmotion: String
    public let isStageStreamed: Bool

    public var preference: AvatarStylePreference {
        AvatarStylePreference(rawValue: id)
    }

    public func matches(_ preference: AvatarStylePreference) -> Bool {
        let target = preference.canonicalId
        return id == target || variantIds.contains(target)
    }

    public init(
        id: String,
        kind: AvatarStyleKind,
        title: String,
        subtitle: String,
        creditLine: String? = nil,
        variantIds: [String] = [],
        defaultEmotion: String = "neutral",
        isStageStreamed: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.creditLine = creditLine
        self.variantIds = variantIds
        self.defaultEmotion = defaultEmotion
        self.isStageStreamed = isStageStreamed
    }
}

/// DATA-driven user avatar style preference backed by `AvatarStyleRegistry` (never a hardcoded 2-case enum).
/// Preserves legacy `"notion"` persistence compatibility by mapping it cleanly to `"illustrated-character"`.
public struct AvatarStylePreference: RawRepresentable, Hashable, Identifiable, Sendable, Equatable, Codable {
    public let rawValue: String

    public var id: String { rawValue }
    public var canonicalId: String { Self.normalize(rawValue) }

    /// Storage key persisted in `UserDefaults`.
    public static let storageKey = "xdive.avatarStyle"

    // Canonical built-in & bundled DATA style IDs
    public static let illustratedCharacter = AvatarStylePreference(rawValue: "illustrated-character")
    /// Legacy alias preserved for existing call sites and saved preferences (`"notion"` -> `"illustrated-character"`).
    public static let notion = illustratedCharacter
    public static let globs = AvatarStylePreference(rawValue: "globs")
    public static let agentShape = AvatarStylePreference(rawValue: "agent-shape")
    public static let vrm = AvatarStylePreference(rawValue: "vrm")

    /// Dynamic list of all registered style preferences loaded from `AvatarStyleRegistry.shared`.
    public static var allCases: [AvatarStylePreference] {
        AvatarStyleRegistry.shared.styles.map(\.preference)
    }

    public init(rawValue: String) {
        self.rawValue = Self.normalize(rawValue)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self.rawValue = Self.normalize(raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty || trimmed == "notion" || trimmed == "illustrated_character" {
            return "illustrated-character"
        }
        return trimmed
    }

    public var definition: AvatarStyleDefinition {
        AvatarStyleRegistry.shared.definition(for: self)
    }

    public var title: String { definition.title }
    public var subtitle: String { definition.subtitle }

    public static func load(
        from defaults: UserDefaults = AvatarStyleStore.defaults,
        registry: AvatarStyleRegistry = .shared
    ) -> AvatarStylePreference {
        guard let raw = defaults.string(forKey: storageKey) else {
            return .illustratedCharacter
        }
        let parsed = AvatarStylePreference(rawValue: raw)
        if let matched = registry.matchingDefinition(for: parsed) {
            return matched.preference
        }
        // Accept custom pack IDs even before a custom pack is reloaded, falling back only if blank.
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .illustratedCharacter : parsed
    }

    public func save(to defaults: UserDefaults = AvatarStyleStore.defaults) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }
}

/// Canonical DATA-driven registry loaded from bundled `Resources/AvatarStyles/styles.json`
/// (synced from `Trillion-X/tool-registry/tools/show-an-ai-as-a-living-face/read-data/styles.json`)
/// plus optional user-installed custom packs in `~/.xdive/avatar-styles/styles.json`.
public final class AvatarStyleRegistry: @unchecked Sendable {
    public static let shared = AvatarStyleRegistry()

    public static let builtInIllustratedCharacter = AvatarStyleDefinition(
        id: "illustrated-character",
        kind: .illustratedCharacter,
        title: "Characters",
        subtitle: "Hand-drawn ink portraits",
        creditLine: "Illustrated Character, original work of Trillion-X",
        variantIds: ["notion", "illustrated-character"],
        defaultEmotion: "neutral",
        isStageStreamed: false
    )

    /// Raw rows decoded from `styles.json` (plus any user-installed pack entries).
    public let rawEntries: [AvatarStyleEntry]

    /// Unified first-class styles surfaced in the single Avatar Styles picker.
    public let styles: [AvatarStyleDefinition]

    /// All VRM model rows decoded from `styles.json` (`seed-san`, `vrm1-constraint-twist`, etc.).
    public let vrmEntries: [AvatarStyleEntry]

    public convenience init(
        bundle: Bundle? = nil,
        userCustomPackURL: URL? = AvatarStyleRegistry.defaultUserCustomPackURL
    ) {
        var loadedEntries: [AvatarStyleEntry] = []
        if let data = Self.loadBundledStylesJSON(from: bundle),
           let decoded = try? JSONDecoder().decode([AvatarStyleEntry].self, from: data) {
            loadedEntries.append(contentsOf: decoded)
        }
        if let customURL = userCustomPackURL,
           FileManager.default.fileExists(atPath: customURL.path),
           let customData = try? Data(contentsOf: customURL),
           let customDecoded = try? JSONDecoder().decode([AvatarStyleEntry].self, from: customData) {
            let existingIds = Set(loadedEntries.map { $0.id.lowercased() })
            for entry in customDecoded where !existingIds.contains(entry.id.lowercased()) {
                loadedEntries.append(entry)
            }
        }
        self.init(entries: loadedEntries)
    }

    public convenience init(jsonData: Data) throws {
        let decoded = try JSONDecoder().decode([AvatarStyleEntry].self, from: jsonData)
        self.init(entries: decoded)
    }

    public init(entries: [AvatarStyleEntry]) {
        self.rawEntries = entries
        self.vrmEntries = entries.filter { $0.parsedKind == .vrm }
        self.styles = Self.buildUnifiedDefinitions(from: entries)
    }

    public static var defaultUserCustomPackURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".xdive/avatar-styles/styles.json")
    }

    public static func loadBundledStylesJSON(from bundle: Bundle? = nil) -> Data? {
        let bundles: [Bundle] = bundle.map { [$0] } ?? ProviderLogoAssets.candidateBundles()
        for resolved in bundles {
            let candidates: [URL?] = [
                resolved.url(forResource: "styles", withExtension: "json", subdirectory: "AvatarStyles"),
                resolved.url(forResource: "styles", withExtension: "json"),
            ]
            for url in candidates.compactMap({ $0 }) {
                if let data = try? Data(contentsOf: url) {
                    return data
                }
            }
        }
        return nil
    }

    /// Resolves a matching style definition, or nil if unknown.
    public func matchingDefinition(for preference: AvatarStylePreference) -> AvatarStyleDefinition? {
        if let direct = styles.first(where: { $0.matches(preference) }) {
            return direct
        }
        return nil
    }

    /// Resolves a style definition, falling back cleanly to `illustrated-character` if unrecognized.
    public func definition(for preference: AvatarStylePreference) -> AvatarStyleDefinition {
        matchingDefinition(for: preference) ?? styles.first ?? Self.builtInIllustratedCharacter
    }

    /// Builds ONE unified, ordered, zero-splintering list of styles from `styles.json`:
    /// 1. Built-in `illustrated-character` (Characters) unless already supplied in `styles.json`
    /// 2. `globs` (Globs)
    /// 3. `agent-shape` (Geometric)
    /// 4. `vrm` (3D VRM — grouping `seed-san`, `vrm1-constraint-twist`, and any added VRM rows)
    /// 5. Any additional custom style rows present in `styles.json` or user packs — automatically!
    private static func buildUnifiedDefinitions(from entries: [AvatarStyleEntry]) -> [AvatarStyleDefinition] {
        var result: [AvatarStyleDefinition] = []
        var seenIds = Set<String>()

        func appendIfNew(_ def: AvatarStyleDefinition) {
            guard !seenIds.contains(def.id) else { return }
            seenIds.insert(def.id)
            result.append(def)
        }

        // 1. Characters (illustrated-character)
        if let explicitChar = entries.first(where: { $0.parsedKind == .illustratedCharacter }) {
            appendIfNew(AvatarStyleDefinition(
                id: "illustrated-character",
                kind: .illustratedCharacter,
                title: explicitChar.name.isEmpty ? "Characters" : explicitChar.name,
                subtitle: explicitChar.subtitle ?? "Hand-drawn ink portraits",
                creditLine: explicitChar.licence?.creditLine,
                variantIds: Array(Set(["illustrated-character", "notion", explicitChar.id.lowercased()])),
                defaultEmotion: explicitChar.defaultEmotion ?? "neutral",
                isStageStreamed: false
            ))
        } else {
            appendIfNew(builtInIllustratedCharacter)
        }

        // 2. Globs (from styles.json)
        if let globs = entries.first(where: { $0.parsedKind == .globs }) {
            appendIfNew(AvatarStyleDefinition(
                id: globs.id.lowercased(),
                kind: .globs,
                title: globs.name.isEmpty ? "Globs" : globs.name,
                subtitle: globs.subtitle ?? "Expressive soft blobs",
                creditLine: globs.licence?.creditLine,
                variantIds: [globs.id.lowercased()],
                defaultEmotion: globs.defaultEmotion ?? "neutral",
                isStageStreamed: false
            ))
        }

        // 3. Geometric Shapes (`agent-shape` from styles.json)
        if let generated = entries.first(where: { $0.parsedKind == .generated }) {
            appendIfNew(AvatarStyleDefinition(
                id: generated.id.lowercased(),
                kind: .generated,
                title: "Geometric",
                subtitle: generated.subtitle ?? "Procedural living shapes",
                creditLine: generated.licence?.creditLine,
                variantIds: [generated.id.lowercased(), "generated", "geometric"],
                defaultEmotion: generated.defaultEmotion ?? "relaxed",
                isStageStreamed: false
            ))
        }

        // 4. 3D VRM (`seed-san`, `vrm1-constraint-twist`, plus any additional VRM rows in styles.json)
        let vrmRows = entries.filter { $0.parsedKind == .vrm }
        if !vrmRows.isEmpty {
            let vrmIds = vrmRows.map { $0.id.lowercased() }
            let previewNames = vrmRows.prefix(2).map(\.name).joined(separator: " & ")
            let subtitleText = vrmRows.count == 1
                ? "\(vrmRows[0].name) · 3D stage"
                : "3D humanoid stage (\(vrmRows.count))"
            appendIfNew(AvatarStyleDefinition(
                id: "vrm",
                kind: .vrm,
                title: "3D VRM",
                subtitle: subtitleText,
                creditLine: vrmRows.compactMap { $0.licence?.creditLine }.joined(separator: " · ").isEmpty
                    ? previewNames
                    : vrmRows.compactMap { $0.licence?.creditLine }.joined(separator: " · "),
                variantIds: ["vrm"] + vrmIds,
                defaultEmotion: vrmRows.first?.defaultEmotion ?? "relaxed",
                isStageStreamed: true
            ))
        }

        // 5. Extensible custom rows: any additional non-grouped entry in styles.json appears automatically!
        for entry in entries {
            let normalizedId = entry.id.lowercased()
            let parsedKind = entry.parsedKind
            if parsedKind == .illustratedCharacter || parsedKind == .globs || parsedKind == .generated || parsedKind == .vrm {
                // Already represented above unless a second non-VRM generated/custom row exists with a distinct ID
                if parsedKind == .vrm || seenIds.contains(normalizedId) {
                    continue
                }
            }
            let displaySubtitle = entry.subtitle
                ?? entry.licence?.creditLine
                ?? "Custom \(entry.kind) style"
            appendIfNew(AvatarStyleDefinition(
                id: normalizedId,
                kind: parsedKind,
                title: entry.name.isEmpty ? normalizedId.capitalized : entry.name,
                subtitle: displaySubtitle,
                creditLine: entry.licence?.creditLine,
                variantIds: [normalizedId],
                defaultEmotion: entry.defaultEmotion ?? "neutral",
                isStageStreamed: false
            ))
        }

        return result
    }
}

/// Reactive preference store so switching avatar styles in Settings updates every live
/// `LivingActorAvatar` and `ActorIdentityStack` instantaneously across the entire app.
public final class AvatarStyleStore: ObservableObject {
    public static let shared = AvatarStyleStore(defaults: .standard, registry: .shared)

    private var instanceDefaults: UserDefaults
    public let registry: AvatarStyleRegistry
    public static var defaults: UserDefaults { shared.instanceDefaults }

    @Published public var style: AvatarStylePreference {
        didSet {
            guard style != oldValue else { return }
            style.save(to: instanceDefaults)
        }
    }

    @Published public private(set) var availableStyles: [AvatarStyleDefinition]

    public init(defaults: UserDefaults = .standard, registry: AvatarStyleRegistry = .shared) {
        self.instanceDefaults = defaults
        self.registry = registry
        self.availableStyles = registry.styles
        self.style = AvatarStylePreference.load(from: defaults, registry: registry)
    }

    /// Redirects persistence of the shared store to an isolated `UserDefaults` suite (used by `--shot`).
    public static func setDefaults(_ store: UserDefaults) {
        shared.instanceDefaults = store
        shared.reloadFromDefaults()
    }

    public func reloadFromDefaults() {
        let loaded = AvatarStylePreference.load(from: instanceDefaults, registry: registry)
        if style != loaded {
            style = loaded
        }
    }
}
