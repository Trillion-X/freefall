import AppKit
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Domain Model (Every actor is one uniform concept; actorKind is a recorded fact only)

struct SpaceLayerRow: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var actorID: String
    var actorName: String
    var actorKind: String
    var provider: String?
    var parentLayerID: String?
    var depth: Int
    var visible: Bool
    var itemCount: Int
    var order: Int
}

// MARK: - Live Controller (V80-2 Space Layers RPC)

@MainActor
final class SpaceLayersController: ObservableObject {
    typealias Transport = (_ payload: [String: Any]) async throws -> [String: Any]

    @Published var layers: [SpaceLayerRow] = []
    @Published var activeLayerID: String?
    @Published var soloLayerID: String?
    @Published var spaceID: String = "space:workspace"
    @Published var isLoading: Bool = false
    @Published var isOffline: Bool = false
    @Published var statusNote: String?
    @Published var isAddingLayer: Bool = false
    @Published var draftTitle: String = ""
    @Published var draftParentID: String?

    private weak var appState: AppState?
    private let customTransport: Transport?
    private var grantEnsured = false

    init(appState: AppState? = nil, transport: Transport? = nil) {
        self.appState = appState
        self.customTransport = transport
        if let appState {
            self.activeLayerID = appState.activeSpaceLayerID
        }
    }

    var localActorID: String {
        let name = appState?.activeProfileName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let slug = name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "actor:me" : "actor:\(slug)"
    }

    var localDisplayName: String {
        let name = appState?.activeProfileName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "You" : name
    }

    private func send(_ payload: [String: Any]) async throws -> [String: Any] {
        if let customTransport {
            return try await customTransport(payload)
        }
        guard let appState else {
            throw NSError(domain: "xdive.layers", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not connected"])
        }
        return try await appState.controlSocketSend(appState.controlSocketPath, payload, 4.0)
    }

    private func ensureGrantIfNeeded() async throws {
        guard !grantEnsured else { return }
        _ = try await send([
            "op": "space_layer_grant",
            "space_id": spaceID,
            "actor_id": localActorID,
            "role": "owner",
            "actor_kind": "actor",
            "space_owner": localActorID,
            "title": "Workspace",
        ])
        grantEnsured = true
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await ensureGrantIfNeeded()
            let filterReply = try await send([
                "op": "space_layer_filter",
                "space_id": spaceID,
                "requester_actor_id": localActorID,
                "include_hidden": true,
            ])
            let actorFilterReply = try? await send(["op": "get_actor_filter"])
            let items = filterReply["items"] as? [[String: Any]] ?? []
            var built = Self.buildLayers(
                from: items,
                localActorID: localActorID,
                localDisplayName: localDisplayName,
                liveActors: appState?.actors ?? []
            )
            if built.isEmpty, appState?.status == .connected {
                built = Self.seedFromConnectedActors(
                    localActorID: localActorID,
                    localDisplayName: localDisplayName,
                    liveActors: appState?.actors ?? []
                )
            }
            layers = built
            isOffline = false
            statusNote = nil
            if let filterObj = actorFilterReply?["filter"] as? [String: Any],
               let soloActors = filterObj["actor_ids"] as? [String],
               soloActors.count == 1,
               let match = built.first(where: { $0.actorID == soloActors[0] }) {
                soloLayerID = match.id
            } else {
                soloLayerID = nil
            }
            if activeLayerID == nil || !built.contains(where: { $0.id == activeLayerID }) {
                activeLayerID = built.first?.id
                appState?.activeSpaceLayerID = activeLayerID
            }
        } catch {
            grantEnsured = false
            isOffline = true
            statusNote = nil
            if layers.isEmpty {
                layers = []
            }
        }
    }

