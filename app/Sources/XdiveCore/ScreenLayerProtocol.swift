import CoreGraphics
import Foundation

/// Open, DATA-driven mark or screen-layer operation parsed from a protocol command or JSON payload.
/// No hardcoded shape enum — any verb/kind flows straight into the canonical Screen-Layer Host
/// (`addressed-marks` + `graph-canvas` + `keep-a-space-board` + `tools/screens`).
public struct ScreenLayerOp: Equatable, Sendable {
    public var kind: String
    public var element: Int?
    public var nums: [Double]
    public var text: String?
    public var id: String?
    public var params: [String: JSONValue]

    public init(
        kind: String,
        element: Int? = nil,
        nums: [Double] = [],
        text: String? = nil,
        id: String? = nil,
        params: [String: JSONValue] = [:]
    ) {
        self.kind = kind
        self.element = element
        self.nums = nums
        self.text = text
        self.id = id
        self.params = params
    }

    public var by: String? { params["by"]?.string }
    public var layer: String? { params["layer"]?.string }
    public var color: String? { params["color"]?.string }

    /// Converts this open operation into a canonical `addressed-marks` / `ScreenLayerHost` dictionary payload
    /// in global display coordinates using `mapping` (or `elementFrame` when `#N` is referenced).
    public func bridgeOperationPayload(mapping: Mapping? = nil, elementFrame: CGRect? = nil) -> [String: Any] {
        var op: [String: Any] = [
            "op": kind == "erase" ? "remove" : "add",
            "kind": kind,
            "tool": kind,
            "made_by": by ?? "agent:xdive",
            "layer_path": layer ?? "layer:default",
        ]
        if let id, !id.isEmpty { op["ref"] = id; op["id"] = id }
        if let text, !text.isEmpty { op["text"] = text }
        if let color, !color.isEmpty { op["color"] = color }

        var points: [[Double]] = []
        if let f = elementFrame {
            points = [
                [Double(f.minX), Double(f.minY)],
                [Double(f.maxX), Double(f.maxY)],
            ]
            op["rect"] = [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)]
        } else if nums.count >= 2 {
            let mapPt: (Double, Double) -> [Double] = { x, y in
                if let m = mapping {
                    let g = m.toGlobal(x, y)
                    return [g.x, g.y]
                }
                return [x, y]
            }
            if nums.count == 3 && (kind == "circle" || kind == "dot") {
                let c = mapPt(nums[0], nums[1])
                let scale = mapping.map { $0.display.widthPt / Double(max(1, $0.shotW)) } ?? 1
                let r = nums[2] * scale
                points = [[c[0] - r, c[1] - r], [c[0] + r, c[1] + r]]
                op["center"] = c
                op["radius"] = r
            } else if nums.count == 4 && (kind == "box" || kind == "rect" || kind == "highlight" || kind == "ellipse") {
                let sx = mapping.map { $0.display.widthPt / Double(max(1, $0.shotW)) } ?? 1
                let sy = mapping.map { $0.display.heightPt / Double(max(1, $0.shotH)) } ?? 1
                let ox = mapping?.display.x ?? 0
                let oy = mapping?.display.y ?? 0
                let x = ox + nums[0] * sx
                let y = oy + nums[1] * sy
                let w = nums[2] * sx
                let h = nums[3] * sy
                points = [[x, y], [x + w, y + h]]
                op["rect"] = [x, y, w, h]
            } else {
                var idx = 0
                while idx + 1 < nums.count {
                    points.append(mapPt(nums[idx], nums[idx + 1]))
                    idx += 2
                }
            }
        }
        if !points.isEmpty {
            op["points"] = points
            op["coordinates"] = points.map { ["values": $0] }
        }
        for (k, v) in params where op[k] == nil {
            op[k] = v.anyValue
        }
        return op
    }

    /// Plain summary for the history list.
    public var historySummary: String {
        if kind == "erase" { return "Erased marks" }
        if kind == "answer" { return "Answered" }
        if let text, !text.isEmpty { return "Marked \"\(text.prefix(40))\"" }
        return "Marked \(kind)"
    }
}

/// Generic parser for open mark / screen-layer line commands (`mark`, `screen`, `ink`, `erase`, `box`, `circle`, etc.).
/// Accepts open key=value pairs, quoted text, `#N` element references, `@id`, coordinates, or raw JSON objects.
public enum ScreenLayerOpParser {
    /// Verbs accepted as direct open screen-layer/mark commands in addition to `mark`, `screen`, `ink`, and `clear`.
    public static let verbs: Set<String> = [
        "clear", "erase", "mark", "screen",
        "box", "rect", "circle", "ellipse", "arrow", "line", "highlight",
        "stroke", "pen", "marker", "polygon", "step", "label", "card", "text", "answer",
    ]

