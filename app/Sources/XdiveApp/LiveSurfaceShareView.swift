import AppKit
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Universal Actor Access Rule (Aligned with `tools/share-anything` + `surface-policies.json`)

/// Who a custom access rule applies to: any individual (person or AI), any group/team, or anyone.
enum ShareAudienceKind: String, CaseIterable, Equatable, Sendable {
    case actor = "actor"
    case group = "group"
    case anyone = "anyone"

    var label: String {
        switch self {
        case .actor: return "Person or AI"
        case .group: return "Group"
        case .anyone: return "Anyone"
        }
    }
}

/// One custom access rule: every actor (person, AI, group, script) uses the exact same record shape.
/// `principal` identifies who; `scopeID`/`scopeTarget` name what they see; `capabilities` is an open
/// DATA set loaded from `sharing-grants-schema.json`; `endRuleID`/`customEndRule` map to `share-anything`'s optional end rule.
struct ActorShareGrant: Identifiable, Equatable, Sendable {
    var id: String { principal }
    var principal: String
    var displayName: String
    var audienceKind: ShareAudienceKind = .actor
    var provider: String?
    var scopeID: String
    var scopeTarget: String?
    var capabilities: Set<String>
    var endRuleID: String
    var customEndRule: String? = nil
    var joinURL: String?
}

// MARK: - Live Controller (V80-22 Shared Surfaces + `tools/share-anything` Universal Access Model)

@MainActor
final class LiveSurfaceShareController: ObservableObject {
    typealias Transport = (_ payload: [String: Any]) async throws -> [String: Any]
    typealias URLOpener = (_ url: URL) -> Bool

    static let customScopeID = "custom"
    static let customEndRuleID = "custom"

    let policyRegistry: SharingPolicyRegistry

    @Published var isSharing: Bool = false
    @Published var isBusy: Bool = false
    @Published var isOffline: Bool = false
    @Published var roomID: String?
    @Published var hostURL: String?
    @Published var shareLink: String?
    /// Default permissions for everyone with a link: open set of capability IDs loaded from `sharing-grants-schema.json`.
    @Published var masterCapabilities: Set<String>
    /// What you share (`entire_screen`, `display`, `window`, `layer`, or `custom`).
    @Published var selectedScopeID: String
    /// Contextual target when sharing a specific display, app, layer, or custom combination.
    @Published var selectedScopeTarget: String = ""
    /// When it ends (`never`, `1h`, `24h`, `idle_7d`, or `custom`).
    @Published var selectedEndRuleID: String
    /// Free-form custom end rule (e.g. "30 minutes", "Tomorrow 5pm", "15m idle").
    @Published var customEndRuleText: String = ""
    /// Custom per-person, per-group, or everyone rules.
    @Published var actorGrants: [ActorShareGrant] = []
    @Published var isAddingActor: Bool = false
    @Published var draftAudienceKind: ShareAudienceKind = .actor
    @Published var draftActorName: String = ""
    @Published var draftActorScopeID: String = "entire_screen"
    @Published var draftActorScopeTarget: String = ""
    @Published var draftActorEndRuleID: String = "never"
    @Published var draftActorCustomEndRule: String = ""
    @Published var copiedTargetID: String?
    @Published var joinLinkDraft: String = ""
    @Published var statusNote: String?
    @Published var joinError: String?

    private weak var appState: AppState?
    private let customTransport: Transport?
    private let openURL: URLOpener

    init(
        appState: AppState? = nil,
        policyRegistry: SharingPolicyRegistry = .shared,
        transport: Transport? = nil,
        openURL: @escaping URLOpener = { NSWorkspace.shared.open($0) }
    ) {
        self.appState = appState
        self.policyRegistry = policyRegistry
        self.customTransport = transport
        self.openURL = openURL
        self.masterCapabilities = policyRegistry.defaultCapabilityIDs
        self.selectedScopeID = policyRegistry.scopes.first?.id ?? "entire_screen"
        self.selectedEndRuleID = policyRegistry.endRules.first?.id ?? "never"
    }

    var availableCapabilities: [SharingCapabilityDefinition] {
        policyRegistry.capabilities
    }

    var availableScopes: [SharingScopeDefinition] {
        var list = policyRegistry.scopes
        if !list.contains(where: { $0.id == Self.customScopeID }) {
            list.append(SharingScopeDefinition(
                id: Self.customScopeID,
                surfaceKind: "custom",
                label: "Custom target",
                shortLabel: "Custom…",
                needsTarget: true
            ))
        }
        return list
    }

    var availableEndRules: [SharingEndRuleDefinition] {
        var list = policyRegistry.endRules
        if !list.contains(where: { $0.id == Self.customEndRuleID }) {
            list.append(SharingEndRuleDefinition(
                id: Self.customEndRuleID,
                label: "Custom end rule",
                shortLabel: "Custom…"
            ))
        }
        return list
    }