    @discardableResult
    func createLayer(title rawTitle: String, parentLayerID: String? = nil) async -> Bool {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let slug = title
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let suffix = String(UUID().uuidString.prefix(6)).lowercased()
        let layerID = "layer:\(slug.isEmpty ? "layer" : slug)-\(suffix)"
        let nextOrder = (layers.map(\.order).max() ?? -1) + 1

        var metaPayload: [String: Any] = [
            "title": title,
            "order": nextOrder,
        ]
        if let parentLayerID, !parentLayerID.isEmpty {
            metaPayload["parent_layer_id"] = parentLayerID
        }

        let item: [String: Any] = [
            "item_id": "layer-meta:\(layerID)",
            "space_id": spaceID,
            "layer_id": layerID,
            "actor_id": localActorID,
            "actor_kind": "actor",
            "made_by": localActorID,
            "kind": "layer_meta",
            "hidden": false,
            "deleted": false,
            "payload": metaPayload,
        ]

        do {
            try await ensureGrantIfNeeded()
            _ = try await send([
                "op": "space_layer_publish",
                "requester_actor_id": localActorID,
                "item": item,
            ])
            let parentDepth = parentLayerID.flatMap { pid in layers.first(where: { $0.id == pid })?.depth }
            let row = SpaceLayerRow(
                id: layerID,
                title: title,
                actorID: localActorID,
                actorName: localDisplayName,
                actorKind: "actor",
                provider: nil,
                parentLayerID: parentLayerID,
                depth: parentDepth.map { $0 + 1 } ?? 0,
                visible: true,
                itemCount: 0,
                order: nextOrder
            )
            layers = Self.orderHierarchically(layers + [row])
            activeLayerID = layerID
            appState?.activeSpaceLayerID = layerID
            isOffline = false
            draftTitle = ""
            draftParentID = nil
            isAddingLayer = false
            statusNote = "Created \"\(title)\""
            return true
        } catch {
            statusNote = "Could not create layer while xdive is offline."
            return false
        }
    }

    func toggleVisibility(for layerID: String) async {
        guard let idx = layers.firstIndex(where: { $0.id == layerID }) else { return }
        let layer = layers[idx]
        let nextVisible = !layer.visible
        layers[idx].visible = nextVisible
        if !nextVisible && soloLayerID == layerID {
            soloLayerID = nil
        }

        var metaPayload: [String: Any] = [
            "title": layer.title,
            "order": layer.order,
        ]
        if let parent = layer.parentLayerID {
            metaPayload["parent_layer_id"] = parent
        }
        let item: [String: Any] = [
            "item_id": "layer-meta:\(layer.id)",
            "space_id": spaceID,
            "layer_id": layer.id,
            "actor_id": layer.actorID,
            "actor_kind": layer.actorKind,
            "made_by": localActorID,
            "kind": "layer_meta",
            "hidden": !nextVisible,
            "deleted": false,
            "payload": metaPayload,
        ]

        do {
            try await ensureGrantIfNeeded()
            _ = try await send([
                "op": "space_layer_publish",
                "requester_actor_id": localActorID,
                "item": item,
            ])
            try await syncOverlayActorFilter()
        } catch {
            layers[idx].visible = layer.visible
            statusNote = "Could not update layer visibility."
        }
    }

    func toggleSolo(for layerID: String) async {
        guard layers.contains(where: { $0.id == layerID }) else { return }
        let previousSolo = soloLayerID
        let nextSolo: String? = (soloLayerID == layerID) ? nil : layerID
        soloLayerID = nextSolo
        if nextSolo != nil, let idx = layers.firstIndex(where: { $0.id == layerID }) {
            layers[idx].visible = true
        }
        do {
            if let nextSolo, let target = layers.first(where: { $0.id == nextSolo }) {
                _ = try await send([
                    "op": "set_actor_filter",
                    "actor_ids": [target.actorID],
                    "include_unassigned": false,
                ])
                statusNote = "Showing only \(target.title)"
            } else {
                _ = try await send([
                    "op": "set_actor_filter",
                ])
                statusNote = "Showing all visible layers"
            }
        } catch {
            soloLayerID = previousSolo
            statusNote = "Could not change solo layer."
        }
    }

    func selectActiveLayer(_ layerID: String) {
        activeLayerID = layerID
        appState?.activeSpaceLayerID = layerID
    }

    func removeLayer(_ layerID: String) async {
        guard let idx = layers.firstIndex(where: { $0.id == layerID }) else { return }
        let layer = layers[idx]
        let item: [String: Any] = [
            "item_id": "layer-meta:\(layer.id)",
            "space_id": spaceID,
            "layer_id": layer.id,
            "actor_id": layer.actorID,
            "actor_kind": layer.actorKind,
            "made_by": localActorID,
            "kind": "layer_meta",
            "hidden": true,
            "deleted": true,
            "payload": ["title": layer.title],
        ]
        do {
            try await ensureGrantIfNeeded()
            _ = try await send([
                "op": "space_layer_publish",
                "requester_actor_id": localActorID,
                "item": item,
            ])
            layers.remove(at: idx)
            if activeLayerID == layerID {
                activeLayerID = layers.first?.id
                appState?.activeSpaceLayerID = activeLayerID
            }
            if soloLayerID == layerID {
                soloLayerID = nil
                _ = try? await send(["op": "set_actor_filter"])
            }
        } catch {
            statusNote = "Could not remove layer."
        }
    }

