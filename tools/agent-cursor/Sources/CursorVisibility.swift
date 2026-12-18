// N × N cursor visibility filter: show/hide one actor, a group, all, none, or time-windowed (`until`).
// Hidden actors continue updating their live positions & state silently so turning visibility back ON
// immediately reveals them at their live coordinates.
import Foundation

enum VisibilityMode: String, Decodable, Equatable {
    case all
    case none
    case only
    case hide
    case show
}

struct VisibilityPolicy: Equatable {
    /// When `onlyMode` is true, only `allowedActors` / `allowedGroups` are visible (minus any hidden sets).
    /// When `onlyMode` is false and `defaultVisible` is true, everyone is visible except `hiddenActors` / `hiddenGroups`.
    /// When `onlyMode` is false and `defaultVisible` is false, nobody is visible unless added to `allowedActors` / `allowedGroups`.
    var defaultVisible: Bool = true
    var onlyMode: Bool = false
    var allowedActors: Set<String> = []
    var allowedGroups: Set<String> = []
    var hiddenActors: Set<String> = []
    var hiddenGroups: Set<String> = []

    static let showAll = VisibilityPolicy()

    mutating func apply(mode: VisibilityMode, actors: Set<String>, groups: Set<String>) {
        switch mode {
        case .all:
            defaultVisible = true
            onlyMode = false
            allowedActors.removeAll()
            allowedGroups.removeAll()
            hiddenActors.removeAll()
            hiddenGroups.removeAll()
        case .none:
            defaultVisible = false
            onlyMode = false
            allowedActors.removeAll()
            allowedGroups.removeAll()
            hiddenActors.removeAll()
            hiddenGroups.removeAll()
        case .only:
            defaultVisible = false
            onlyMode = true
            allowedActors = actors
            allowedGroups = groups
            hiddenActors.removeAll()
            hiddenGroups.removeAll()
        case .hide:
            if actors.isEmpty && groups.isEmpty {
                apply(mode: .none, actors: [], groups: [])
            } else {
                hiddenActors.formUnion(actors)
                hiddenGroups.formUnion(groups)
                allowedActors.subtract(actors)
                allowedGroups.subtract(groups)
            }
        case .show:
            if actors.isEmpty && groups.isEmpty {
                apply(mode: .all, actors: [], groups: [])
            } else {
                hiddenActors.subtract(actors)
                hiddenGroups.subtract(groups)
                if onlyMode || !defaultVisible {
                    allowedActors.formUnion(actors)
                    allowedGroups.formUnion(groups)
                }
            }
        }
    }

    func isVisible(actor: String, groups: Set<String>) -> Bool {
        let explicitlyHidden = hiddenActors.contains(actor) || !groups.isDisjoint(with: hiddenGroups)
        if explicitlyHidden {
            return false
        }
        if onlyMode || !defaultVisible {
            return allowedActors.contains(actor) || !groups.isDisjoint(with: allowedGroups)
        }
        return true
    }
}

final class VisibilityFilter {
    private struct TimedRule {
        let id: UUID
        let policy: VisibilityPolicy
        let until: TimeInterval
    }

    private var basePolicy: VisibilityPolicy = .showAll
    private var timedRules: [TimedRule] = []

    /// Updates the filter. Returns the earliest future expiration timestamp if any timed rule is active.
    @discardableResult
    func update(
        mode: VisibilityMode,
        actors: [String]?,
        groups: [String]?,
        until: TimeInterval?,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> TimeInterval? {
        pruneExpired(at: now)
        let actorSet = Set((actors ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        let groupSet = Set((groups ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })

        if let until {
            guard until > now else {
                return nextExpiration(at: now)
            }
            var snapshot: VisibilityPolicy
            switch mode {
            case .all, .none, .only:
                snapshot = .showAll
            case .hide, .show:
                snapshot = effectivePolicy(at: now)
            }
            snapshot.apply(mode: mode, actors: actorSet, groups: groupSet)
            timedRules.append(TimedRule(id: UUID(), policy: snapshot, until: until))
            return nextExpiration(at: now)
        } else {
            timedRules.removeAll()
            basePolicy.apply(mode: mode, actors: actorSet, groups: groupSet)
            return nil
        }
    }

    /// Removes expired timed rules. Returns `true` if any rule expired.
    @discardableResult
    func pruneExpired(at now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        let before = timedRules.count
        timedRules.removeAll { $0.until <= now }
        return timedRules.count != before
    }

    func nextExpiration(at now: TimeInterval = Date().timeIntervalSince1970) -> TimeInterval? {
        timedRules.map(\.until).filter { $0 > now }.min()
    }

    func effectivePolicy(at now: TimeInterval = Date().timeIntervalSince1970) -> VisibilityPolicy {
        if let active = timedRules.last(where: { $0.until > now }) {
            return active.policy
        }
        return basePolicy
    }

    func isVisible(actor: String, groups: Set<String>, at now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        effectivePolicy(at: now).isVisible(actor: actor, groups: groups)
    }
}