    var activeScopeDefinition: SharingScopeDefinition {
        availableScopes.first(where: { $0.id == selectedScopeID })
            ?? availableScopes.first
            ?? SharingScopeDefinition(id: "entire_screen", surfaceKind: "display", label: "Entire screen", shortLabel: "Screen", needsTarget: false)
    }

    var activeEndRuleDefinition: SharingEndRuleDefinition {
        availableEndRules.first(where: { $0.id == selectedEndRuleID })
            ?? availableEndRules.first
            ?? SharingEndRuleDefinition(id: "never", label: "Never", shortLabel: "Never")
    }

    var defaultACLMode: String {
        policyRegistry.wireACLMode(for: masterCapabilities)
    }

    var availableDisplayNames: [String] {
        let names = NSScreen.screens.map(\.localizedName).filter { !$0.isEmpty }
        return names.isEmpty ? ["Main Display"] : names
    }

    var availableLayerTargets: [(id: String, title: String)] {
        let layers = appState?.spaceLayers.layers ?? []
        return layers.map { ($0.id, $0.title) }
    }

    func scopeTargetLabel(scopeID: String, target: String?) -> String {
        if scopeID == Self.customScopeID {
            let trimmed = target?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "Custom" : trimmed
        }
        let scope = availableScopes.first(where: { $0.id == scopeID })
        let base = scope?.shortLabel ?? "Screen"
        guard let target, !target.isEmpty, scope?.needsTarget == true else {
            return scope?.label ?? "Entire screen"
        }
        if scopeID == "layer", let match = availableLayerTargets.first(where: { $0.id == target }) {
            return "\(base): \(match.title)"
        }
        return "\(base): \(target)"
    }

    func endRuleLabel(for endRuleID: String, customText: String? = nil) -> String {
        if endRuleID == Self.customEndRuleID {
            let trimmed = (customText ?? customEndRuleText).trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Custom" : trimmed
        }
        if endRuleID == "never" { return "Never" }
        return availableEndRules.first(where: { $0.id == endRuleID })?.shortLabel ?? "Never"
    }

    private var hostActorID: String {
        let name = appState?.activeProfileName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let slug = name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "host" : slug
    }