    public static let aliases: [String: String] = [
        "rect": "box", "rectangle": "box", "square": "box",
        "oval": "ellipse", "dot": "circle",
        "callout": "label", "badge": "step",
    ]

    public static func parse(
        verb: String,
        verbWord: String,
        rest: String,
        width: Int? = nil,
        height: Int? = nil,
        inBounds: (Int, Int) -> Bool
    ) -> ParsedLine.Result? {
        if verb == "clear" {
            let trimmed = rest.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .command(.clearInk) }
            return verbWord.first?.isUppercase == true ? nil : .rejected("clear takes no arguments")
        }

        let trimmed = rest.trimmingCharacters(in: .whitespaces)
        // Raw JSON object payload: `mark {"op":"add", ...}` or `screen {"kind":"a2ui", ...}`
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let json = try? JSONDecoder().decode(JSONValue.self, from: data),
           case .object(let dict) = json {
            let kind = dict["kind"]?.string ?? dict["tool"]?.string ?? verb
            let text = dict["text"]?.string ?? dict["label"]?.string
            let id = dict["id"]?.string ?? dict["ref"]?.string
            return .command(.screenLayer(ScreenLayerOp(kind: kind, text: text, id: id, params: dict)))
        }

        var tokens = tokenize(trimmed)
        if tokens.isEmpty && verb != "erase" {
            return verbWord.first?.isUppercase == true ? nil : .rejected("\(verb) needs coordinates, text, or a payload")
        }

        var element: Int?
        var nums: [Double] = []
        var textParts: [String] = []
        var id: String?
        var params: [String: JSONValue] = [:]

        // Check leading `#N` element reference
        if let first = tokens.first, first.hasPrefix("#"),
           let n = Int(first.dropFirst()), (1...CommandParser.maxElementID).contains(n) {
            element = n
            tokens.removeFirst()
        }

        for token in tokens {
            if token.hasPrefix("@"), token.count > 1 {
                id = String(token.dropFirst())
            } else if token.hasPrefix("\"") || token.hasPrefix("'") {
                textParts.append(CommandParser.unquote(token))
            } else if let eq = token.firstIndex(of: "="), eq != token.startIndex {
                let k = String(token[..<eq]).lowercased()
                let rawVal = String(token[token.index(after: eq)...])
                let unquoted = CommandParser.unquote(rawVal)
                if unquoted == "true" {
                    params[k] = .bool(true)
                } else if unquoted == "false" {
                    params[k] = .bool(false)
                } else if let num = Double(unquoted) {
                    params[k] = .number(num)
                } else {
                    params[k] = .string(unquoted)
                }
            } else if token.lowercased() == "keep" {
                params["keep"] = .bool(true)
            } else if let n = Double(token), n.isFinite {
                nums.append(n)
            } else if verb == "answer" || verb == "card" || verb == "text" || verb == "label" {
                textParts.append(token)
            } else if verbWord.first?.isUppercase == true && nums.isEmpty && element == nil && id == nil && params.isEmpty {
                // Capitalized prose line like "Box the file and ship it."
                return nil
            } else {
                textParts.append(token)
            }
        }

        if let w = width, let h = height, nums.count >= 2, element == nil {
            let x = Int(nums[0].rounded()), y = Int(nums[1].rounded())
            if !inBounds(x, y) && (x < -w || y < -h || x > w * 2 || y > h * 2) {
                return .rejected("\(verb) point \(x),\(y) outside screenshot")
            }
        }

        let text = textParts.isEmpty ? nil : textParts.joined(separator: " ")
        return .command(.screenLayer(ScreenLayerOp(
            kind: verb,
            element: element,
            nums: nums,
            text: text,
            id: id,
            params: params
        )))
    }

    private static func tokenize(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var quote: Character?
        var escaped = false
        for ch in s {
            if escaped {
                cur.append(ch)
                escaped = false
                continue
            }
            if let q = quote {
                cur.append(ch)
                if ch == "\\" { escaped = true; continue }
                if ch == q {
                    out.append(cur)
                    cur = ""
                    quote = nil
                }
                continue
            }
            if ch == "\"" || ch == "'" {
                if !cur.isEmpty && !cur.hasSuffix("=") {
                    out.append(cur)
                    cur = ""
                }
                if cur.hasSuffix("=") {
                    cur.append(ch)
                    quote = ch
                } else {
                    cur.append(ch)
                    quote = ch
                }
                continue
            }
            if ch == " " || ch == "\t" || ch == "," {
                if !cur.isEmpty {
                    out.append(cur)
                    cur = ""
                }
                continue
            }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

public extension JSONValue {
    /// Converts a `JSONValue` to Foundation `Any` for `JSONSerialization` / `WKWebView` JS bridge payloads.
    var anyValue: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let arr): return arr.map(\.anyValue)
        case .object(let obj): return obj.mapValues(\.anyValue)
        }
    }
}

