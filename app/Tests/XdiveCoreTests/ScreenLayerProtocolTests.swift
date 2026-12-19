import CoreGraphics
import Foundation
import Testing
@testable import XdiveCore

@Suite struct ScreenLayerProtocolTests {
    func parseOp(_ line: String, w: Int? = 1280, h: Int? = 720) -> ScreenLayerOp? {
        if case .screenLayer(let op)? = CommandParser.parse(line, width: w, height: h)?.command {
            return op
        }
        return nil
    }

    @Test func parsesOpenMarkAndScreenLayerCommands() throws {
        let box = try #require(parseOp(#"box 10 20 100 50 "Save" color=blue keep @s1"#))
        #expect(box.kind == "box")
        #expect(box.nums == [10, 20, 100, 50])
        #expect(box.text == "Save")
        #expect(box.id == "s1")
        #expect(box.color == "blue")
        #expect(box.params["keep"] == .bool(true))

        let poly = try #require(parseOp(#"polygon 100 100 200 200 sides=7 layer=layer:review by=agent:ada"#))
        #expect(poly.kind == "polygon")
        #expect(poly.params["sides"] == .number(7))
        #expect(poly.layer == "layer:review")
        #expect(poly.by == "agent:ada")

        let el = try #require(parseOp(#"box #7 "Submit""#))
        #expect(el.element == 7 && el.text == "Submit")

        let jsonOp = try #require(parseOp(#"mark {"kind":"star","sides":5,"text":"Top pick","id":"m9"}"#))
        #expect(jsonOp.kind == "star")
        #expect(jsonOp.text == "Top pick")
        #expect(jsonOp.id == "m9")
        #expect(jsonOp.params["sides"] == .number(5))

        #expect(CommandParser.parse("clear")?.command == .clearInk)
        #expect(CommandParser.parse("ink clear")?.command == .clearInk)
        #expect(parseOp("erase @s1")?.id == "s1")
    }

    @Test func bridgeOperationPayloadMapsCoordinatesToGlobalDisplay() {
        let display = DisplayGeometry(id: 1, x: 100, y: 50, widthPt: 1280, heightPt: 720, scale: 2)
        let mapping = Mapping(shotW: 640, shotH: 360, display: display)
        let op = ScreenLayerOp(kind: "box", nums: [10, 20, 100, 50], text: "Click here", id: "b1")
        let payload = op.bridgeOperationPayload(mapping: mapping)
        #expect(payload["op"] as? String == "add")
        #expect(payload["kind"] as? String == "box")
        #expect(payload["ref"] as? String == "b1")
        #expect(payload["text"] as? String == "Click here")
        let rect = payload["rect"] as? [Double]
        #expect(rect == [120, 90, 200, 100])
    }

    @Test func overlayGeometryAndPolylineAndOwnWindowFilter() {
        let main = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
        let left = DisplayGeometry(id: 2, x: -1920, y: 100, widthPt: 1920, heightPt: 1080, scale: 1)
        #expect(OverlayGeometry.appKitFrame(of: main, mainHeight: 982) == CGRect(x: 0, y: 0, width: 1512, height: 982))
        #expect(OverlayGeometry.appKitFrame(of: left, mainHeight: 982) == CGRect(x: -1920, y: -198, width: 1920, height: 1080))
        #expect(OverlayGeometry.local(CGPoint(x: -1900, y: 120), in: left) == CGPoint(x: 20, y: 20))
        #expect(OverlayGeometry.pixelAligned(10.3, scale: 2) == 10.5)

        #expect(abs(Polyline.length([.zero, CGPoint(x: 3, y: 4)]) - 5) < 1e-9)
        #expect(Polyline.point([.zero, CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10)], at: 0.75) == CGPoint(x: 10, y: 5))
        #expect(Polyline.duration([.zero, CGPoint(x: 700, y: 0)], speed: 700) == 1)

        let draw: [UInt32] = [77]
        let f = OwnWindowFilter.choose(includeOwn: false, drawVisible: true, drawWindows: draw)
        #expect(f.shows(77, isOurs: true) && !f.shows(88, isOurs: true) && f.shows(99, isOurs: false))
        let hidden = OwnWindowFilter.choose(includeOwn: false, drawVisible: false, drawWindows: draw)
        #expect(!hidden.shows(77, isOurs: true))
    }
}
