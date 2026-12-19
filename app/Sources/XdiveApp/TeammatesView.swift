import XdiveClient
import XdiveCore
import SwiftUI

/// Compact single-line horizontal strip of LIVE active agents (up to 6 compact chips).
/// Click any chip to focus/inspect that agent without clutter; right-click for Open in / Message / Invite / Leave / Rename.
/// Shares `ActiveActors`, `AgentOpenInPopover`, and `FocusedActorDetailStrip` directly from `XdiveClient`
/// so Menu Bar and floating on-screen actor cursors/avatars stay 100% unified.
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

    var body: some View {
        let current = strip
        if !current.visible.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                TeammatesScrollStripView(
                    visible: current.visible,
                    overflowCount: current.overflowCount,
                    connectedNames: connectedNames,
                    attentionActorID: attentionActorID,
                    focusedActorID: focusedActorID,
                    shotStatic: shotStatic,
                    hasOpenIn: onRequestOpenIn != nil || onOpenIn != nil,
                    hasMessage: onRequestMessage != nil || onSendMessage != nil,
                    hasInvite: onInvite != nil,
                    hasLeave: onLeave != nil,
                    hasRename: onRename != nil,
                    onTap: { actor in
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = (focusedActorID == actor.id) ? nil : actor.id
                        }
                    },
                    onOpenIn: { actor in
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = actor.id
                        }
                        if let onRequestOpenIn {
                            onRequestOpenIn(actor)
                        } else {
                            onLoadHarnesses?(actor)
                            localOpenInPresented = true
                        }
                    },
                    onMessage: { actor in
                        withAnimation(Theme.Motion.snappy) {
                            focusedActorID = actor.id
                        }
                        if let onRequestMessage {
                            onRequestMessage(actor)
                        } else {
                            localMessageExpanded = true
                        }
                    },
                    onInvite: { actor in onInvite?(actor) },
                    onLeave: { actor in onLeave?(actor) },
                    onRename: { actor in onRename?(actor) }
                )
                .equatable()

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

/// Isolated `Equatable` horizontal scroll strip for live agent chips.
/// Never depends on `micLevel` or transient hover states in `PopoverView`, so SwiftUI skips
/// diffing/recreating the `ScrollView(.horizontal)` during voice updates and keeps ProMotion
/// horizontal trackpad scrolling completely silky with zero offset jumps.
struct TeammatesScrollStripView: View, Equatable {
    let visible: [ActorSeen]
    let overflowCount: Int
    let connectedNames: Set<String>
    let attentionActorID: String?
    let focusedActorID: String?
    let shotStatic: Bool
    let hasOpenIn: Bool
    let hasMessage: Bool
    let hasInvite: Bool
    let hasLeave: Bool
    let hasRename: Bool
    let onTap: (ActorSeen) -> Void
    let onOpenIn: (ActorSeen) -> Void
    let onMessage: (ActorSeen) -> Void
    let onInvite: (ActorSeen) -> Void
    let onLeave: (ActorSeen) -> Void
    let onRename: (ActorSeen) -> Void

    static func == (lhs: TeammatesScrollStripView, rhs: TeammatesScrollStripView) -> Bool {
        lhs.visible == rhs.visible
            && lhs.overflowCount == rhs.overflowCount
            && lhs.connectedNames == rhs.connectedNames
            && lhs.attentionActorID == rhs.attentionActorID
            && lhs.focusedActorID == rhs.focusedActorID
            && lhs.shotStatic == rhs.shotStatic
            && lhs.hasOpenIn == rhs.hasOpenIn
            && lhs.hasMessage == rhs.hasMessage
            && lhs.hasInvite == rhs.hasInvite
            && lhs.hasLeave == rhs.hasLeave
            && lhs.hasRename == rhs.hasRename
    }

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

    private var chipRow: some View {
        HStack(spacing: 5) {
            ForEach(visible, id: \.id) { actor in
                let isOnCall = ActiveActors.isOnCall(actor, connectedNames: connectedNames)
                ActorChip(
                    actor: actor,
                    isOnCall: isOnCall,
                    speechLevel: 0,
                    needsAttention: attentionActorID == actor.id,
                    selected: focusedActorID == actor.id,
                    onTap: { onTap(actor) },
                    onOpenIn: hasOpenIn ? { onOpenIn(actor) } : nil,
                    onMessage: hasMessage ? { onMessage(actor) } : nil,
                    onInvite: (!isOnCall && hasInvite) ? { onInvite(actor) } : nil,
                    onLeave: (isOnCall && hasLeave) ? { onLeave(actor) } : nil,
                    onRename: hasRename ? { onRename(actor) } : nil
                )
            }
            if overflowCount > 0 {
                Text("+\(overflowCount)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(P.ink2)
                    .padding(.horizontal, 7)
                    .frame(height: 28)
                    .glassControlFace(elevated: false, cornerRadius: Theme.Radius.button)
                    .help("\(overflowCount) more active agents")
            }
        }
        .padding(.trailing, 14)
        .frame(height: 28)
    }

    var body: some View {
        Group {
            if shotStatic {
                // ImageRenderer skips AppKit-backed NSScrollView; mirror the exact
                // horizontal scroll viewport so static PNG captures show every chip & fade.
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .overlay(alignment: .leading) {
                        chipRow
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .clipped()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    chipRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 28)
        .mask(trailingFadeMask)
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
                            speechLevel: actor.speaking ? speechLevel : 0,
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
                        speechLevel: actor.speaking ? speechLevel : 0,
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
