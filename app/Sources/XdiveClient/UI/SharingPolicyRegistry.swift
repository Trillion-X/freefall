import Foundation

/// Open DATA row describing one shareable capability loaded from `sharing-grants-schema.json`
/// and reconciled with canonical `surface-policies.json` (`acl_modes`).
public struct SharingCapabilityDefinition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let shortLabel: String
    public let description: String
    public let defaultEnabled: Bool
    public let requiresApproval: Bool

    enum CodingKeys: String, CodingKey {
        case id, label, description
        case shortLabel = "short_label"
        case defaultEnabled = "default_enabled"
        case requiresApproval = "requires_approval"
    }

    public init(
        id: String,
        label: String,
        shortLabel: String,
        description: String,
        defaultEnabled: Bool,
        requiresApproval: Bool = false
    ) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.description = description
        self.defaultEnabled = defaultEnabled
        self.requiresApproval = requiresApproval
    }
}

/// Open DATA row describing one sharing scope (entire screen, display, app/window, or space layer).
public struct SharingScopeDefinition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let surfaceKind: String
    public let label: String
    public let shortLabel: String
    public let needsTarget: Bool

    enum CodingKeys: String, CodingKey {
        case id, label
        case surfaceKind = "surface_kind"
        case shortLabel = "short_label"
        case needsTarget = "needs_target"
    }

    public init(id: String, surfaceKind: String, label: String, shortLabel: String, needsTarget: Bool) {
        self.id = id
        self.surfaceKind = surfaceKind
        self.label = label
        self.shortLabel = shortLabel
        self.needsTarget = needsTarget
    }
}

/// Canonical `surface-policies.json` ACL mode row (`view`, `draw`, `control`, or custom rows added in DATA).
public struct SurfaceACLPolicyRow: Codable, Equatable, Sendable {
    public let canViewStream: Bool?
    public let canSwitchLocalSurface: Bool?
    public let canSendCursor: Bool?
    public let canDrawOwnLayer: Bool?
    public let canControlHostInput: Bool?
    public let requiresExplicitSessionApproval: Bool?
    public let description: String?

    enum CodingKeys: String, CodingKey {
        case canViewStream = "can_view_stream"
        case canSwitchLocalSurface = "can_switch_local_surface"
        case canSendCursor = "can_send_cursor"
        case canDrawOwnLayer = "can_draw_own_layer"
        case canControlHostInput = "can_control_host_input"
        case requiresExplicitSessionApproval = "requires_explicit_session_approval"
        case description
    }
}

public struct SurfacePoliciesDocument: Codable, Equatable, Sendable {
    public let schemaVersion: String?
    public let defaultTransportWay: String?
    public let surfaceKinds: [String]?
    public let aclModes: [String: SurfaceACLPolicyRow]?

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case defaultTransportWay = "default_transport_way"
        case surfaceKinds = "surface_kinds"
        case aclModes = "acl_modes"
    }
}

/// Open DATA row describing an optional end condition (`until` / `unused_days` from `tools/share-anything`).
public struct SharingEndRuleDefinition: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String
    public let shortLabel: String
    public let ttlSeconds: Int?
    public let unusedDays: Int?

    enum CodingKeys: String, CodingKey {
        case id, label
        case shortLabel = "short_label"
        case ttlSeconds = "ttl_seconds"
        case unusedDays = "unused_days"
    }

    public init(id: String, label: String, shortLabel: String, ttlSeconds: Int? = nil, unusedDays: Int? = nil) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.ttlSeconds = ttlSeconds
        self.unusedDays = unusedDays
    }
}

public struct SharingGrantsSchema: Codable, Equatable, Sendable {
    public let capabilities: [SharingCapabilityDefinition]
    public let scopes: [SharingScopeDefinition]
    public let endRules: [SharingEndRuleDefinition]

    enum CodingKeys: String, CodingKey {
        case capabilities, scopes
        case endRules = "end_rules"
    }

    public init(
        capabilities: [SharingCapabilityDefinition],
        scopes: [SharingScopeDefinition],
        endRules: [SharingEndRuleDefinition] = SharingPolicyRegistry.compiledFallbackEndRules
    ) {
        self.capabilities = capabilities
        self.scopes = scopes
        self.endRules = endRules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        capabilities = try c.decode([SharingCapabilityDefinition].self, forKey: .capabilities)
        scopes = try c.decode([SharingScopeDefinition].self, forKey: .scopes)
        endRules = try c.decodeIfPresent([SharingEndRuleDefinition].self, forKey: .endRules)
            ?? SharingPolicyRegistry.compiledFallbackEndRules
    }
}

/// Runtime DATA loader for `surface-policies.json` and `sharing-grants-schema.json`.
public final class SharingPolicyRegistry: @unchecked Sendable {
    public static let shared = SharingPolicyRegistry()

    public let capabilities: [SharingCapabilityDefinition]
    public let scopes: [SharingScopeDefinition]
    public let endRules: [SharingEndRuleDefinition]
    public let surfacePolicies: SurfacePoliciesDocument?
    public let loadedFromBundle: Bool

