import AppKit
import FreefallClient
import FreefallCore

/// `freefall-client draw-host --lines PATH [--rules PATH] [--seconds N]`
///
/// One overlay on the real screen that draws every line appended to PATH.
/// Each AI appends its own draw lines, one per row, with `by=SEAT` and
/// `layer=PATH`. Only lines after the host starts are drawn. The show rules in
/// --rules (default ~/Library/Application Support/Freefall/draw-show-rules.json)
/// are read again whenever that file changes, so a hidden seat or layer
/// disappears from the live screen at once and comes back when shown.
enum DrawHost {
    static var keep: [AnyObject] = []

    static func run(_ args: Args) {
        guard let linesPath = args.options["lines"] else {
            fail("draw-host needs --lines PATH (each AI appends draw lines to that file)")
        }
        let rulesURL = args.options["rules"].map { URL(fileURLWithPath: $0) } ?? DrawShowRules.defaultURL()
        if !FileManager.default.fileExists(atPath: linesPath) {
            FileManager.default.createFile(atPath: linesPath, contents: nil)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let overlay = OverlayController()
        overlay.show()
        overlay.setVisibleToCapture(true)  // screencapture -x sees the drawings
        keep.append(overlay)
        let store = overlay.drawing.store

        guard let main = Displays.all().first else { fail("draw-host: no display") }
        let w = Int(main.widthPt), h = Int(main.heightPt)
        let mapping = Mapping(shotW: w, shotH: h, display: main)

        // Lines already in the file when the host starts are history.
        var offset = UInt64((try? FileManager.default.attributesOfItem(atPath: linesPath)[.size] as? Int) ?? 0)
        var pending = Data()
        var rulesStamp: Date?

        func apply(_ raw: String) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return }
            guard let parsed = CommandParser.parse(line, width: w, height: h) else {
                print("skip (not a draw line): \(line)")
                return
            }
            switch parsed.result {
            case .rejected(let why):
                print("rejected: \(why) | \(line)")
            case .command(.draw(var spec)):
                if spec.shape == .erase {
                    if spec.by != nil || spec.layer != nil {
                        print("erased \(store.erase(by: spec.by, layer: spec.layer)) by=\(spec.by ?? "-") layer=\(spec.layer ?? "-")")
                        return
                    }
                    if let name = spec.id {
                        print("erased @\(name): \(store.erase(name: name))")
                        return
                    }
                }
                // A seat's drawing takes the seat's colour when its line names none.
                if spec.color == nil, let seat = spec.by { spec.color = DrawShowRules.seatColor(seat) }
                guard let place = DrawGeometry.place(spec, mapping: mapping) else {
                    print("no place: \(line)")
                    return
                }
                let item = DrawItem(spec: spec, place: place, start: BuddyModel.now, drawTime: 0.45)
                do {
                    try store.add(item)
                    print("drew \(item.id) by=\(spec.by ?? "-") layer=\(spec.layer ?? "-") color=\(spec.color ?? "-")")
                } catch {
                    print("refused: \(error) | \(line)")
                }
            case .command:
                print("ignored (not a drawing): \(line)")
            }
        }

        func tick() {
            // The rules file, read again only when its modification date changes.
            let stamp = (try? FileManager.default.attributesOfItem(atPath: rulesURL.path)[.modificationDate]) as? Date
            if stamp != rulesStamp {
                rulesStamp = stamp
                store.setRules(DrawShowRules.load(rulesURL))
            }
            // The lines file: append-only, each new line read once.
            guard let fh = FileHandle(forReadingAtPath: linesPath) else { return }
            defer { try? fh.close() }
            try? fh.seek(toOffset: offset)
            let chunk = fh.readDataToEndOfFile()
            guard !chunk.isEmpty else { return }
            offset += UInt64(chunk.count)
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0A) {
                let lineData = pending[pending.startIndex..<nl]
                pending.removeSubrange(pending.startIndex...nl)
                if let line = String(data: lineData, encoding: .utf8) { apply(line) }
            }
        }

        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in tick() }
        keep.append(timer)
        if let s = args.options["seconds"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { NSApp.terminate(nil) }
        }
        print("draw-host: drawing lines from \(linesPath); rules \(rulesURL.path)")
        app.run()
    }
}

/// `freefall-client draw-layers [list|hide|show|opacity|who|region|labels] [TARGET] [VALUE]`
///
/// TARGET is `seat:NAME` or `layer:PATH` (a dotted path; everything under it is nested).
/// Each change rewrites the rules file; a running draw-host reads it again on its own.
///   draw-layers hide layer:room.review     draw-layers show seat:gpt
///   draw-layers opacity layer:room 0.4     draw-layers who layer:room claude,gpt   (or any)
///   draw-layers region layer:room 0 0 900 600     draw-layers labels on
enum DrawLayersCommand {
    static func run(_ args: Args) {
        let url = args.options["rules"].map { URL(fileURLWithPath: $0) } ?? DrawShowRules.defaultURL()
        var rules = DrawShowRules.load(url)
        let verb = args.positional.first ?? "list"
        let rest = Array(args.positional.dropFirst())

        func control(_ target: String?) -> String {
            guard let t = target, let colon = t.firstIndex(of: ":") else { fail("target is seat:NAME or layer:PATH") }
            let kind = String(t[..<colon]), name = String(t[t.index(after: colon)...])
            switch kind {
            case "seat" where DrawShowRules.validSeat(name):
                return "\(DrawShowRules.seatPrefix).\(name)"
            case "layer" where DrawShowRules.validLayer(name):
                return "\(DrawShowRules.layerPrefix).\(name)"
            default:
                fail("bad target '\(t)': seat:NAME (letters, digits, - or _) or layer:PATH (dotted)")
            }
        }

        switch verb {
        case "list":
            break
        case "hide", "show":
            let c = control(rest.first)
            rules.set(c) { $0.hidden = verb == "hide" }
        case "opacity":
            guard rest.count == 2, let v = Double(rest[1]), (0...1).contains(v) else { fail("opacity needs TARGET 0-1") }
            let c = control(rest.first)
            rules.set(c) { $0.opacity = v }
        case "who":
            guard rest.count == 2 else { fail("who needs TARGET then a,b,c or any") }
            let c = control(rest.first)
            let names: [String] = rest[1] == "any" ? ["*"] : rest[1].split(separator: ",").map { String($0) }
            guard names.allSatisfy({ $0 == "*" || DrawShowRules.validSeat($0) }) else { fail("who names seats: letters, digits, - or _") }
            rules.set(c) { $0.who = names }
        case "region":
            guard rest.count == 2 else { fail("region needs TARGET then x,y,w,h") }
            let c = control(rest.first)
            let nums = rest[1].split(separator: ",").compactMap { Double($0) }
            guard nums.count == 4, nums[2] > 0, nums[3] > 0 else { fail("region needs x,y,w,h with w and h above 0") }
            rules.set(c) { $0.region = nums }
        case "labels":
            guard let v = rest.first, v == "on" || v == "off" else { fail("labels takes on or off") }
            rules.labels = v == "on"
        default:
            fail("draw-layers: unknown \(verb). Use list, hide, show, opacity, who, region or labels")
        }

        if verb != "list" {
            do { try rules.save(url) } catch { fail("draw-layers: cannot write \(url.path): \(error)") }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: (try? enc.encode(rules)) ?? Data(), as: UTF8.self))
    }
}
