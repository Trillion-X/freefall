import AppKit
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Universal Actor Share Grant (Aligned with `tools/share-anything` + `surface-policies.json`)

/// One actor's share grant: every actor (person, AI, script, raccoon) uses the exact same record shape.
/// `principal` identifies the actor; `scopeID`/`scopeTarget` name the reach; `capabilities` is an open
/// DATA set loaded from `sharing-grants-schema.json`; `endRuleID` maps to `share-anything`'s optional end rule (`until` / `unused_days`).
struct ActorShareGrant: Identifiable, Equatable, Sendable {
    var id: String { principal }
    var principal: String
    var displayName: String
    var provider: String?
    var scopeID: String
    var scopeTarget: String?
    var capabilities: Set<String>
    var endRuleID: String
    var joinURL: String?
}

// MARK: - Live Controller (V80-22 Shared Surfaces + `tools/share-anything` Universal Grant Model)

@MainActor
final class LiveSurfaceShareController: ObservableObject {
    typealias Transport = (_ payload: [String: Any]) async throws -> [String: Any]
    typealias URLOpener = (_ url: URL) -> Bool

    let policyRegistry: SharingPolicyRegistry

    @Published var isSharing: Bool = false
    @Published var isBusy: Bool = false
    @Published var isOffline: Bool = false
    @Published var roomID: String?
    @Published var hostURL: String?
    @Published var shareLink: String?
    /// Master Default: open set of capability IDs loaded from `sharing-grants-schema.json`.
    @Published var masterCapabilities: Set<String>
    /// Default target/scope ID (`entire_screen`, `display`, `window`, `layer`, ...).
    @Published var selectedScopeID: String
    /// Contextual target when scope names a specific display, app, or layer.
    @Published var selectedScopeTarget: String = ""
    /// Optional end condition (`until` / `unused_days` from `tools/share-anything`; default `"never"` = Until stopped).
    @Published var selectedEndRuleID: String
    /// Per-actor granular grants (every actor uses the exact same uniform grant row).
    @Published var actorGrants: [ActorShareGrant] = []
    @Published var isAddingActor: Bool = false
    @Published var draftActorName: String = ""
    @Published var draftActorScopeID: String = "entire_screen"
    @Published var draftActorEndRuleID: String = "never"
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
        policyRegistry.scopes
    }

    var availableEndRules: [SharingEndRuleDefinition] {
        policyRegistry.endRules
    }

    var activeScopeDefinition: SharingScopeDefinition {
        availableScopes.first(where: { $0.id == selectedScopeID })
            ?? availableScopes.first
            ?? SharingScopeDefinition(id: "entire_screen", surfaceKind: "display", label: "Entire screen", shortLabel: "Screen", needsTarget: false)
    }

    var activeEndRuleDefinition: SharingEndRuleDefinition {
        availableEndRules.first(where: { $0.id == selectedEndRuleID })
            ?? availableEndRules.first
            ?? SharingEndRuleDefinition(id: "never", label: "Until stopped", shortLabel: "Until stopped")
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

    func endRuleLabel(for endRuleID: String) -> String {
        availableEndRules.first(where: { $0.id == endRuleID })?.shortLabel ?? "Until stopped"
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

    // MARK: - Master Default & Per-Actor Granular Mutations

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
        await syncGrantToBackend(updated)
    }

    @discardableResult
    func addActorGrant(
        name rawName: String,
        scopeID: String? = nil,
        scopeTarget: String? = nil,
        endRuleID: String? = nil,
        capabilities: Set<String>? = nil
    ) async -> ActorShareGrant? {
        let display = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !display.isEmpty else { return nil }
        let slug = display
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let principal = "actor:\(slug.isEmpty ? UUID().uuidString.prefix(6).lowercased() : slug)"
        let resolvedScope = scopeID ?? selectedScopeID
        let resolvedTarget = (scopeTarget?.isEmpty == false) ? scopeTarget : (selectedScopeTarget.isEmpty ? nil : selectedScopeTarget)
        let resolvedEndRule = endRuleID ?? selectedEndRuleID
        let resolvedCaps = capabilities ?? masterCapabilities

        var grant = ActorShareGrant(
            principal: principal,
            displayName: display,
            provider: nil,
            scopeID: resolvedScope,
            scopeTarget: resolvedTarget,
            capabilities: resolvedCaps,
            endRuleID: resolvedEndRule,
            joinURL: nil
        )

        if isSharing {
            if let syncedURL = await syncGrantToBackend(grant) {
                grant.joinURL = syncedURL
            }
        }

        actorGrants.removeAll { $0.principal == grant.principal }
        actorGrants.append(grant)
        draftActorName = ""
        isAddingActor = false
        statusNote = "Added access for \(display)."
        return grant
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
    private func syncGrantToBackend(_ grant: ActorShareGrant) async -> String? {
        let aclMode = policyRegistry.wireACLMode(for: grant.capabilities)
        let spaceID = appState?.spaceLayers.spaceID ?? "space:workspace"
        let layerRole = (aclMode == "view") ? "read-only" : "member"
        let endRule = availableEndRules.first(where: { $0.id == grant.endRuleID })

        var layerPayload: [String: Any] = [
            "op": "space_layer_grant",
            "space_id": spaceID,
            "actor_id": grant.principal,
            "role": layerRole,
            "actor_kind": "actor",
            "held_access": Array(grant.capabilities).sorted(),
        ]
        if let ttl = endRule?.ttlSeconds {
            layerPayload["expires_at"] = Date().timeIntervalSince1970 + Double(ttl)
        }
        _ = try? await send(layerPayload)

        guard isSharing else { return grant.joinURL }
        var joinPayload: [String: Any] = [
            "op": "surface_join",
            "actor_id": grant.principal,
            "actor_kind": "actor",
            "acl_mode": aclMode,
        ]
        if let target = grant.scopeTarget, !target.isEmpty {
            joinPayload["allowed_surfaces"] = [target]
        }
        if let ttl = endRule?.ttlSeconds {
            joinPayload["ttl_seconds"] = ttl
        }
        guard let reply = try? await send(joinPayload),
              let url = reply["join_url"] as? String, !url.isEmpty else {
            return grant.joinURL
        }
        if let idx = actorGrants.firstIndex(where: { $0.principal == grant.principal }) {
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
        let payload: [String: Any] = [
            "op": "surface_share",
            "host_actor": hostActorID,
            "peer_actor": "link",
            "peer_acl": aclMode,
            "surfaces": [surfaceSpec],
        ]

        do {
            let reply = try await send(payload)
            isOffline = false
            applyShareReply(reply)
            for grant in actorGrants {
                _ = await syncGrantToBackend(grant)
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
            statusNote = "Opened shared surface in your browser."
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
                provider: nil,
                scopeID: "entire_screen",
                scopeTarget: nil,
                capabilities: ["can_view_stream", "can_draw_own_layer", "can_send_cursor", "can_use_voice"],
                endRuleID: "24h",
                joinURL: active ? "http://127.0.0.1:49152/?room=room-4821-live&token=maya-link" : nil
            ),
            ActorShareGrant(
                principal: "actor:ada",
                displayName: "Ada",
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
        masterDefaultSection
        perActorGrantsSection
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

    // MARK: - Section 1: Share + Target/Scope + End Rule (`share-anything` contract)

    private var shareYourScreenSection: some View {
        let shareSubtitle: String = {
            if controller.isSharing {
                let count = controller.actorGrants.count
                let scope = controller.scopeTargetLabel(
                    scopeID: controller.selectedScopeID,
                    target: controller.selectedScopeTarget.isEmpty ? nil : controller.selectedScopeTarget
                )
                let end = controller.activeEndRuleDefinition.shortLabel
                if count > 0 {
                    return "Active · \(scope) · \(end) · \(count) custom \(count == 1 ? "grant" : "grants")"
                }
                return "Active · \(scope) · \(end)"
            }
            return "Share your screen, a display, an app, or a single layer."
        }()

        return SettingsSection(title: "Share") {
            SettingsRow(title: "Live share", subtitle: shareSubtitle) {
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

            // Read-only selectable link preview (NEVER an editable TextField!)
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

            SettingsRow(
                title: "What to share",
                subtitle: "Default scope for new links, or customize per grant below."
            ) {
                SettingsSegmentedControl(
                    selection: $controller.selectedScopeID,
                    options: controller.availableScopes.map { ($0.id, $0.shortLabel) },
                    accessibilityLabel: "What to share"
                )
                .frame(width: 248)
            }

            if controller.activeScopeDefinition.needsTarget {
                scopeTargetPickerRow
            }

            SettingsRow(
                title: "Ends",
                subtitle: "Shares stay open until stopped."
            ) {
                SettingsSegmentedControl(
                    selection: $controller.selectedEndRuleID,
                    options: controller.availableEndRules.map { ($0.id, $0.shortLabel) },
                    accessibilityLabel: "When share ends"
                )
                .frame(width: 288)
            }
        }
    }

    private var scopeTargetPickerRow: some View {
        let scope = controller.activeScopeDefinition
        return SettingsRow(title: scope.label) {
            if scope.id == "display" {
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

    // MARK: - Section 2: Master Default Access (Open DATA Capability Matrix)

    private var masterDefaultSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
        ]

        return SettingsSection(title: "Master default access") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Default capabilities for new grants unless overridden below.")
                    .font(T.caption)
                    .foregroundStyle(P.ink3)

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

    // MARK: - Section 3: Access Grants (Uniform Actor Model — Zero Actor-Kind Splitting)

    private var perActorGrantsSection: some View {
        SettingsSection(title: "Access grants") {
            SettingsRow(
                title: "Custom grants",
                subtitle: "Give any recipient their own exact capabilities, scope, and end rule."
            ) {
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
                .accessibilityLabel("Add access grant")
            }

            if controller.isAddingActor {
                addActorFormRow
            }

            if controller.actorGrants.isEmpty {
                HStack(spacing: 10) {
                    SettingsSidebarIconTile(symbol: "person.2", selected: false, size: 28)
                    Text("No custom grants yet. New links use your master default access above.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                .padding(.vertical, 14)
            } else {
                ForEach(controller.actorGrants) { grant in
                    ActorShareGrantRow(
                        grant: grant,
                        capabilities: controller.availableCapabilities,
                        scopeLabel: controller.scopeTargetLabel(scopeID: grant.scopeID, target: grant.scopeTarget),
                        endLabel: controller.endRuleLabel(for: grant.endRuleID),
                        copied: controller.copiedTargetID == grant.principal,
                        onToggleCapability: { capID in
                            Task { await controller.toggleActorCapability(capID, for: grant.principal) }
                        },
                        onCopyLink: {
                            controller.copyLink(grant.joinURL ?? controller.shareLink, targetID: grant.principal)
                        },
                        onStop: {
                            Task { await controller.stopActorGrant(grant.principal) }
                        }
                    )
                }
            }
        }
    }

    private var addActorFormRow: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 8) {
            Group {
                if staticSnapshot {
                    Text(controller.draftActorName.isEmpty ? "Name" : controller.draftActorName)
                        .font(.system(size: 12.5))
                        .foregroundStyle(controller.draftActorName.isEmpty ? P.ink3 : P.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Name", text: $controller.draftActorName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.ink)
                        .onSubmit {
                            Task {
                                await controller.addActorGrant(
                                    name: controller.draftActorName,
                                    scopeID: controller.draftActorScopeID,
                                    endRuleID: controller.draftActorEndRuleID
                                )
                            }
                        }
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

            Button("Add") {
                Task {
                    await controller.addActorGrant(
                        name: controller.draftActorName,
                        scopeID: controller.draftActorScopeID,
                        endRuleID: controller.draftActorEndRuleID
                    )
                }
            }
            .buttonStyle(SecondaryButton())
            .fixedSize()
            .disabled(controller.draftActorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Button("Cancel") {
                withAnimation(Theme.Motion.snappy) {
                    controller.draftActorName = ""
                    controller.isAddingActor = false
                }
            }
            .buttonStyle(LinkButton(color: P.ink2))
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
        .padding(.bottom, 10)
    }

    // MARK: - Section 4: Join a Shared Surface

    private var joinSharedScreenSection: some View {
        let isDark = colorScheme == .dark
        return SettingsSection(title: "Join a shared surface") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Group {
                        if staticSnapshot {
                            Text(controller.joinLinkDraft.isEmpty ? "Paste a share link" : controller.joinLinkDraft)
                                .font(.system(size: 13))
                                .foregroundStyle(controller.joinLinkDraft.isEmpty ? P.ink3 : P.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            TextField("Paste a share link", text: $controller.joinLinkDraft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(P.ink)
                                .onSubmit {
                                    controller.joinSharedScreen()
                                }
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(P.glassBorder, lineWidth: 0.5)
                    )

                    Button("Join shared screen") {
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
                } else {
                    Text("Opens the shared link in your default browser.")
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                }
            }
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, SettingsMetrics.rowVerticalPadding)
        }
    }
}

// MARK: - Granular Capability Controls

/// Single DATA-driven capability checkbox row inside the Master Default matrix.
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

/// One uniform access grant row (same structure for every actor — zero kind branching).
private struct ActorShareGrantRow: View {
    let grant: ActorShareGrant
    let capabilities: [SharingCapabilityDefinition]
    let scopeLabel: String
    let endLabel: String
    let copied: Bool
    let onToggleCapability: (String) -> Void
    let onCopyLink: () -> Void
    let onStop: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let provider = grant.provider {
                    ActorIdentityStack(
                        actorId: grant.displayName,
                        size: 24,
                        status: .idle,
                        speechLevel: 0,
                        provider: provider
                    )
                } else {
                    SettingsSidebarIconTile(
                        symbol: "person.fill",
                        selected: false,
                        size: 24
                    )
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(grant.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(P.ink3)
                        Text(scopeLabel)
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
                }

                Spacer(minLength: 8)

                if grant.joinURL != nil {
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
                        actorName: grant.displayName,
                        capability: cap,
                        active: grant.capabilities.contains(cap.id),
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