    func openDrawingToolbar() {
        appState?.openDrawingAndLayersToolbar()
    }

    private func syncOverlayActorFilter() async throws {
        if let soloID = soloLayerID, let soloLayer = layers.first(where: { $0.id == soloID }) {
            _ = try await send([
                "op": "set_actor_filter",
                "actor_ids": [soloLayer.actorID],
                "include_unassigned": false,
            ])
            return
        }
        let allVisible = layers.allSatisfy(\.visible)
        if allVisible {
            _ = try await send(["op": "set_actor_filter"])
        } else {
            let visibleActors = Array(Set(layers.filter(\.visible).map(\.actorID)))
            _ = try await send([
                "op": "set_actor_filter",
                "actor_ids": visibleActors,
                "include_unassigned": true,
            ])
        }
    }

    // MARK: - Pure Hierarchy & Item Grouping

    static func buildLayers(
        from items: [[String: Any]],
        localActorID: String,
        localDisplayName: String,
        liveActors: [ActorSeen]
    ) -> [SpaceLayerRow] {
        struct Bucket {
            var title: String?
            var actorID: String
            var actorKind: String
            var parentLayerID: String?
            var hidden: Bool = false
            var itemCount: Int = 0
            var order: Int = 0
        }

        let liveByID = Dictionary(uniqueKeysWithValues: liveActors.map { ($0.id, $0) })
        var buckets: [String: Bucket] = [:]

        for item in items {
            if (item["deleted"] as? Bool) == true { continue }
            guard let layerID = item["layer_id"] as? String, !layerID.isEmpty else { continue }
            let actorID = (item["actor_id"] as? String) ?? localActorID
            let actorKind = (item["actor_kind"] as? String) ?? "actor"
            let kind = (item["kind"] as? String) ?? ""
            let hidden = (item["hidden"] as? Bool) ?? false
            let payload = item["payload"] as? [String: Any] ?? [:]

            var bucket = buckets[layerID] ?? Bucket(actorID: actorID, actorKind: actorKind, order: buckets.count)
            if kind == "layer_meta" {
                if let t = payload["title"] as? String, !t.isEmpty { bucket.title = t }
                if let p = payload["parent_layer_id"] as? String, !p.isEmpty { bucket.parentLayerID = p }
                if let ord = payload["order"] as? Int { bucket.order = ord }
                bucket.hidden = hidden
            } else {
                bucket.itemCount += 1
                if bucket.title == nil, let t = payload["title"] as? String, !t.isEmpty {
                    bucket.title = t
                }
                if bucket.parentLayerID == nil, let p = payload["parent_layer_id"] as? String, !p.isEmpty {
                    bucket.parentLayerID = p
                }
            }
            buckets[layerID] = bucket
        }

        var rows: [SpaceLayerRow] = buckets.map { layerID, b in
            let liveActor = liveByID[b.actorID]
            let actorName: String = {
                if b.actorID == localActorID { return localDisplayName }
                if let liveActor { return ActiveActors.shortName(for: liveActor.name) }
                let parts = b.actorID.split(separator: ":")
                let tail = parts.last.map(String.init) ?? b.actorID
                return tail.isEmpty ? "Actor" : tail.capitalized
            }()
            let fallbackTitle = b.actorID == localActorID ? "My canvas" : "\(actorName)'s layer"
            return SpaceLayerRow(
                id: layerID,
                title: b.title ?? fallbackTitle,
                actorID: b.actorID,
                actorName: actorName,
                actorKind: b.actorKind,
                provider: liveActor?.provider,
                parentLayerID: b.parentLayerID,
                depth: 0,
                visible: !b.hidden,
                itemCount: b.itemCount,
                order: b.order
            )
        }

        let existingActors = Set(rows.map(\.actorID))
        for actor in liveActors where !existingActors.contains(actor.id) {
            let short = ActiveActors.shortName(for: actor.name)
            rows.append(SpaceLayerRow(
                id: "layer:\(actor.id)",
                title: "\(short)'s layer",
                actorID: actor.id,
                actorName: short,
                actorKind: "actor",
                provider: actor.provider,
                parentLayerID: nil,
                depth: 0,
                visible: true,
                itemCount: 0,
                order: rows.count
            ))
        }

        return orderHierarchically(rows)
    }

