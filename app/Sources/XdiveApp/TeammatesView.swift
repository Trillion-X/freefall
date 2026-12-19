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

    /// True when a row looks like a cold historical transcript dump scraped from disk
    /// (not speaking, no voice seat, not currently connected to the brain).
    static func isHistoricalTranscript(_ actor: ActorSeen, connectedNames: Set<String>) -> Bool {
        if actor.speaking { return false }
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
    static func status(for actor: ActorSeen, needsAttention: Bool = false) -> ActorAvatarStatus {
        if actor.speaking { return .speaking }
        if needsAttention { return .needsYou }
        if let work = actor.working_on, !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .working
        }
        return .idle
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

    /// Returns at most `limit` live active actors: speaking first, then active work,
    /// deduplicated by id and display name so the strip stays calm and single-line.
    static func strip(from actors: [ActorSeen],
                      connectedNames: Set<String> = [],
                      limit: Int = maxVisible) -> Strip {
        let live = actors.filter { !isHistoricalTranscript($0, connectedNames: connectedNames) }
        guard !live.isEmpty, limit > 0 else { return Strip(visible: [], overflowCount: 0) }

        let ranked = live.enumerated().sorted { lhs, rhs in
            let lp = priority(lhs.element)
            let rp = priority(rhs.element)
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

    private static func priority(_ actor: ActorSeen) -> Int {
        if actor.speaking { return 0 }
        if let work = actor.working_on, !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return 1 }
        return 2
    }
}

/// Compact single-line horizontal strip of LIVE active agents (up to 6 compact chips).
/// Click any chip to focus/inspect that agent without clutter; right-click to rename.
struct TeammatesView: View {
    let actors: [ActorSeen]
    var connectedNames: Set<String> = []
    var speechLevel: Double = 0
    var attentionActorID: String? = nil
    @Binding var focusedActorID: String?
    var showFocusedDetail: Bool = true
    var onRename: ((ActorSeen) -> Void)? = nil
    @Environment(\.popoverShotStatic) private var shotStatic

    init(
        actors: [ActorSeen],
        connectedNames: Set<String> = [],
        speechLevel: Double = 0,
        attentionActorID: String? = nil,
        focusedActorID: Binding<String?> = .constant(nil),
        showFocusedDetail: Bool = true,
        onRename: ((ActorSeen) -> Void)? = nil
    ) {
        self.actors = actors
        self.connectedNames = connectedNames
        self.speechLevel = speechLevel
        self.attentionActorID = attentionActorID
        self._focusedActorID = focusedActorID
        self.showFocusedDetail = showFocusedDetail
        self.onRename = onRename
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
                ActorChip(
                    actor: actor,
                    speechLevel: speechLevel,
                    needsAttention: attentionActorID == actor.id,
                    selected: focusedActorID == actor.id,
                    onTap: {
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = (focusedActorID == actor.id) ? nil : actor.id
                        }
                    },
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
                    let work = selected.working_on?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let providerLabel = ActiveActors.provider(for: selected).flatMap { ProviderBrand.resolve($0)?.displayName }
                    HStack(spacing: 6) {
                        Text(ActiveActors.shortName(for: selected.name))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.ink)
                        if let providerLabel {
                            Text(providerLabel)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(P.ink3)
                        }
                        if let work, !work.isEmpty {
                            Text("·")
                                .font(T.caption)
                                .foregroundStyle(P.ink3)
                            Text(work)
                                .font(T.caption)
                                .foregroundStyle(P.ink2)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let onRename {
                            Button("Rename") { onRename(selected) }
                                .buttonStyle(LinkButton(color: P.ink2))
                                .help("Rename \(selected.name)")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(P.glassWell))
                    .transition(.opacity.combined(with: .move(edge: .top)))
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
    var speechLevel: Double = 0
    var needsAttention = false
    var selected = false
    var onTap: () -> Void = {}
    var onRename: (() -> Void)? = nil
    @State private var hovered = false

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
        if let work = actor.working_on?.trimmingCharacters(in: .whitespacesAndNewlines), !work.isEmpty {
            return actor.speaking ? "\(actor.name)\(brandSuffix) (speaking) — \(work)" : "\(actor.name)\(brandSuffix) — \(work)"
        }
        return actor.speaking ? "\(actor.name)\(brandSuffix) (speaking)" : "\(actor.name)\(brandSuffix)"
    }

    var body: some View {
        let isRaised = selected || actor.speaking || needsAttention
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
            if let onRename {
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
        .accessibilityValue(actor.speaking ? "speaking" : (needsAttention ? "needs approval" : (isWorking ? "working" : "ready")))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
