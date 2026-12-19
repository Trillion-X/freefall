import XdiveClient
import XdiveCore
import SwiftUI

/// Filters and caps the actor list so the menu-bar popover only ever shows
/// live active agents (never dead historical session transcripts).
enum ActiveActors {
    /// Maximum visual chips shown in the single horizontal strip.
    static let maxVisible = 6

    struct Strip: Equatable {
        let visible: [ActorSeen]
        let overflowCount: Int
    }

    /// True when an agent is actively connected to the live xdive call (`present` / MCP / socket)
    /// rather than merely discovered passively on disk.
    static func isOnCall(_ actor: ActorSeen, connectedNames: Set<String> = []) -> Bool {
        if let explicit = actor.on_call {
            return explicit || actor.speaking
        }
        if actor.speaking || actor.id.hasPrefix("present:") {
            return true
        }
        return connectedNames.contains(actor.name)
    }

    /// True when a row looks like a cold historical transcript dump scraped from disk
    /// (not speaking, not on the call, no voice seat, not currently connected to the brain).
    static func isHistoricalTranscript(_ actor: ActorSeen, connectedNames: Set<String>) -> Bool {
        if actor.speaking { return false }
        if actor.on_call == true { return false }
        if let voice = actor.voice, !voice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if connectedNames.contains(actor.name) { return false }
        if actor.id.hasPrefix("actor:") { return true }
        return hasGenericSessionPattern(actor.name)
    }