    static func seedFromConnectedActors(
        localActorID: String,
        localDisplayName: String,
        liveActors: [ActorSeen]
    ) -> [SpaceLayerRow] {
        var rows: [SpaceLayerRow] = [
            SpaceLayerRow(
                id: "layer:\(localActorID)",
                title: "My canvas",
                actorID: localActorID,
                actorName: localDisplayName,
                actorKind: "actor",
                provider: nil,
                parentLayerID: nil,
                depth: 0,
                visible: true,
                itemCount: 0,
                order: 0
            ),
        ]
        for actor in liveActors {
            let short = ActiveActors.shortName(for: actor.name)
            rows.append(SpaceLayerRow(
                id: "layer:\(actor.id)",
                title: "\(short)'s layer",
                actorID: actor.id,
                actorName: short,
                actorKind: "actor",
                provider: actor.provider,
                parentLayerID: nil,
                depth: 0,
                visible: true,
                itemCount: 0,
                order: rows.count
            ))
        }
        return rows
    }

    /// Computes cycle-safe nesting depth and flattens parent → children cleanly.
    static func orderHierarchically(_ rows: [SpaceLayerRow]) -> [SpaceLayerRow] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let sorted = rows.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        var childrenByParent: [String: [SpaceLayerRow]] = [:]
        var roots: [SpaceLayerRow] = []
        for row in sorted {
            if let pid = row.parentLayerID, pid != row.id, byID[pid] != nil {
                childrenByParent[pid, default: []].append(row)
            } else {
                roots.append(row)
            }
        }

        var result: [SpaceLayerRow] = []
        var visited = Set<String>()

        func walk(_ node: SpaceLayerRow, depth: Int) {
            guard visited.insert(node.id).inserted else { return }
            var copy = node
            copy.depth = min(depth, 4)
            result.append(copy)
            for child in childrenByParent[node.id] ?? [] {
                walk(child, depth: depth + 1)
            }
        }

        for root in roots {
            walk(root, depth: 0)
        }
        for remaining in sorted where !visited.contains(remaining.id) {
            walk(remaining, depth: 0)
        }
        return result
    }

    static func previewSample(offline: Bool = false) -> SpaceLayersController {
        let ctrl = SpaceLayersController()
        ctrl.isOffline = offline
        if offline {
            ctrl.layers = []
            return ctrl
        }
        ctrl.layers = orderHierarchically([
            SpaceLayerRow(
                id: "layer:me",
                title: "My canvas",
                actorID: "actor:alex",
                actorName: "Alex",
                actorKind: "actor",
                provider: nil,
                parentLayerID: nil,
                depth: 0,
                visible: true,
                itemCount: 4,
                order: 0
            ),
            SpaceLayerRow(
                id: "layer:review-callouts",
                title: "Design review notes",
                actorID: "actor:alex",
                actorName: "Alex",
                actorKind: "actor",
                provider: nil,
                parentLayerID: "layer:me",
                depth: 1,
                visible: true,
                itemCount: 2,
                order: 1
            ),
            SpaceLayerRow(
                id: "layer:ada",
                title: "Ada · Research",
                actorID: "actor:ada",
                actorName: "Ada",
                actorKind: "actor",
                provider: "anthropic",
                parentLayerID: nil,
                depth: 0,
                visible: true,
                itemCount: 5,
                order: 2
            ),
            SpaceLayerRow(
                id: "layer:theo",
                title: "Theo · Layout check",
                actorID: "actor:theo",
                actorName: "Theo",
                actorKind: "actor",
                provider: "openai",
                parentLayerID: "layer:ada",
                depth: 1,
                visible: false,
                itemCount: 1,
                order: 3
            ),
        ])
        ctrl.activeLayerID = "layer:me"
        ctrl.soloLayerID = nil
        return ctrl
    }
}

// MARK: - Settings Pane View (Settings > Layers)

struct SpaceLayersView: View {
    @ObservedObject var state: AppState
    @ObservedObject var controller: SpaceLayersController
    var onCompactTitleChange: ((Bool) -> Void)? = nil
    var staticSnapshot: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    init(
        state: AppState,
        controller: SpaceLayersController? = nil,
        onCompactTitleChange: ((Bool) -> Void)? = nil,
        staticSnapshot: Bool = false
    ) {
        self.state = state
        self.controller = controller ?? state.spaceLayers
        self.onCompactTitleChange = onCompactTitleChange
        self.staticSnapshot = staticSnapshot
    }