    private func send(_ payload: [String: Any]) async throws -> [String: Any] {
        if let customTransport {
            return try await customTransport(payload)
        }
        guard let appState else {
            throw NSError(domain: "xdive.share", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not connected"])
        }
        return try await appState.controlSocketSend(appState.controlSocketPath, payload, 8.0)
    }

    // MARK: - Default & Custom Access Mutations

    func toggleMasterCapability(_ capabilityID: String) {
        if masterCapabilities.contains(capabilityID) {
            masterCapabilities.remove(capabilityID)
        } else {
            masterCapabilities.insert(capabilityID)
        }
    }

    func toggleActorCapability(_ capabilityID: String, for principal: String) async {
        guard let idx = actorGrants.firstIndex(where: { $0.principal == principal }) else { return }
        if actorGrants[idx].capabilities.contains(capabilityID) {
            actorGrants[idx].capabilities.remove(capabilityID)
        } else {
            actorGrants[idx].capabilities.insert(capabilityID)
        }
        let updated = actorGrants[idx]
        await syncRuleToBackend(updated)
    }

    @discardableResult
    func addActorGrant(
        name rawName: String,
        audienceKind: ShareAudienceKind = .actor,
        scopeID: String? = nil,
        scopeTarget: String? = nil,
        endRuleID: String? = nil,
        customEndRule: String? = nil,
        capabilities: Set<String>? = nil
    ) async -> ActorShareGrant? {
        let cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let display: String
        if audienceKind == .anyone {
            display = cleaned.isEmpty ? "Anyone" : cleaned
        } else {
            guard !cleaned.isEmpty else { return nil }
            display = cleaned
        }
        let slug = display
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let prefix = audienceKind == .group ? "group" : (audienceKind == .anyone ? "anyone" : "actor")
        let principal = "\(prefix):\(slug.isEmpty ? UUID().uuidString.prefix(6).lowercased() : slug)"
        let resolvedScope = scopeID ?? selectedScopeID
        let resolvedTarget = (scopeTarget?.isEmpty == false) ? scopeTarget : (selectedScopeTarget.isEmpty ? nil : selectedScopeTarget)
        let resolvedEndRule = endRuleID ?? selectedEndRuleID
        let resolvedCustomEnd = (customEndRule?.isEmpty == false) ? customEndRule : (resolvedEndRule == Self.customEndRuleID ? customEndRuleText : nil)
        let resolvedCaps = capabilities ?? masterCapabilities

        var rule = ActorShareGrant(
            principal: principal,
            displayName: display,
            audienceKind: audienceKind,
            provider: nil,
            scopeID: resolvedScope,
            scopeTarget: resolvedTarget,
            capabilities: resolvedCaps,
            endRuleID: resolvedEndRule,
            customEndRule: resolvedCustomEnd,
            joinURL: nil
        )

        if isSharing {
            if let syncedURL = await syncRuleToBackend(rule) {
                rule.joinURL = syncedURL
            }
        }

        actorGrants.removeAll { $0.principal == rule.principal }
        actorGrants.append(rule)
        draftActorName = ""
        draftActorScopeTarget = ""
        draftActorCustomEndRule = ""
        isAddingActor = false
        statusNote = "Added access for \(display)."
        return rule
    }

    /// Instant revocation (`tools/share-anything` `op: "stop"` + `space_layer_revoke`).
    func stopActorGrant(_ principal: String) async {
        let removedName = actorGrants.first(where: { $0.principal == principal })?.displayName
        actorGrants.removeAll { $0.principal == principal }
        let spaceID = appState?.spaceLayers.spaceID ?? "space:workspace"
        _ = try? await send([
            "op": "space_layer_revoke",
            "space_id": spaceID,
            "actor_id": principal,
        ])
        if let removedName {
            statusNote = "Stopped access for \(removedName)."
        }
    }

    @discardableResult
    private func syncRuleToBackend(_ rule: ActorShareGrant) async -> String? {
        let aclMode = policyRegistry.wireACLMode(for: rule.capabilities)
        let spaceID = appState?.spaceLayers.spaceID ?? "space:workspace"
        let layerRole = (aclMode == "view") ? "read-only" : "member"
        let endRule = availableEndRules.first(where: { $0.id == rule.endRuleID })

        var layerPayload: [String: Any] = [
            "op": "space_layer_grant",
            "space_id": spaceID,
            "actor_id": rule.principal,
            "role": layerRole,
            "actor_kind": rule.audienceKind.rawValue,
            "held_access": Array(rule.capabilities).sorted(),
        ]
        if let ttl = endRule?.ttlSeconds {
            layerPayload["expires_at"] = Date().timeIntervalSince1970 + Double(ttl)
        } else if let customEnd = rule.customEndRule, !customEnd.isEmpty {
            layerPayload["custom_end_rule"] = customEnd
        }
        _ = try? await send(layerPayload)

        guard isSharing else { return rule.joinURL }
        var joinPayload: [String: Any] = [
            "op": "surface_join",
            "actor_id": rule.principal,
            "actor_kind": rule.audienceKind.rawValue,
            "acl_mode": aclMode,
        ]
        if let target = rule.scopeTarget, !target.isEmpty {
            joinPayload["allowed_surfaces"] = [target]
        }
        if let ttl = endRule?.ttlSeconds {
            joinPayload["ttl_seconds"] = ttl
        } else if let customEnd = rule.customEndRule, !customEnd.isEmpty {
            joinPayload["custom_end_rule"] = customEnd
        }
        guard let reply = try? await send(joinPayload),
              let url = reply["join_url"] as? String, !url.isEmpty else {
            return rule.joinURL
        }
        if let idx = actorGrants.firstIndex(where: { $0.principal == rule.principal }) {
            actorGrants[idx].joinURL = url
        }
        return url
    }

    // MARK: - Room Lifecycle RPCs (`surface_list`, `surface_share`, `surface_stop`)

    func refresh() async {
        do {
            let reply = try await send(["op": "surface_list"])
            isOffline = false
            applyListState(reply)
        } catch {
            isOffline = true
        }
    }

    @discardableResult
    func startSharing() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        statusNote = nil
        defer { isBusy = false }

        let aclMode = defaultACLMode
        let surfaceSpec = Self.surfaceSpec(
            scope: activeScopeDefinition,
            target: selectedScopeTarget.isEmpty ? nil : selectedScopeTarget,
            aclMode: aclMode
        )
        var payload: [String: Any] = [
            "op": "surface_share",
            "host_actor": hostActorID,
            "peer_actor": "link",
            "peer_acl": aclMode,
            "surfaces": [surfaceSpec],
        ]
        if selectedEndRuleID == Self.customEndRuleID,
           !customEndRuleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["custom_end_rule"] = customEndRuleText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        do {
            let reply = try await send(payload)
            isOffline = false
            applyShareReply(reply)
            for rule in actorGrants {
                _ = await syncRuleToBackend(rule)
            }
            if isSharing {
                statusNote = "Sharing active."
            }
            return isSharing
        } catch {
            isOffline = true
            statusNote = "Could not start sharing. Make sure xdive is connected."
            return false
        }
    }

