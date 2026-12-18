import XdiveClient
import XdiveCore
import SwiftUI

/// Filters and caps the actor list so the menu-bar popover only ever shows
/// live active agents (never dead historical session transcripts).
enum ActiveActors {
    /// Maximum visual chips shown in the single horizontal strip.
    static let maxVisible = 4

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

    /// Compact chip label: preserves named seats ("Ada") and condenses generic
    /// "<Harness> in <project>" names to "<project>".
    static func shortName(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: " in ") {
            let folder = trimmed[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !folder.isEmpty { return folder }
        }
        return trimmed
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

/// Compact single-line horizontal strip of LIVE active agents (max 4 chips).
/// Click any chip to focus/inspect that agent's current activity without clutter.
struct TeammatesView: View {
    let actors: [ActorSeen]
    var connectedNames: Set<String> = []
    @State private var focusedActorID: String?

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
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(current.visible) { actor in
                        ActorChip(
                            actor: actor,
                            selected: focusedActorID == actor.id,
                            onTap: {
                                withAnimation(Theme.Motion.snappy) {
                                    focusedActorID = (focusedActorID == actor.id) ? nil : actor.id
                                }
                            }
                        )
                    }
                    if current.overflowCount > 0 {
                        Text("+\(current.overflowCount)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(P.ink2)
                            .padding(.horizontal, 7)
                            .frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(P.glassWell))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
                            .help("\(current.overflowCount) more active agents")
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 26)

                if let selected = focusedActor,
                   let work = selected.working_on?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !work.isEmpty {
                    HStack(spacing: 6) {
                        Text(ActiveActors.shortName(for: selected.name))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.ink)
                        Text("·")
                            .font(T.caption)
                            .foregroundStyle(P.ink3)
                        Text(work)
                            .font(T.caption)
                            .foregroundStyle(P.ink2)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(P.glassWell))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Active agents")
        }
    }
}

/// One live agent chip: status dot + short name on restrained concentric glass chip.
private struct ActorChip: View {
    let actor: ActorSeen
    var selected = false
    var onTap: () -> Void = {}
    @State private var pulse = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isWorking: Bool {
        guard let work = actor.working_on else { return false }
        return !work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var dotColor: Color {
        if actor.speaking { return P.canopy }
        return isWorking ? P.landed : P.ink3
    }

    private var displayName: String { ActiveActors.shortName(for: actor.name) }

    private var tooltip: String {
        if let work = actor.working_on?.trimmingCharacters(in: .whitespacesAndNewlines), !work.isEmpty {
            return actor.speaking ? "\(actor.name) (speaking) — \(work)" : "\(actor.name) — \(work)"
        }
        return actor.speaking ? "\(actor.name) (speaking)" : actor.name
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        let fill: Color = selected
            ? P.glassElevated
            : (actor.speaking ? P.canopySoft : (hovered ? P.glassHover : P.glassWell))
        let stroke: Color = selected
            ? P.hairlineStrong
            : (actor.speaking ? P.canopy.opacity(0.32) : P.glassBorder)

        return Button(action: onTap) {
            HStack(spacing: 6) {
                ZStack {
                    if actor.speaking && !reduceMotion {
                        Circle()
                            .fill(P.canopy.opacity(pulse ? 0.0 : 0.36))
                            .frame(width: 6, height: 6)
                            .scaleEffect(pulse ? 2.0 : 1.0)
                            .animation(.easeOut(duration: 1.2).repeatForever(autoreverses: false), value: pulse)
                    }
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

                Text(displayName)
                    .font(.system(size: 11.5, weight: actor.speaking || selected ? .semibold : .medium))
                    .foregroundStyle(actor.speaking || selected ? P.ink : P.ink2)
                    .lineLimit(1)
            }
            .padding(.leading, 8)
            .padding(.trailing, 9)
            .frame(height: 26)
            .background(shape.fill(fill))
            .overlay(shape.stroke(stroke, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .onAppear { if actor.speaking { pulse = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(actor.name)
        .accessibilityValue(actor.speaking ? "speaking" : (isWorking ? "working" : "ready"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