    @ViewBuilder
    private var sectionsContent: some View {
        if controller.isOffline && controller.layers.isEmpty {
            offlineEmptyCard
        } else {
            workspaceControlsSection
            stackedLayersSection
        }
    }

    var body: some View {
        Group {
            if staticSnapshot {
                VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                    SettingsPaneHeroHeader(pane: .layers)
                    sectionsContent
                }
                .padding(.horizontal, SettingsMetrics.contentHorizontalPadding)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                SettingsPaneScroll(pane: .layers, onCompactTitleChange: onCompactTitleChange) {
                    sectionsContent
                }
            }
        }
        .task {
            if !staticSnapshot && controller.layers.isEmpty && !controller.isOffline {
                await controller.refresh()
            }
        }
    }

    private var workspaceControlsSection: some View {
        let visibleCount = controller.layers.filter(\.visible).count
        let totalCount = controller.layers.count
        let subtitle: String = {
            if let note = controller.statusNote, !note.isEmpty { return note }
            if let soloID = controller.soloLayerID, let solo = controller.layers.first(where: { $0.id == soloID }) {
                return "Soloing \(solo.title) · Click Solo again to show all"
            }
            if totalCount == 0 { return "Add a layer to organize notes and callouts on screen." }
            return "\(visibleCount) of \(totalCount) \(totalCount == 1 ? "layer" : "layers") visible on screen"
        }()

        return SettingsSection(title: "Workspace") {
            SettingsRow(title: "On-screen layers", subtitle: subtitle) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(Theme.Motion.snappy) {
                            controller.isAddingLayer.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("New layer")
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize()
                    .accessibilityLabel("New layer")

                    Button {
                        controller.openDrawingToolbar()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil.and.outline")
                                .font(.system(size: 11, weight: .medium))
                            Text("Drawing tools")
                            Text("⌘⇧D")
                                .font(T.mono)
                                .foregroundStyle(P.ink3)
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .fixedSize()
                    .help("Open the Drawing and Layers toolbar (⌘⇧D)")
                    .accessibilityLabel("Open Drawing and Layers toolbar")
                }
            }

            if controller.isAddingLayer {
                newLayerFormRow
            }
        }
    }

    private var newLayerFormRow: some View {
        let isDark = colorScheme == .dark
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Layer name (for example: Review notes)", text: $controller.draftTitle)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(P.ink)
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
                    .onSubmit {
                        Task { await controller.createLayer(title: controller.draftTitle, parentLayerID: controller.draftParentID) }
                    }

                if !controller.layers.isEmpty {
                    Picker("Nest under", selection: Binding(
                        get: { controller.draftParentID ?? "" },
                        set: { controller.draftParentID = $0.isEmpty ? nil : $0 }
                    )) {
                        Text("Top level").tag("")
                        ForEach(controller.layers) { layer in
                            Text(layer.title).tag(layer.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .accessibilityLabel("Nest under layer")
                }

                Button("Add") {
                    Task { await controller.createLayer(title: controller.draftTitle, parentLayerID: controller.draftParentID) }
                }
                .buttonStyle(SecondaryButton())
                .disabled(controller.draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Cancel") {
                    withAnimation(Theme.Motion.snappy) {
                        controller.draftTitle = ""
                        controller.draftParentID = nil
                        controller.isAddingLayer = false
                    }
                }
                .buttonStyle(LinkButton(color: P.ink2))
            }
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
        .padding(.vertical, SettingsMetrics.rowVerticalPadding)
    }

    private var stackedLayersSection: some View {
        SettingsSection(title: "Stacked layers") {
            if controller.layers.isEmpty {
                VStack(spacing: 10) {
                    SettingsSidebarIconTile(symbol: "square.3.layers.3d", selected: false, size: 36)
                    Text("No layers yet")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Text("Create your first layer to organize drawings, notes, and callouts on screen.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
                .padding(.vertical, 28)
            } else {
                ForEach(controller.layers) { layer in
                    SpaceLayerItemRow(
                        layer: layer,
                        isActive: controller.activeLayerID == layer.id,
                        isSolo: controller.soloLayerID == layer.id,
                        isDimmedByOtherSolo: controller.soloLayerID != nil && controller.soloLayerID != layer.id,
                        onSelect: { controller.selectActiveLayer(layer.id) },
                        onToggleVisibility: { Task { await controller.toggleVisibility(for: layer.id) } },
                        onToggleSolo: { Task { await controller.toggleSolo(for: layer.id) } }
                    )
                }
            }
        }
    }

    private var offlineEmptyCard: some View {
        SettingsGroupCard {
            VStack(spacing: 12) {
                SettingsSidebarIconTile(symbol: "square.3.layers.3d", selected: false, size: 36)
                VStack(spacing: 4) {
                    Text("Layers are paused while offline")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Text("Connect xdive to view and manage live layers on screen, or open Drawing tools anytime.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                HStack(spacing: 8) {
                    Button("Try again") {
                        Task { await controller.refresh() }
                    }
                    .buttonStyle(SecondaryButton())

                    Button("Drawing tools (⌘⇧D)") {
                        controller.openDrawingToolbar()
                    }
                    .buttonStyle(SecondaryButton())
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
            .padding(.vertical, 34)
        }
    }
}

/// Single clean stacked layer row with depth indentation, active badge, solo toggle, and visibility eye.
struct SpaceLayerItemRow: View {
    let layer: SpaceLayerRow
    let isActive: Bool
    let isSolo: Bool
    let isDimmedByOtherSolo: Bool
    let onSelect: () -> Void
    let onToggleVisibility: () -> Void
    let onToggleSolo: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var subtitleText: String {
        let items = layer.itemCount == 1 ? "1 item" : "\(layer.itemCount) items"
        if isSolo { return "\(layer.actorName) · Solo · \(items)" }
        if !layer.visible { return "\(layer.actorName) · Hidden" }
        return "\(layer.actorName) · \(items)"
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let indent = CGFloat(layer.depth) * 18

        HStack(spacing: 10) {
            if layer.depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(P.ink3)
                    .padding(.leading, max(0, indent - 12))
                    .accessibilityHidden(true)
            }

            Button(action: onSelect) {
                HStack(spacing: 10) {
                    if let provider = layer.provider {
                        ActorIdentityStack(
                            actorId: layer.actorName,
                            size: 26,
                            status: .idle,
                            speechLevel: 0,
                            provider: provider
                        )
                    } else {
                        SettingsSidebarIconTile(
                            symbol: "square.3.layers.3d",
                            selected: isActive,
                            size: 26
                        )
                    }

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 6) {
                            Text(layer.title)
                                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                                .foregroundStyle(layer.visible && !isDimmedByOtherSolo ? P.ink : P.ink3)
                                .lineLimit(1)
                            if isActive {
                                Text("Active")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(P.ink2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                            .fill(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                                    )
                            }
                        }
                        Text(subtitleText)
                            .font(T.caption)
                            .foregroundStyle(P.ink3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Select layer \(layer.title)")
            .accessibilityAddTraits(isActive ? .isSelected : [])

            Button(action: onToggleSolo) {
                Text("Solo")
                    .font(.system(size: 11, weight: isSolo ? .semibold : .medium))
                    .foregroundStyle(isSolo ? P.ink : P.ink2)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(isSolo
                                ? (isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10))
                                : (isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .strokeBorder(isSolo ? P.hairlineStrong : P.glassBorder, lineWidth: 0.5)
                    )
            }
            .buttonStyle(TactilePressStyle())
            .help(isSolo ? "Show all layers" : "Show only this layer")
            .accessibilityLabel(isSolo ? "Un-solo \(layer.title)" : "Solo \(layer.title)")

            Button(action: onToggleVisibility) {
                Image(systemName: layer.visible ? "eye" : "eye.slash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(layer.visible ? P.ink2 : P.ink3)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(layer.visible ? Color.clear : (isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            }
            .buttonStyle(TactilePressStyle())
            .help(layer.visible ? "Hide layer" : "Show layer")
            .accessibilityLabel(layer.visible ? "Hide \(layer.title)" : "Show \(layer.title)")
        }
        .padding(.horizontal, SettingsMetrics.rowHorizontalPadding)
        .padding(.vertical, SettingsMetrics.rowVerticalPadding)
        .frame(minHeight: SettingsMetrics.rowMinHeight)
        .opacity(isDimmedByOtherSolo ? 0.55 : 1.0)
    }
}
