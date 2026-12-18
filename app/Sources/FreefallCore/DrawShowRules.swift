import Foundation

/// Show rules for AI drawings: data, not code (the Workshop show-rules owner,
/// tools/ui/show/show-rules, subject `control`).
///
/// A drawing is governed by two declared controls:
///   `drawing.seat.<seat>`    the AI that drew it (its seat)
///   `drawing.layer.<path>`   its layer, a dotted path (`room.agents.review`)
///
/// As in the owner's `controlWithin`, `a.b.c` sits inside `a`, `a.b` and `a.b.c`,
/// so a rule on a layer reaches every layer nested under it, to any depth.
/// Within one path the nearest explicit rule wins, so a child can show what
/// its parent hides. A seat and a layer are resolved separately and combined:
/// hidden if either hides, opacity multiplies, who-can-draw and region must
/// both allow the drawing.
public struct DrawShowRule: Codable, Equatable, Sendable {
    public var control: String
    /// nil = not decided here (the nearest explicit rule above decides).
    public var hidden: Bool?
    public var opacity: Double?
    /// Seats allowed to draw in this layer; nil = not decided here.
    public var who: [String]?
    /// [x, y, w, h] in global points; a drawing's anchor must be inside. nil = not decided here.
    public var region: [Double]?

    public init(control: String, hidden: Bool? = nil, opacity: Double? = nil, who: [String]? = nil, region: [Double]? = nil) {
        self.control = control
        self.hidden = hidden
        self.opacity = opacity
        self.who = who
        self.region = region
    }
}

public struct DrawShowRules: Codable, Equatable, Sendable {
    public var rules: [DrawShowRule] = []
    /// Label each drawing with the seat that drew it.
    public var labels: Bool = false

    public init(rules: [DrawShowRule] = [], labels: Bool = false) {
        self.rules = rules
        self.labels = labels
    }

    public static let empty = DrawShowRules()

    public static let seatPrefix = "drawing.seat", layerPrefix = "drawing.layer"

    /// `a.b.c` -> [`a`, `a.b`, `a.b.c`] (the owner's controlWithin).
    public static func within(_ control: String) -> [String] {
        var out: [String] = []
        var acc = ""
        for part in control.split(separator: ".") {
            acc = acc.isEmpty ? String(part) : acc + "." + part
            out.append(acc)
        }
        return out
    }

    /// Layer names: dotted parts, each 1-24 letters, digits, - or _.
    public static func validLayer(_ s: String) -> Bool {
        s.range(of: #"^[a-z0-9_-]{1,24}(\.[a-z0-9_-]{1,24})*$"#, options: .regularExpression) != nil
    }

    public static func validSeat(_ s: String) -> Bool {
        s.range(of: #"^[a-z0-9_-]{1,24}$"#, options: .regularExpression) != nil
    }

    /// Control paths a drawing sits under, deepest first, for nearest-wins.
    static func paths(seat: String?, layer: String?) -> (seat: [String], layer: [String]) {
        let s = seat.map { within("\(seatPrefix).\($0)").reversed() } ?? []
        let l = layer.map { within("\(layerPrefix).\($0)").reversed() } ?? []
        return (Array(s), Array(l))
    }

    private func nearest<T>(_ paths: [String], _ read: (DrawShowRule) -> T?) -> T? {
        for p in paths {
            if let row = rules.last(where: { $0.control == p }), let v = read(row) { return v }
        }
        return nil
    }

    /// Hidden when the seat or the layer hides it (nearest explicit rule per branch).
    public func hides(seat: String?, layer: String?) -> Bool {
        let p = Self.paths(seat: seat, layer: layer)
        return nearest(p.seat, { $0.hidden }) == true || nearest(p.layer, { $0.hidden }) == true
    }

    /// Product of the seat and layer opacity, each nearest explicit value (default 1).
    public func opacity(seat: String?, layer: String?) -> Double {
        let p = Self.paths(seat: seat, layer: layer)
        return (nearest(p.seat, { $0.opacity }) ?? 1) * (nearest(p.layer, { $0.opacity }) ?? 1)
    }

    /// Whether `seat` may draw at `anchor` in `layer`.
    public func allows(seat: String, layer: String?, anchor: CGPoint) -> Bool {
        let p = Self.paths(seat: nil, layer: layer)
        if let who = nearest(p.layer, { $0.who }), !(who.contains("*") || who.contains(seat)) { return false }
        if let r = nearest(p.layer, { $0.region }), r.count == 4 {
            let rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
            if !rect.contains(anchor) { return false }
        }
        return true
    }

    /// Set one explicit field on a control's row (one row per control). Adds the row when missing.
    public mutating func set(_ control: String, _ edit: (inout DrawShowRule) -> Void) {
        if let i = rules.firstIndex(where: { $0.control == control }) {
            edit(&rules[i])
        } else {
            var row = DrawShowRule(control: control)
            edit(&row)
            rules.append(row)
        }
    }

    // MARK: - The file

    public static func defaultURL() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/Freefall/draw-show-rules.json")
    }

    /// The rows as the file holds them. A missing file is no rules (everything shows).
    public static func load(_ url: URL) -> DrawShowRules {
        guard let data = try? Data(contentsOf: url) else { return .empty }
        return (try? JSONDecoder().decode(DrawShowRules.self, from: data)) ?? .empty
    }

    public func save(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }

    // MARK: - Seat colour

    /// The colour a seat draws in when its line names none: the same for a seat
    /// every time (a stable byte sum, not Swift's per-process hash).
    public static let seatPalette = ["blue", "orange", "green", "purple", "pink", "teal"]
    public static func seatColor(_ seat: String) -> String {
        let sum = seat.utf8.reduce(0) { $0 + Int($1) }
        return seatPalette[sum % seatPalette.count]
    }
}