    public static let compiledFallbackEndRules: [SharingEndRuleDefinition] = [
        SharingEndRuleDefinition(id: "never", label: "Until stopped", shortLabel: "No end"),
        SharingEndRuleDefinition(id: "1h", label: "After 1 hour", shortLabel: "1 hour", ttlSeconds: 3600),
        SharingEndRuleDefinition(id: "24h", label: "After 24 hours", shortLabel: "24 hours", ttlSeconds: 86400),
        SharingEndRuleDefinition(id: "unused_7d", label: "After 7 days unused", shortLabel: "7d idle", unusedDays: 7),
    ]

    public static let compiledFallbackSchema = SharingGrantsSchema(
        capabilities: [
            SharingCapabilityDefinition(id: "can_view_stream", label: "View screen", shortLabel: "View", description: "Watch the shared surface live.", defaultEnabled: true),
            SharingCapabilityDefinition(id: "can_draw_own_layer", label: "Draw on own layer", shortLabel: "Draw", description: "Draw on their own toggleable layer.", defaultEnabled: true),
            SharingCapabilityDefinition(id: "can_place_items", label: "Place items", shortLabel: "Place items", description: "Pin cards and notes on screen.", defaultEnabled: true),
            SharingCapabilityDefinition(id: "can_send_cursor", label: "See cursors", shortLabel: "Cursors", description: "Show and see live cursors.", defaultEnabled: true),
            SharingCapabilityDefinition(id: "can_control_host_input", label: "Control", shortLabel: "Control", description: "Click and type only after your approval.", defaultEnabled: false, requiresApproval: true),
            SharingCapabilityDefinition(id: "can_use_voice", label: "Voice", shortLabel: "Voice", description: "Talk together while sharing.", defaultEnabled: false),
        ],
        scopes: [
            SharingScopeDefinition(id: "entire_screen", surfaceKind: "display", label: "Entire screen", shortLabel: "Screen", needsTarget: false),
            SharingScopeDefinition(id: "display", surfaceKind: "display", label: "Specific display", shortLabel: "Display", needsTarget: true),
            SharingScopeDefinition(id: "window", surfaceKind: "window", label: "Specific app", shortLabel: "App", needsTarget: true),
            SharingScopeDefinition(id: "layer", surfaceKind: "layer", label: "Specific layer", shortLabel: "Layer", needsTarget: true),
        ]
    )

    public init(bundle: Bundle? = nil) {
        let schemaData = ThemeTokens.loadBundledJSON(named: "sharing-grants-schema", from: bundle)
        let decodedSchema = schemaData.flatMap { try? JSONDecoder().decode(SharingGrantsSchema.self, from: $0) }
        let policiesData = ThemeTokens.loadBundledJSON(named: "surface-policies", from: bundle)
        let decodedPolicies = policiesData.flatMap { try? JSONDecoder().decode(SurfacePoliciesDocument.self, from: $0) }

        let resolvedSchema = decodedSchema ?? Self.compiledFallbackSchema
        self.capabilities = resolvedSchema.capabilities
        self.scopes = resolvedSchema.scopes
        self.endRules = resolvedSchema.endRules
        self.surfacePolicies = decodedPolicies
        self.loadedFromBundle = (decodedSchema != nil && decodedPolicies != nil)
    }

    public init(schema: SharingGrantsSchema, surfacePolicies: SurfacePoliciesDocument? = nil) {
        self.capabilities = schema.capabilities
        self.scopes = schema.scopes
        self.endRules = schema.endRules
        self.surfacePolicies = surfacePolicies
        self.loadedFromBundle = false
    }

    public var defaultCapabilityIDs: Set<String> {
        Set(capabilities.filter(\.defaultEnabled).map(\.id))
    }

    /// Derives the closest canonical `surface-policies.json` `acl_mode` for a granular capability set
    /// so `surface_share` / `surface_join` enforce the exact fail-closed floor on the signaling server.
    public func wireACLMode(for grantedCapabilities: Set<String>) -> String {
        if grantedCapabilities.contains("can_control_host_input") {
            return "control"
        }
        if grantedCapabilities.contains("can_draw_own_layer")
            || grantedCapabilities.contains("can_send_cursor")
            || grantedCapabilities.contains("can_place_items") {
            return "draw"
        }
        return "view"
    }

    /// Maps a backend `acl_mode` row from `surface-policies.json` back into granular capability IDs.
    public func capabilityIDs(forACLMode mode: String) -> Set<String> {
        if let row = surfacePolicies?.aclModes?[mode] {
            var out = Set<String>()
            if row.canViewStream == true { out.insert("can_view_stream") }
            if row.canDrawOwnLayer == true { out.insert("can_draw_own_layer") }
            if row.canSendCursor == true { out.insert("can_send_cursor") }
            if row.canDrawOwnLayer == true { out.insert("can_place_items") }
            if row.canControlHostInput == true { out.insert("can_control_host_input") }
            return out
        }
        switch mode {
        case "control":
            return ["can_view_stream", "can_draw_own_layer", "can_place_items", "can_send_cursor", "can_control_host_input"]
        case "draw":
            return ["can_view_stream", "can_draw_own_layer", "can_place_items", "can_send_cursor"]
        default:
            return ["can_view_stream"]
        }
    }
}