    @discardableResult
    func stopSharing() async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }

        do {
            _ = try await send(["op": "surface_stop"])
            isSharing = false
            roomID = nil
            hostURL = nil
            shareLink = nil
            for idx in actorGrants.indices {
                actorGrants[idx].joinURL = nil
            }
            copiedTargetID = nil
            statusNote = "Sharing stopped."
            return true
        } catch {
            statusNote = "Could not stop sharing."
            return false
        }
    }

    func copyLink(_ link: String?, targetID: String = "default") {
        guard let link, !link.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(link, forType: .string)
        copiedTargetID = targetID
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1800))
            if copiedTargetID == targetID {
                copiedTargetID = nil
            }
        }
    }

    @discardableResult
    func joinSharedScreen() -> Bool {
        let trimmed = joinLinkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            joinError = "Paste a share link first."
            return false
        }
        guard let url = Self.validatedShareURL(from: trimmed) else {
            joinError = "That doesn't look like a valid share link."
            return false
        }
        joinError = nil
        let opened = openURL(url)
        if opened {
            statusNote = "Opened shared screen in your browser."
        } else {
            joinError = "Could not open that link."
        }
        return opened
    }

    static func validatedShareURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    private func applyShareReply(_ reply: [String: Any]) {
        roomID = reply["room_id"] as? String
        hostURL = reply["host_url"] as? String
        let rawInvites = reply["invites"] as? [String: Any] ?? [:]
        if let linkEntry = rawInvites["link"] as? [String: Any],
           let url = linkEntry["join_url"] as? String {
            shareLink = url
        } else if let first = rawInvites.values.compactMap({ ($0 as? [String: Any])?["join_url"] as? String }).first {
            shareLink = first
        } else {
            shareLink = hostURL
        }
        isSharing = (roomID != nil && !(roomID?.isEmpty ?? true))
    }

    private func applyListState(_ reply: [String: Any]) {
        let active = (reply["active"] as? Bool) ?? false
        isSharing = active
        if active {
            roomID = reply["room_id"] as? String
            hostURL = reply["host_url"] as? String
            let rawInvites = reply["invites"] as? [String: Any] ?? [:]
            if let linkEntry = rawInvites["link"] as? [String: Any],
               let url = linkEntry["join_url"] as? String {
                shareLink = url
            } else if let first = rawInvites.values.compactMap({ ($0 as? [String: Any])?["join_url"] as? String }).first {
                shareLink = first
            } else {
                shareLink = hostURL
            }
            for (principal, raw) in rawInvites where principal != "link" {
                guard let entry = raw as? [String: Any],
                      let url = entry["join_url"] as? String else { continue }
                let acl = (entry["acl_mode"] as? String) ?? "draw"
                if let idx = actorGrants.firstIndex(where: { $0.principal == principal }) {
                    actorGrants[idx].joinURL = url
                } else {
                    let cleanName = principal.split(separator: ":").last.map(String.init)?.capitalized ?? principal
                    actorGrants.append(ActorShareGrant(
                        principal: principal,
                        displayName: cleanName.isEmpty ? principal : cleanName,
                        provider: nil,
                        scopeID: selectedScopeID,
                        scopeTarget: selectedScopeTarget.isEmpty ? nil : selectedScopeTarget,
                        capabilities: policyRegistry.capabilityIDs(forACLMode: acl),
                        endRuleID: selectedEndRuleID,
                        joinURL: url
                    ))
                }
            }
        } else {
            roomID = nil
            hostURL = nil
            shareLink = nil
        }
    }

    private static func surfaceSpec(
        scope: SharingScopeDefinition,
        target: String?,
        aclMode: String
    ) -> [String: Any] {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let scale = screen?.backingScaleFactor ?? 2.0
        let widthPt = Int(frame.width.rounded())
        let heightPt = Int(frame.height.rounded())
        let title = target ?? screen?.localizedName ?? "Main Display"
        let surfaceID = target.map { "surf-\($0.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression))" } ?? "surf-main-display"
        return [
            "surface_id": surfaceID,
            "kind": scope.surfaceKind,
            "title": title,
            "width": widthPt,
            "height": heightPt,
            "acl_mode": aclMode,
            "bounds": [
                "origin_x": Int(frame.origin.x.rounded()),
                "origin_y": Int(frame.origin.y.rounded()),
                "width_pt": widthPt,
                "height_pt": heightPt,
                "backing_scale": scale,
                "stream_w": widthPt,
                "stream_h": heightPt,
            ],
        ]
    }

    static func previewSample(active: Bool = true) -> LiveSurfaceShareController {
        let ctrl = LiveSurfaceShareController()
        ctrl.isSharing = active
        ctrl.selectedScopeID = "entire_screen"
        ctrl.selectedEndRuleID = "never"
        ctrl.masterCapabilities = ["can_view_stream", "can_draw_own_layer", "can_place_items", "can_send_cursor"]
        ctrl.actorGrants = [
            ActorShareGrant(
                principal: "actor:maya",
                displayName: "Maya",
                audienceKind: .actor,
                provider: nil,
                scopeID: "entire_screen",
                scopeTarget: nil,
                capabilities: ["can_view_stream", "can_draw_own_layer", "can_send_cursor", "can_use_voice"],
                endRuleID: "24h",
                joinURL: active ? "http://127.0.0.1:49152/?room=room-4821-live&token=maya-link" : nil
            ),
            ActorShareGrant(
                principal: "group:design-team",
                displayName: "Design team",
                audienceKind: .group,
                provider: nil,
                scopeID: "layer",
                scopeTarget: "Design review notes",
                capabilities: ["can_view_stream", "can_draw_own_layer", "can_place_items", "can_send_cursor"],
                endRuleID: "never",
                joinURL: active ? "http://127.0.0.1:49152/?room=room-4821-live&token=design-link" : nil
            ),
            ActorShareGrant(
                principal: "actor:ada",
                displayName: "Ada",
                audienceKind: .actor,
                provider: "anthropic",
                scopeID: "layer",
                scopeTarget: "Design review notes",
                capabilities: ["can_view_stream", "can_draw_own_layer", "can_place_items", "can_send_cursor"],
                endRuleID: "never",
                joinURL: active ? "http://127.0.0.1:49152/?room=room-4821-live&token=ada-link" : nil
            ),
        ]
        if active {
            ctrl.roomID = "room-4821-live"
            ctrl.hostURL = "http://127.0.0.1:49152/?room=room-4821-live&role=host"
            ctrl.shareLink = "http://127.0.0.1:49152/?room=room-4821-live&token=default-link"
        }
        return ctrl
    }
}