/// A polyline walked by length: companion flight/trace pacing.
public enum Polyline {
    public static func length(_ pts: [CGPoint]) -> Double {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    /// The point `fraction` (0...1) of the way along.
    public static func point(_ pts: [CGPoint], at fraction: Double) -> CGPoint? {
        guard let first = pts.first else { return nil }
        let total = length(pts)
        guard total > 0 else { return first }
        var left = min(max(fraction, 0), 1) * total
        for (a, b) in zip(pts, pts.dropFirst()) {
            let d = hypot(b.x - a.x, b.y - a.y)
            if left <= d {
                let k = d == 0 ? 0 : left / d
                return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            }
            left -= d
        }
        return pts.last
    }

    /// How long a trace takes at `speed` points per second (0.2-6 s).
    public static func duration(_ pts: [CGPoint], speed: Double) -> Double {
        min(max(length(pts) / max(speed, 1), 0.2), 6)
    }
}

// MARK: - Displays: one overlay panel per display

public enum OverlayGeometry {
    /// AppKit frame (bottom-left origin of the main display) of a display
    /// given in Quartz global points: the frame its overlay panel takes.
    public static func appKitFrame(of d: DisplayGeometry, mainHeight: Double) -> CGRect {
        CGRect(x: d.x, y: mainHeight - (d.y + d.heightPt), width: d.widthPt, height: d.heightPt)
    }

    /// A global point in display `d`'s panel (top-left origin, points).
    public static func local(_ p: CGPoint, in d: DisplayGeometry) -> CGPoint {
        CGPoint(x: p.x - d.x, y: p.y - d.y)
    }

    public static func frame(of d: DisplayGeometry) -> CGRect {
        CGRect(x: d.x, y: d.y, width: d.widthPt, height: d.heightPt)
    }

    /// Displays a rectangle touches.
    public static func displays(touching r: CGRect, in ds: [DisplayGeometry]) -> [DisplayGeometry] {
        ds.filter { frame(of: $0).intersects(r.insetBy(dx: -1, dy: -1)) }
    }

    /// The display holding `p` (else the nearest one).
    public static func display(for p: CGPoint, in ds: [DisplayGeometry]) -> DisplayGeometry? {
        ds.first { $0.contains(p.x, p.y) } ?? ds.min {
            distance(p, frame(of: $0)) < distance(p, frame(of: $1))
        }
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> Double {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX), dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }

    /// Snap a coordinate to the display's pixel grid (crisp 1-device-pixel lines on Retina).
    public static func pixelAligned(_ v: Double, scale: Double) -> Double {
        guard scale > 0 else { return v }
        return (v * scale).rounded() / scale
    }
}

// MARK: - Capture: which of our own windows the model sees

/// What the full-display capture filter does with xdive's own windows.
public enum OwnWindowFilter: Equatable, Sendable {
    /// Leave out xdive's app, except these windows (the Screen Layer).
    case excludeApp(except: [UInt32])
    /// Show xdive's windows, except these.
    case excludeWindows([UInt32])

    /// `includeOwn`: the user lets the model see xdive (popover, companion).
    /// `drawVisible`: the model sees the Screen Layer (default on).
    public static func choose(includeOwn: Bool, drawVisible: Bool, drawWindows: [UInt32]) -> OwnWindowFilter {
        switch (includeOwn, drawVisible) {
        case (false, true): return .excludeApp(except: drawWindows)
        case (false, false): return .excludeApp(except: [])
        case (true, true): return .excludeWindows([])
        case (true, false): return .excludeWindows(drawWindows)
        }
    }

    /// True when a window with this id ends up in the frames.
    public func shows(_ id: UInt32, isOurs: Bool) -> Bool {
        switch self {
        case .excludeApp(let except): return !isOurs || except.contains(id)
        case .excludeWindows(let ids): return !ids.contains(id)
        }
    }
}