    /// Generic "<Harness> in <folder>" naming used for unnamed disk session files.
    private static func hasGenericSessionPattern(_ name: String) -> Bool {
        guard let range = name.range(of: " in ") else { return false }
        let prefix = name[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = name[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return !prefix.isEmpty && !suffix.isEmpty
    }

    /// Compact chip label: preserves named seats ("Ada"), condenses generic
    /// "<Harness> in <project>" names to "<project>", and trims session suffixes
    /// like "Claude Code · ai-command-center" or "Antigravity · 7540c7ed" to the
    /// concise actor name ("Claude Code", "Antigravity").
    static func shortName(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: " in ") {
            let folder = trimmed[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !folder.isEmpty { return folder }
        }
        if let range = trimmed.range(of: " · ") {
            let prefix = trimmed[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !prefix.isEmpty { return prefix }
        }
        return trimmed
    }

    /// Lowercased bare provider / harness names that duplicate the overlapping provider logo
    /// and are omitted from compact chips until the actor has a real/custom name.
    private static let bareProviderLabels: Set<String> = [
        "claude", "claude code", "claude-code", "anthropic",
        "antigravity", "agy",
        "codex", "openai", "chatgpt", "chatgpt plan", "gpt",
        "gemini", "google", "google gemini", "google-gemini",
        "t3", "t3 code", "t3-code", "t3code",
        "opencode", "open-code",
        "hermes",
        "cursor", "cursor-agent",
        "windsurf", "codeium",
        "pi", "pi-agent",
        "aider",
        "goose",
        "zed", "zed-acp", "zed (acp)",
        "ollama",
        "mlx", "mlx-local", "mlx local", "apple-mlx",
        "openrouter", "open-router",
        "deepseek",
        "groq",
        "local", "lm studio", "lm-studio", "lmstudio", "on-device",
    ]

    /// True when `name` is just a bare provider/harness identifier with no custom actor name.
    static func isBareProviderName(_ name: String) -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !cleaned.isEmpty && bareProviderLabels.contains(cleaned)
    }

    /// Optional text label shown beside `[Avatar]⫘[Logo]` inside an `ActorChip`.
    /// Returns `nil` when the actor has a recognized provider logo and no custom name
    /// (bare provider/harness name such as "Claude Code", "Claude Code · ai-command-center",
    /// "Antigravity · 7540c7ed", "Codex", "T3 Code"), eliminating redundant text.
    /// Always returns the actor's real/custom name ("Neon", "Ada", "Builder") or falls back
    /// to `shortName` when no official provider logo exists.
    static func chipLabel(for actor: ActorSeen) -> String? {
        let short = shortName(for: actor.name)
        guard !short.isEmpty else { return nil }

        guard let slug = provider(for: actor),
              let brand = ProviderBrand.resolve(slug),
              brand != .custom,
              brand.assetName != nil else {
            return short
        }

        if isBareProviderName(short) {
            return nil
        }

        let trimmed = actor.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: " in ") {
            let prefix = String(trimmed[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if isBareProviderName(prefix) {
                return nil
            }
        }

        return short
    }

    /// Resolves the avatar status ring state for an actor.
    /// Agents actively ON the call (`on_call == true`) always show a crisp active emerald/speaking ring,
    /// while disk-only processes (`on_call == false`) show a calm idle ring until they join the call.
    static func status(for actor: ActorSeen, needsAttention: Bool = false) -> ActorAvatarStatus {
        if actor.speaking { return .speaking }
        if needsAttention { return .needsYou }
        if let explicitOnCall = actor.on_call {
            return explicitOnCall ? .working : .idle
        }
        if let work = actor.working_on, !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .working
        }
        return .idle
    }

    /// Unmistakable call status copy for the selected agent detail strip.
    static func callStatusLabel(for actor: ActorSeen, connectedNames: Set<String> = []) -> String {
        isOnCall(actor, connectedNames: connectedNames) ? "On the call" : "Not on call yet"
    }

    /// Resolves the provider/harness slug for an actor (explicit `actor.provider`,
    /// else inferred from `actor.id` or `actor.name`).
    static func provider(for actor: ActorSeen, fallback: String? = nil) -> String? {
        if let brand = ProviderBrand.infer(actorId: actor.id, actorName: actor.name, explicitProvider: actor.provider) {
            return brand.rawValue
        }
        if let fallback, let brand = ProviderBrand.resolve(fallback) {
            return brand.rawValue
        }
        return nil
    }

    /// Returns at most `limit` live active actors: speaking first, then agents ON the call,
    /// then active disk work, deduplicated by id and display name so the strip stays calm and single-line.
    static func strip(from actors: [ActorSeen],
                      connectedNames: Set<String> = [],
                      limit: Int = maxVisible) -> Strip {
        let live = actors.filter { !isHistoricalTranscript($0, connectedNames: connectedNames) }
        guard !live.isEmpty, limit > 0 else { return Strip(visible: [], overflowCount: 0) }

        let ranked = live.enumerated().sorted { lhs, rhs in
            let lp = priority(lhs.element, connectedNames: connectedNames)
            let rp = priority(rhs.element, connectedNames: connectedNames)
            return lp != rp ? lp < rp : lhs.offset < rhs.offset
        }.map(\.element)

        var seenIDs = Set<String>()
        var seenNames = Set<String>()
        var unique: [ActorSeen] = []
        for actor in ranked {
            guard seenIDs.insert(actor.id).inserted else { continue }
            let key = shortName(for: actor.name).lowercased()
            if !actor.speaking && !seenNames.insert(key).inserted { continue }
            seenNames.insert(key)
            unique.append(actor)
        }

        let capped = Array(unique.prefix(limit))
        return Strip(visible: capped, overflowCount: max(0, unique.count - capped.count))
    }

    private static func priority(_ actor: ActorSeen, connectedNames: Set<String>) -> Int {
        if actor.speaking { return 0 }
        if isOnCall(actor, connectedNames: connectedNames) { return 1 }
        if let work = actor.working_on, !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return 2 }
        return 3
    }
}

/// Reusable scrollable popover listing ONLY harnesses actually installed on this Mac,
/// each with its official `ProviderLogoView` and the actor's live host harness pinned first.
/// Designed so both Menu Bar `TeammatesView` and floating on-screen actor avatars can share it.
struct AgentOpenInPopover: View {
    let actorName: String
    let harnesses: [InstalledHarnessItem]
    var loading: Bool = false
    let onSelect: (InstalledHarnessItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Open \(ActiveActors.shortName(for: actorName)) in")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(P.ink2)
                .padding(.horizontal, 8)
                .padding(.top, 2)

            if loading && harnesses.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking installed apps…")
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            } else if harnesses.isEmpty {
                Text("No installed harnesses found")
                    .font(T.caption)
                    .foregroundStyle(P.ink3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(harnesses) { item in
                            HarnessPickerRow(item: item) {
                                onSelect(item)
                            }
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
        .padding(8)
        .frame(width: 214)
    }
}

private struct HarnessPickerRow: View {
    let item: InstalledHarnessItem
    let action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ProviderLogoView(provider: item.provider, size: 15)
                    .frame(width: 16, height: 16)
                Text(item.name)
                    .font(.system(size: 12, weight: item.is_host ? .semibold : .medium))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if item.is_host {
                    Text("Live")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(P.landed)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(P.landedSoft)
                        )
                } else if item.launch_kind == "terminal" {
                    Text("CLI")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(P.ink3)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(hovered ? P.glassHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .accessibilityLabel("Open in \(item.name)")
    }
}

/// Reusable compact detail strip for a selected agent:
/// - Unmistakable **`On the call`** (emerald dot + `Leave`) vs **`Not on call yet`** (muted dot + 1-click `Invite`)
/// - **`Open in ⌄`** button presenting the scrollable `AgentOpenInPopover`
/// - Optional **`Message`** toggle revealing a single-line inline composer (`actor_steer`) with zero clutter when collapsed
struct FocusedActorDetailStrip: View {
    let actor: ActorSeen
    var connectedNames: Set<String> = []
    var installedHarnesses: [InstalledHarnessItem] = []
    var loadingHarnesses: Bool = false
    var inviteCopied: Bool = false
    @Binding var openInPresented: Bool
    @Binding var messageExpanded: Bool
    var onLoadHarnesses: (() -> Void)? = nil
    var onOpenIn: ((ActorSeen, InstalledHarnessItem) -> Void)? = nil
    var onSendMessage: ((ActorSeen, String) async -> Bool)? = nil
    var onInvite: ((ActorSeen) -> Void)? = nil
    var onLeave: ((ActorSeen) -> Void)? = nil
    var onRename: ((ActorSeen) -> Void)? = nil

    @ViewState private var messageDraft: String = ""
    @ViewState private var sending: Bool = false
    @ViewState private var sentNotice: Bool = false
    @ViewState private var openInHovered: Bool = false
    @ViewState private var msgHovered: Bool = false
    @ViewState private var callActionHovered: Bool = false

    private var onCall: Bool {
        ActiveActors.isOnCall(actor, connectedNames: connectedNames)
    }

    private var shortName: String {
        ActiveActors.shortName(for: actor.name)
    }

    private func submitMessage() {
        let trimmed = messageDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sending, let onSendMessage else { return }
        sending = true
        let target = actor
        Task { @MainActor in
            let ok = await onSendMessage(target, trimmed)
            sending = false
            if ok {
                messageDraft = ""
                sentNotice = true
                try? await Task.sleep(for: .milliseconds(1500))
                sentNotice = false
                withAnimation(Theme.Motion.snappy) {
                    messageExpanded = false
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(onCall ? P.landed : P.ink3.opacity(0.65))
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(shortName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        Text("·")
                            .font(.system(size: 10.5))
                            .foregroundStyle(P.ink3)
                        Text(ActiveActors.callStatusLabel(for: actor, connectedNames: connectedNames))
                            .font(.system(size: 10.5, weight: onCall ? .semibold : .medium))
                            .foregroundStyle(onCall ? P.landed : P.ink3)
                            .lineLimit(1)
                    }
                    if let work = actor.working_on?.trimmingCharacters(in: .whitespacesAndNewlines), !work.isEmpty {
                        Text(work)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .layoutPriority(0)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    if onOpenIn != nil {
                        Button {
                            onLoadHarnesses?()
                            openInPresented.toggle()
                        } label: {
                            HStack(spacing: 3) {
                                Text("Open in")
                                    .font(.system(size: 10.5, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                            .foregroundStyle(openInPresented || openInHovered ? P.ink : P.ink2)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .glassControlFace(elevated: openInPresented, hovered: openInHovered, cornerRadius: Theme.Radius.chip)
                        }
                        .buttonStyle(TactilePressStyle())
                        .onHover { openInHovered = $0 }
                        .popover(isPresented: $openInPresented, arrowEdge: .bottom) {
                            AgentOpenInPopover(
                                actorName: actor.name,
                                harnesses: installedHarnesses,
                                loading: loadingHarnesses
                            ) { chosen in
                                openInPresented = false
                                onOpenIn?(actor, chosen)
                            }
                        }
                        .help("Open \(shortName) in an installed app or terminal")
                        .accessibilityLabel("Open \(shortName) in")
                    }

                    if onSendMessage != nil {
                        Button {
                            withAnimation(Theme.Motion.snappy) {
                                messageExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: sentNotice ? "checkmark" : "bubble.left")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(sentNotice ? P.landed : (messageExpanded || msgHovered ? P.ink : P.ink2))
                                .frame(width: 24, height: 22)
                                .glassControlFace(elevated: messageExpanded, hovered: msgHovered, cornerRadius: Theme.Radius.chip)
                        }
                        .buttonStyle(TactilePressStyle())
                        .onHover { msgHovered = $0 }
                        .help("Message \(shortName)")
                        .accessibilityLabel("Message \(shortName)")
                    }

                    if onCall {
                        if let onLeave {
                            Button {
                                onLeave(actor)
                            } label: {
                                Text("Leave")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(callActionHovered ? P.cutaway : P.ink2)
                                    .padding(.horizontal, 7)
                                    .frame(height: 22)
                                    .glassControlFace(elevated: false, hovered: callActionHovered, cornerRadius: Theme.Radius.chip)
                            }
                            .buttonStyle(TactilePressStyle())
                            .onHover { callActionHovered = $0 }
                            .help("Disconnect \(shortName) from this live call")
                            .accessibilityLabel("Leave call for \(shortName)")
                        } else if let onRename {
                            Button("Rename") { onRename(actor) }
                                .buttonStyle(LinkButton(color: P.ink2))
                                .help("Rename \(actor.name)")
                        }
                    } else if let onInvite {
                        Button {
                            onInvite(actor)
                        } label: {
                            HStack(spacing: 3) {
                                if inviteCopied {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                Text(inviteCopied ? "Copied invite" : "Invite")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(inviteCopied ? P.landed : P.ink)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .buttonFace(primary: false, pressed: false, cornerRadius: Theme.Radius.chip)
                        }
                        .buttonStyle(TactilePressStyle())
                        .help("Copy 1-line call invite and attach installed harnesses")
                        .accessibilityLabel(inviteCopied ? "Copied invite" : "Invite \(shortName) to call")
                    }
                }
                .fixedSize()
                .layoutPriority(1)
            }

            if messageExpanded, onSendMessage != nil {
                HStack(spacing: 6) {
                    TextField("Message \(shortName)…", text: $messageDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(P.ink)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .fill(P.surface.opacity(0.65))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .strokeBorder(P.glassBorder, lineWidth: 0.5)
                        )
                        .onSubmit(submitMessage)
                        .disabled(sending)

                    Button(action: submitMessage) {
                        Text(sending ? "…" : (sentNotice ? "Sent" : "Send"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(sentNotice ? P.landed : P.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .buttonFace(primary: false, pressed: false, cornerRadius: Theme.Radius.chip)
                    }
                    .buttonStyle(TactilePressStyle())
                    .disabled(sending || messageDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send message to \(shortName)")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(P.glassWell))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                .strokeBorder(onCall ? P.landed.opacity(0.28) : P.glassBorder, lineWidth: 0.5)
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Compact single-line horizontal strip of LIVE active agents (up to 6 compact chips).
/// Click any chip to focus/inspect that agent without clutter; right-click for Open in / Message / Invite / Leave / Rename.
struct TeammatesView: View {
    let actors: [ActorSeen]
    var connectedNames: Set<String> = []
    var speechLevel: Double = 0
    var attentionActorID: String? = nil
    @Binding var focusedActorID: String?
    var showFocusedDetail: Bool = true
    var installedHarnesses: [InstalledHarnessItem] = []
    var loadingHarnesses: Bool = false
    var inviteCopied: Bool = false
    var onLoadHarnesses: ((ActorSeen) -> Void)? = nil
    var onOpenIn: ((ActorSeen, InstalledHarnessItem) -> Void)? = nil
    var onSendMessage: ((ActorSeen, String) async -> Bool)? = nil
    var onInvite: ((ActorSeen) -> Void)? = nil
    var onLeave: ((ActorSeen) -> Void)? = nil
    var onRename: ((ActorSeen) -> Void)? = nil
    var onRequestOpenIn: ((ActorSeen) -> Void)? = nil
    var onRequestMessage: ((ActorSeen) -> Void)? = nil
    @ViewState private var localOpenInPresented = false
    @ViewState private var localMessageExpanded = false
    @Environment(\.popoverShotStatic) private var shotStatic

    init(
        actors: [ActorSeen],
        connectedNames: Set<String> = [],
        speechLevel: Double = 0,
        attentionActorID: String? = nil,
        focusedActorID: Binding<String?> = .constant(nil),
        showFocusedDetail: Bool = true,
        installedHarnesses: [InstalledHarnessItem] = [],
        loadingHarnesses: Bool = false,
        inviteCopied: Bool = false,
        onLoadHarnesses: ((ActorSeen) -> Void)? = nil,
        onOpenIn: ((ActorSeen, InstalledHarnessItem) -> Void)? = nil,
        onSendMessage: ((ActorSeen, String) async -> Bool)? = nil,
        onInvite: ((ActorSeen) -> Void)? = nil,
        onLeave: ((ActorSeen) -> Void)? = nil,
        onRename: ((ActorSeen) -> Void)? = nil,
        onRequestOpenIn: ((ActorSeen) -> Void)? = nil,
        onRequestMessage: ((ActorSeen) -> Void)? = nil
    ) {
        self.actors = actors
        self.connectedNames = connectedNames
        self.speechLevel = speechLevel
        self.attentionActorID = attentionActorID
        self._focusedActorID = focusedActorID
        self.showFocusedDetail = showFocusedDetail
        self.installedHarnesses = installedHarnesses
        self.loadingHarnesses = loadingHarnesses
        self.inviteCopied = inviteCopied
        self.onLoadHarnesses = onLoadHarnesses
        self.onOpenIn = onOpenIn
        self.onSendMessage = onSendMessage
        self.onInvite = onInvite
        self.onLeave = onLeave
        self.onRename = onRename
        self.onRequestOpenIn = onRequestOpenIn
        self.onRequestMessage = onRequestMessage
    }

    private var strip: ActiveActors.Strip {
        ActiveActors.strip(from: actors, connectedNames: connectedNames)
    }

    private var focusedActor: ActorSeen? {
        guard let id = focusedActorID else { return nil }
        return strip.visible.first { $0.id == id }
    }

    /// Subtle trailing fade signaling horizontal scrollability when chips extend
    /// beyond the footer's available width (leaves short strips untouched).
    private var trailingFadeMask: some View {
        HStack(spacing: 0) {
            Color.black
            LinearGradient(
                colors: [Color.black, Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 18)
        }
    }

    @ViewBuilder
    private func chipStrip(_ current: ActiveActors.Strip) -> some View {
        HStack(spacing: 5) {
            ForEach(current.visible) { actor in
                let isOnCall = ActiveActors.isOnCall(actor, connectedNames: connectedNames)
                ActorChip(
                    actor: actor,
                    isOnCall: isOnCall,
                    speechLevel: speechLevel,
                    needsAttention: attentionActorID == actor.id,
                    selected: focusedActorID == actor.id,
                    onTap: {
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = (focusedActorID == actor.id) ? nil : actor.id
                        }
                    },
                    onOpenIn: (onRequestOpenIn != nil || onOpenIn != nil) ? {
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = actor.id
                        }
                        if let onRequestOpenIn {
                            onRequestOpenIn(actor)
                        } else {
                            onLoadHarnesses?(actor)
                            localOpenInPresented = true
                        }
                    } : nil,
                    onMessage: (onRequestMessage != nil || onSendMessage != nil) ? {
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = actor.id
                        }
                        if let onRequestMessage {
                            onRequestMessage(actor)
                        } else {
                            localMessageExpanded = true
                        }
                    } : nil,
                    onInvite: (!isOnCall && onInvite != nil) ? { onInvite?(actor) } : nil,
                    onLeave: (isOnCall && onLeave != nil) ? { onLeave?(actor) } : nil,
                    onRename: onRename.map { cb in { cb(actor) } }
                )
            }
            if current.overflowCount > 0 {
                Text("+\(current.overflowCount)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 7)
                    .frame(height: 28)
                    .glassControlFace(elevated: false, cornerRadius: Theme.Radius.button)
                    .help("\(current.overflowCount) more active agents")
            }
        }
        .padding(.trailing, 14)
        .frame(height: 28)
    }

    var body: some View {
        let current = strip
        if !current.visible.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if shotStatic {
                        // ImageRenderer skips AppKit-backed NSScrollView; mirror the exact
                        // horizontal scroll viewport so static PNG captures show every chip & fade.
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .overlay(alignment: .leading) {
                                chipStrip(current)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .clipped()
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            chipStrip(current)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(height: 28)
                .mask(trailingFadeMask)

                if showFocusedDetail, let selected = focusedActor {
                    FocusedActorDetailStrip(
                        actor: selected,
                        connectedNames: connectedNames,
                        installedHarnesses: installedHarnesses,
                        loadingHarnesses: loadingHarnesses,
                        inviteCopied: inviteCopied,
                        openInPresented: $localOpenInPresented,
                        messageExpanded: $localMessageExpanded,
                        onLoadHarnesses: { onLoadHarnesses?(selected) },
                        onOpenIn: onOpenIn,
                        onSendMessage: onSendMessage,
                        onInvite: onInvite,
                        onLeave: onLeave,
                        onRename: onRename
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Active agents")
        }
    }
}

/// One live agent chip: horizontally level equal-size `[Avatar(statusRing)]⫘[ModelLogo]` stack
/// with optional custom name on a restrained concentric glass chip (zero floating status dots
/// and zero redundant provider text on unnamed harness chips).
private struct ActorChip: View {
    let actor: ActorSeen
    var isOnCall: Bool = false
    var speechLevel: Double = 0
    var needsAttention = false
    var selected = false
    var onTap: () -> Void = {}
    var onOpenIn: (() -> Void)? = nil
    var onMessage: (() -> Void)? = nil
    var onInvite: (() -> Void)? = nil
    var onLeave: (() -> Void)? = nil
    var onRename: (() -> Void)? = nil
    @ViewState private var hovered = false

    private var isWorking: Bool {
        guard let work = actor.working_on else { return false }
        return !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayName: String { ActiveActors.shortName(for: actor.name) }
    private var chipLabel: String? { ActiveActors.chipLabel(for: actor) }
    private var resolvedProvider: String? { ActiveActors.provider(for: actor) }
    private var actorStatus: ActorAvatarStatus {
        ActiveActors.status(for: actor, needsAttention: needsAttention)
    }

    private var tooltip: String {
        let brandSuffix = resolvedProvider.flatMap { ProviderBrand.resolve($0)?.displayName }.map { " (\($0))" } ?? ""
        let callTag = actor.speaking ? "speaking" : (isOnCall ? "on the call" : "not on call yet")
        if let work = actor.working_on?.trimmingCharacters(in: .whitespacesAndNewlines), !work.isEmpty {
            return "\(actor.name)\(brandSuffix) (\(callTag)) — \(work)"
        }
        return "\(actor.name)\(brandSuffix) (\(callTag))"
    }

    var body: some View {
        let isRaised = selected || actor.speaking || needsAttention || isOnCall
        return Button(action: onTap) {
            Group {
                if let label = chipLabel {
                    HStack(spacing: 6) {
                        ActorIdentityStack(
                            actorId: displayName,
                            size: 22,
                            status: actorStatus,
                            speechLevel: speechLevel,
                            provider: resolvedProvider
                        )

                        Text(label)
                            .font(.system(size: 11.5, weight: isRaised ? .semibold : .medium))
                            .foregroundStyle(isRaised ? P.ink : P.ink2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 110, alignment: .leading)
                    }
                    .padding(.leading, 4)
                    .padding(.trailing, 9)
                } else {
                    ActorIdentityStack(
                        actorId: displayName,
                        size: 22,
                        status: actorStatus,
                        speechLevel: speechLevel,
                        provider: resolvedProvider
                    )
                    .padding(.horizontal, 5)
                }
            }
            .frame(height: 28)
            .glassControlFace(elevated: isRaised, hovered: hovered, cornerRadius: Theme.Radius.button)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .contextMenu {
            if let onOpenIn {
                Button {
                    onOpenIn()
                } label: {
                    Label("Open in…", systemImage: "arrow.up.forward.app")
                }
            }
            if let onMessage {
                Button {
                    onMessage()
                } label: {
                    Label("Message \(displayName)…", systemImage: "bubble.left")
                }
            }
            if let onInvite {
                Button {
                    onInvite()
                } label: {
                    Label("Invite to call", systemImage: "person.badge.plus")
                }
            }
            if let onLeave {
                Button(role: .destructive) {
                    onLeave()
                } label: {
                    Label("Leave call", systemImage: "phone.down")
                }
            }
            if let onRename {
                Divider()
                Button {
                    onRename()
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }
            }
        }
        .help(tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(actor.name)
        .accessibilityValue(
            actor.speaking ? "speaking"
                : (needsAttention ? "needs approval"
                    : (isOnCall ? "on the call" : (isWorking ? "not on call yet, working" : "not on call yet")))
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