// MARK: - Plain-Language Help Tooltips (`?` popovers — zero bulky subtext walls)

private enum LiveShareHelp {
    static let liveShare = SettingHelpContent(
        id: "sharing.live-share",
        title: "Live share",
        summary: "Creates a live link so anyone you invite can see or collaborate on your chosen screen, display, app, layer, or custom target."
    )
    static let whatYouShare = SettingHelpContent(
        id: "sharing.what-you-share",
        title: "What you share",
        summary: "Pick your whole screen, one display, one app, one layer, or choose Custom… to name any target or combination."
    )
    static let whenItEnds = SettingHelpContent(
        id: "sharing.when-it-ends",
        title: "When it ends",
        summary: "Shares stay open until you stop them, or automatically close after a time limit, idle window, or any custom rule you write."
    )
    static let everyoneWithLink = SettingHelpContent(
        id: "sharing.everyone-with-link",
        title: "Everyone with a link",
        summary: "Default permissions for anyone who joins with your share link, unless they have a custom access rule below."
    )
    static let customAccess = SettingHelpContent(
        id: "sharing.custom-access",
        title: "Custom access",
        summary: "Give any person, AI, group, team, or everyone their own exact permissions, target, and end rule. Stop any rule anytime."
    )
    static let joinShared = SettingHelpContent(
        id: "sharing.join-shared",
        title: "Join a shared screen",
        summary: "Paste any live share link to open that shared screen in your default browser."
    )
}

// MARK: - Settings Pane View (Settings > Sharing)

struct LiveSurfaceShareView: View {
    @ObservedObject var state: AppState
    @ObservedObject var controller: LiveSurfaceShareController
    var onCompactTitleChange: ((Bool) -> Void)? = nil
    var staticSnapshot: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    init(
        state: AppState,
        controller: LiveSurfaceShareController? = nil,
        onCompactTitleChange: ((Bool) -> Void)? = nil,
        staticSnapshot: Bool = false
    ) {
        self.state = state
        self.controller = controller ?? state.surfaceShare
        self.onCompactTitleChange = onCompactTitleChange
        self.staticSnapshot = staticSnapshot
    }

    @ViewBuilder
    private var sectionsContent: some View {
        shareYourScreenSection
        everyoneWithLinkSection
        customAccessSection
        joinSharedScreenSection
    }

    var body: some View {
        Group {
            if staticSnapshot {
                VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                    SettingsPaneHeroHeader(pane: .sharing)
                    sectionsContent
                }
                .padding(.horizontal, SettingsMetrics.contentHorizontalPadding)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                SettingsPaneScroll(pane: .sharing, onCompactTitleChange: onCompactTitleChange) {
                    sectionsContent
                }
            }
        }
        .task {
            if !staticSnapshot && !controller.isSharing && !controller.isOffline {
                await controller.refresh()
            }
        }
    }

    // MARK: - Section 1: Share + What you share + When it ends (Presets + Custom…)

    private var shareYourScreenSection: some View {
        let activeSubtitle: String? = {
            guard controller.isSharing else { return nil }
            let count = controller.actorGrants.count
            let target = controller.scopeTargetLabel(
                scopeID: controller.selectedScopeID,
                target: controller.selectedScopeTarget.isEmpty ? nil : controller.selectedScopeTarget
            )
            let end = controller.endRuleLabel(for: controller.selectedEndRuleID)
            if count > 0 {
                return "Active · \(target) · \(end) · \(count) custom \(count == 1 ? "rule" : "rules")"
            }
            return "Active · \(target) · \(end)"
        }()

        return SettingsSection(title: "Share") {
            SettingsRow(title: "Live share", subtitle: activeSubtitle, help: LiveShareHelp.liveShare) {
                if controller.isSharing {
                    HStack(spacing: 8) {
                        Button {
                            controller.copyLink(controller.shareLink, targetID: "default")
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: controller.copiedTargetID == "default" ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(controller.copiedTargetID == "default" ? "Copied" : "Copy link")
                            }
                        }
                        .buttonStyle(SecondaryButton())
                        .fixedSize()
                        .accessibilityLabel("Copy share link")

                        Button("Stop") {
                            Task { await controller.stopSharing() }
                        }
                        .buttonStyle(SecondaryButton())
                        .fixedSize()
                        .disabled(controller.isBusy)
                        .accessibilityLabel("Stop sharing")
                    }
                } else {
                    Button {
                        Task { await controller.startSharing() }
                    } label: {
                        HStack(spacing: 5) {
                            if controller.isBusy {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "rectangle.on.rectangle")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            Text("Start sharing")
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize()
                    .disabled(controller.isBusy)
                    .accessibilityLabel("Start sharing")
                }
            }

            if controller.isSharing, let link = controller.shareLink {
                HStack(spacing: 8) {
                    Text(link)
                        .font(T.mono)
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                .padding(.bottom, 8)
            }

            SettingsRow(title: "What you share", help: LiveShareHelp.whatYouShare) {
                SettingsSegmentedControl(
                    selection: $controller.selectedScopeID,
                    options: controller.availableScopes.map { ($0.id, $0.shortLabel) },
                    accessibilityLabel: "What you share"
                )
                .frame(width: 316)
            }

            if controller.activeScopeDefinition.needsTarget {
                targetPickerRow
            }

            SettingsRow(title: "When it ends", help: LiveShareHelp.whenItEnds) {
                SettingsSegmentedControl(
                    selection: $controller.selectedEndRuleID,
                    options: controller.availableEndRules.map {
                        ($0.id, $0.id == "never" ? "Never" : $0.shortLabel)
                    },
                    accessibilityLabel: "When it ends"
                )
                .frame(width: 316)
            }

            if controller.selectedEndRuleID == LiveSurfaceShareController.customEndRuleID {
                customEndRuleRow
            }
        }
    }

    private var targetPickerRow: some View {
        let isDark = colorScheme == .dark
        let scope = controller.activeScopeDefinition
        return SettingsRow(title: scope.label) {
            if scope.id == LiveSurfaceShareController.customScopeID {
                styledInputField(
                    placeholder: "e.g. Safari + Notes, Display 2",
                    text: $controller.selectedScopeTarget,
                    isDark: isDark
                )
                .frame(width: 240)
            } else if scope.id == "display" {
                Picker("", selection: $controller.selectedScopeTarget) {
                    ForEach(controller.availableDisplayNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(width: 216)
            } else if scope.id == "layer" {
                Picker("", selection: $controller.selectedScopeTarget) {
                    Text("All active layers").tag("")
                    ForEach(controller.availableLayerTargets, id: \.id) { layer in
                        Text(layer.title).tag(layer.id)
                    }
                }
                .labelsHidden()
                .frame(width: 216)
            } else {
                Picker("", selection: $controller.selectedScopeTarget) {
                    Text("Pick an app").tag("")
                    ForEach(SettingsView.appChoices(controller.selectedScopeTarget), id: \.self) { app in
                        Text(app).tag(app)
                    }
                }
                .labelsHidden()
                .frame(width: 216)
            }
        }
    }

    private var customEndRuleRow: some View {
        let isDark = colorScheme == .dark
        return SettingsRow(title: "Custom end rule") {
            styledInputField(
                placeholder: "e.g. 30 minutes, tomorrow 5pm",
                text: $controller.customEndRuleText,
                isDark: isDark
            )
            .frame(width: 240)
        }
    }

    // MARK: - Section 2: Everyone with a link (Default Permissions)

    private var everyoneWithLinkSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
        ]

        return SettingsSection(title: "Everyone with a link") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    Text("Default permissions")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(P.ink)
                    SettingHelpButton(LiveShareHelp.everyoneWithLink)
                    Spacer(minLength: 0)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(controller.availableCapabilities) { cap in
                        let enabled = controller.masterCapabilities.contains(cap.id)
                        CapabilityToggleCell(
                            capability: cap,
                            enabled: enabled
                        ) {
                            controller.toggleMasterCapability(cap.id)
                        }
                    }
                }
            }
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Section 3: Custom access (Who can join — Person/AI, Group, or Anyone)

    private var customAccessSection: some View {
        SettingsSection(title: "Custom access") {
            SettingsRow(title: "Who can join", help: LiveShareHelp.customAccess) {
                Button {
                    withAnimation(Theme.Motion.snappy) {
                        controller.isAddingActor.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Add access")
                    }
                }
                .buttonStyle(SecondaryButton())
                .fixedSize()
                .accessibilityLabel("Add custom access")
            }

            if controller.isAddingActor {
                addActorFormRow
            }

            if controller.actorGrants.isEmpty {
                HStack(spacing: 10) {
                    SettingsSidebarIconTile(symbol: "person.2", selected: false, size: 28)
                    Text("Everyone with a link uses the default permissions above.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                .padding(.vertical, 14)
            } else {
                ForEach(controller.actorGrants) { rule in
                    ActorAccessRuleRow(
                        rule: rule,
                        capabilities: controller.availableCapabilities,
                        targetLabel: controller.scopeTargetLabel(scopeID: rule.scopeID, target: rule.scopeTarget),
                        endLabel: controller.endRuleLabel(for: rule.endRuleID, customText: rule.customEndRule),
                        copied: controller.copiedTargetID == rule.principal,
                        onToggleCapability: { capID in
                            Task { await controller.toggleActorCapability(capID, for: rule.principal) }
                        },
                        onCopyLink: {
                            controller.copyLink(rule.joinURL ?? controller.shareLink, targetID: rule.principal)
                        },
                        onStop: {
                            Task { await controller.stopActorGrant(rule.principal) }
                        }
                    )
                }
            }
        }
    }

    private var addActorFormRow: some View {
        let isDark = colorScheme == .dark
        let canAdd = controller.draftAudienceKind == .anyone
            || !controller.draftActorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SettingsSegmentedControl(
                    selection: Binding(
                        get: { controller.draftAudienceKind.rawValue },
                        set: { controller.draftAudienceKind = ShareAudienceKind(rawValue: $0) ?? .actor }
                    ),
                    options: ShareAudienceKind.allCases.map { ($0.rawValue, $0.label) },
                    accessibilityLabel: "Audience type"
                )
                .frame(width: 230)

                styledInputField(
                    placeholder: controller.draftAudienceKind == .group
                        ? "Group or team name"
                        : (controller.draftAudienceKind == .anyone ? "Optional label (e.g. Guests)" : "Person or AI name"),
                    text: $controller.draftActorName,
                    isDark: isDark
                )

                Button("Add") {
                    Task {
                        await controller.addActorGrant(
                            name: controller.draftActorName,
                            audienceKind: controller.draftAudienceKind,
                            scopeID: controller.draftActorScopeID,
                            scopeTarget: controller.draftActorScopeTarget.isEmpty ? nil : controller.draftActorScopeTarget,
                            endRuleID: controller.draftActorEndRuleID,
                            customEndRule: controller.draftActorCustomEndRule.isEmpty ? nil : controller.draftActorCustomEndRule
                        )
                    }
                }
                .buttonStyle(SecondaryButton())
                .fixedSize()
                .disabled(!canAdd)

                Button("Cancel") {
                    withAnimation(Theme.Motion.snappy) {
                        controller.draftActorName = ""
                        controller.draftActorScopeTarget = ""
                        controller.draftActorCustomEndRule = ""
                        controller.isAddingActor = false
                    }
                }
                .buttonStyle(LinkButton(color: P.ink2))
            }

            HStack(spacing: 8) {
                Picker("What they see", selection: $controller.draftActorScopeID) {
                    ForEach(controller.availableScopes) { s in
                        Text(s.label).tag(s.id)
                    }
                }
                .frame(width: 170)

                if controller.draftActorScopeID == LiveSurfaceShareController.customScopeID
                    || controller.draftActorScopeID == "window"
                    || controller.draftActorScopeID == "layer" {
                    styledInputField(
                        placeholder: "Custom target",
                        text: $controller.draftActorScopeTarget,
                        isDark: isDark
                    )
                }

                Picker("Ends", selection: $controller.draftActorEndRuleID) {
                    ForEach(controller.availableEndRules) { e in
                        Text(e.id == "never" ? "Never" : e.shortLabel).tag(e.id)
                    }
                }
                .frame(width: 130)

                if controller.draftActorEndRuleID == LiveSurfaceShareController.customEndRuleID {
                    styledInputField(
                        placeholder: "Custom end rule",
                        text: $controller.draftActorCustomEndRule,
                        isDark: isDark
                    )
                }
            }
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
        .padding(.bottom, 10)
    }

    // MARK: - Section 4: Join a shared screen

    private var joinSharedScreenSection: some View {
        let isDark = colorScheme == .dark
        return SettingsSection(title: "Join a shared screen") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    styledInputField(
                        placeholder: "Paste a share link",
                        text: $controller.joinLinkDraft,
                        isDark: isDark,
                        onSubmit: { controller.joinSharedScreen() }
                    )

                    SettingHelpButton(LiveShareHelp.joinShared)

                    Button("Join") {
                        controller.joinSharedScreen()
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize()
                    .disabled(controller.joinLinkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Join shared screen")
                }

                if let err = controller.joinError {
                    Text(err)
                        .font(T.caption)
                        .foregroundStyle(P.cutaway)
                }
            }
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, SettingsMetrics.rowVerticalPadding)
        }
    }

    @ViewBuilder
    private func styledInputField(
        placeholder: String,
        text: Binding<String>,
        isDark: Bool,
        onSubmit: (() -> Void)? = nil
    ) -> some View {
        Group {
            if staticSnapshot {
                Text(text.wrappedValue.isEmpty ? placeholder : text.wrappedValue)
                    .font(.system(size: 12.5))
                    .foregroundStyle(text.wrappedValue.isEmpty ? P.ink3 : P.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(placeholder, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink)
                    .onSubmit { onSubmit?() }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .strokeBorder(P.glassBorder, lineWidth: 0.5)
        )
    }
}

// MARK: - Granular Capability Controls

private struct CapabilityToggleCell: View {
    let capability: SharingCapabilityDefinition
    let enabled: Bool
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        Button(action: onToggle) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(enabled
                            ? (isDark ? Color.white : P.ink)
                            : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)))
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(enabled ? Color.clear : P.glassBorder, lineWidth: 0.75)
                    if enabled {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(isDark ? Color.black : Color.white)
                    }
                }
                .frame(width: 16, height: 16)

                HStack(spacing: 5) {
                    Text(capability.label)
                        .font(.system(size: 12.5, weight: enabled ? .semibold : .regular))
                        .foregroundStyle(enabled ? P.ink : P.ink2)
                        .lineLimit(1)
                    if capability.requiresApproval {
                        Text("Asks first")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(P.ink3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.06), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(capability.description)
        .accessibilityLabel(capability.label)
        .accessibilityValue(enabled ? "Allowed" : "Not allowed")
    }
}

/// One uniform custom access row (person, AI, group, or anyone — identical layout).
private struct ActorAccessRuleRow: View {
    let rule: ActorShareGrant
    let capabilities: [SharingCapabilityDefinition]
    let targetLabel: String
    let endLabel: String
    let copied: Bool
    let onToggleCapability: (String) -> Void
    let onCopyLink: () -> Void
    let onStop: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let provider = rule.provider {
                    ActorIdentityStack(
                        actorId: rule.displayName,
                        size: 24,
                        status: .idle,
                        speechLevel: 0,
                        provider: provider
                    )
                } else {
                    SettingsSidebarIconTile(
                        symbol: rule.audienceKind == .group ? "person.3.fill" : (rule.audienceKind == .anyone ? "globe" : "person.fill"),
                        selected: false,
                        size: 24
                    )
                }

                HStack(spacing: 6) {
                    Text(rule.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(P.ink3)
                    Text(targetLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(P.ink3)
                    Text(endLabel)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if rule.joinURL != nil {
                    Button(copied ? "Copied" : "Copy link", action: onCopyLink)
                        .buttonStyle(SecondaryButton())
                        .fixedSize()
                }

                Button("Stop", action: onStop)
                    .buttonStyle(LinkButton(color: P.ink3))
                    .fixedSize()
            }

            HStack(spacing: 5) {
                ForEach(capabilities) { cap in
                    ActorCapabilityChip(
                        actorName: rule.displayName,
                        capability: cap,
                        active: rule.capabilities.contains(cap.id),
                        onToggle: { onToggleCapability(cap.id) }
                    )
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
        .padding(.vertical, 10)
    }
}

private struct ActorCapabilityChip: View {
    let actorName: String
    let capability: SharingCapabilityDefinition
    let active: Bool
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let fill: Color = active
            ? (isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
            : (isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
        let stroke: Color = active
            ? (isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.14))
            : Color.clear

        Button(action: onToggle) {
            HStack(spacing: 3.5) {
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                }
                Text(capability.shortLabel)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(active ? P.ink : P.ink3)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(stroke, lineWidth: 0.5))
        }
        .buttonStyle(TactilePressStyle())
        .help(capability.description)
        .accessibilityLabel("\(actorName): \(capability.label)")
        .accessibilityValue(active ? "Allowed" : "Not allowed")
    }
}

// MARK: - Standalone Pre-Connection Disclosure Window

/// Shown once before the first connection when a new model recipient requires disclosure approval.
struct DisclosureView: View {
    @ObservedObject var state: AppState
    var done: () -> Void = {}
    @ViewState private var apps: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DropMark(size: 28)
                Text("Before xdive starts").font(T.title).foregroundStyle(P.ink)
            }
            .padding(.bottom, 14)

            Text(state.disclosureText)
                .font(T.body).foregroundStyle(P.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.bottom, state.disclosureNewLine == nil ? 10 : 4)
            if let new = state.disclosureNewLine {
                Text(new).font(T.callout.weight(.semibold)).foregroundStyle(P.ink).padding(.bottom, 10)
            }
            if state.captureMode == .app {
                HStack(spacing: 8) {
                    Text("App to share").font(T.callout).foregroundStyle(P.ink2)
                    Picker("", selection: $state.privateApp) {
                        Text("Pick an app").tag("")
                        ForEach(apps, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 200)
                    .accessibilityLabel("App to share in Private mode")
                }
                .padding(.bottom, 6)
                Text(state.sendingText).font(T.callout).foregroundStyle(P.ink2).padding(.bottom, 12)
            } else {
                Text(Disclosure.privateModeHint).font(T.callout).foregroundStyle(P.ink2).padding(.bottom, 12)
            }
            HStack(spacing: 10) {
                Button("I understand") {
                    state.acceptDisclosure()
                    done()
                }
                .buttonStyle(PrimaryButton())
                .disabled(state.captureMode == .app && state.sharedApp == nil)
                Button(state.captureMode == .screen ? "Use Private mode instead" : "Share the whole screen") {
                    state.captureMode = state.captureMode == .screen ? .app : .screen
                }
                .buttonStyle(LinkButton())
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(width: 480, height: 250, alignment: .topLeading)
        .background(P.surface)
        .onAppear { apps = SettingsView.appChoices(state.privateApp) }
    }
}
