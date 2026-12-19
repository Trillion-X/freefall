import AppKit
import Foundation
import Testing
@testable import XdiveClient
@testable import XdiveCore

@Suite(.serialized) struct ScreenLayerHostControllerTests {
    @MainActor
    @Test func transparentPanelDefaultsToClickThroughAndNonActivating() {
        let display = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1440, heightPt: 900, scale: 2)
        let panel = ScreenLayerPanel(display: display, mainHeight: 900)
        #expect(!panel.isOpaque)
        #expect(panel.backgroundColor == .clear)
        #expect(!panel.hasShadow)
        #expect(panel.ignoresMouseEvents)
        #expect(!panel.canBecomeMain)
        #expect(!panel.canBecomeKey)
        #expect(panel.styleMask.contains(.borderless))
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        #expect(panel.level.rawValue == NSWindow.Level.screenSaver.rawValue - 1)
    }

    @MainActor
    @Test func interactiveModeTogglesCleanlyViaAPIAndNotificationAndJSBridge() {
        let ctrl = ScreenLayerHostController()
        var transitions: [Bool] = []
        ctrl.onInteractiveChanged = { transitions.append($0) }

        #expect(!ctrl.isInteractive)
        ctrl.toggleInteractive()
        #expect(ctrl.isInteractive)
        #expect(transitions == [true])

        // Clicking "Done" inside the WebView toolbar returns immediately to click-through.
        ctrl.handleScriptMessage(body: ["type": "toolbar:done", "payload": [:]])
        #expect(!ctrl.isInteractive)
        #expect(transitions == [true, false])

        // Notification from Settings > Layers ("Drawing tools ⌘⇧D") toggles interactive mode.
        NotificationCenter.default.post(name: ScreenLayerHostController.toggleDrawingToolsNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        #expect(ctrl.isInteractive)

        // Pressing Esc / mode:interactive { interactive: false } in JS exits interactive mode.
        ctrl.handleScriptMessage(body: ["type": "mode:interactive", "payload": ["interactive": false]])
        #expect(!ctrl.isInteractive)
    }

    @MainActor
    @Test func bridgeForwardsMarkItemLayerAndScreenEventsToSwift() {
        let ctrl = ScreenLayerHostController()
        var received: [(String, [String: Any])] = []
        ctrl.onBridgeEvent = { type, payload in received.append((type, payload)) }

        ctrl.handleScriptMessage(body: [
            "type": "mark:operation",
            "payload": ["operation": ["op": "add", "tool": "pen"]],
        ])
        ctrl.handleScriptMessage(body: [
            "type": "item:put",
            "payload": ["item": ["id": "item-1", "kind": "markdown"]],
        ])
        ctrl.handleScriptMessage(body: [
            "type": "screen:improve",
            "payload": ["item_id": "screen-1", "prompt": "Make it higher contrast"],
        ])
        ctrl.handleScriptMessage(body: [
            "type": "layer:toggle",
            "payload": ["path": "layer:review"],
        ])

        #expect(received.map(\.0) == ["mark:operation", "item:put", "screen:improve", "layer:toggle"])
    }

    @Test func jsBridgePayloadEncodersForMarksItemsLayersAndScreens() throws {
        let interactiveOn = ScreenLayerHostController.scriptForSetInteractive(true)
        #expect(interactiveOn.contains("toolbarVisible:true"))
        #expect(interactiveOn.contains("setInteractive(true)"))
        #expect(ScreenLayerHostController.scriptForSetInteractive(false).contains("setInteractive(false)"))

        let markScript = try #require(ScreenLayerHostController.scriptForPushOperation([
            "op": "add",
            "kind": "polygon",
            "sides": 6,
            "made_by": "actor:alex",
        ]))
        #expect(markScript.hasPrefix("window.xdiveLayerBridge?.pushOperation("))
        #expect(markScript.contains("\"polygon\"") && markScript.contains("\"sides\":6"))

        let item = PlacedItem(
            item_id: "note-1",
            space: "desktop",
            kind: "markdown",
            layer: "layer:review",
            made_by: "agent:ada",
            at: PlacedPoint(x: 120, y: 240),
            payload: ["title": .string("Checklist"), "text": .string("Ship Wave 2")]
        )
        let itemsScript = try #require(ScreenLayerHostController.scriptForPlacedItems([item]))
        #expect(itemsScript.hasPrefix("window.xdiveLayerBridge?.setState("))
        #expect(itemsScript.contains("\"note-1\"") && itemsScript.contains("\"layer:review\"") && itemsScript.contains("120"))

        let layersScript = try #require(ScreenLayerHostController.scriptForSetLayers([
            ["path": "layer:review", "name": "Review", "visible": true],
        ]))
        #expect(layersScript.hasPrefix("window.xdiveLayerBridge?.setLayers("))
        #expect(layersScript.contains("\"layer:review\""))

        let patchScript = try #require(ScreenLayerHostController.scriptForPatchScreen(
            itemId: "screen-42",
            ops: [["op": "replace", "path": "/title", "value": "Updated"]],
            actor: "actor:alex",
            note: "Tighten copy"
        ))
        #expect(patchScript.hasPrefix("window.xdiveLayerBridge?.patchScreenItem("))
        #expect(patchScript.contains("\"screen-42\"") && patchScript.contains("\"Tighten copy\""))

        let revertScript = try #require(ScreenLayerHostController.scriptForRevertScreen(
            itemId: "screen-42",
            targetVersionId: "v1",
            actor: "actor:alex"
        ))
        #expect(revertScript.hasPrefix("window.xdiveLayerBridge?.revertScreenItem("))
        #expect(revertScript.contains("\"v1\""))

        #expect(ScreenLayerHostController.scriptForClearMarks().contains("operations:[]"))
    }

    @MainActor
    @Test func windowsChangedNotificationAndCaptureFilterExclusion() {
        let ctrl = ScreenLayerHostController()
        var notifications = 0
        let token = NotificationCenter.default.addObserver(
            forName: ScreenLayerHostController.windowsChanged,
            object: nil,
            queue: nil
        ) { _ in notifications += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(ctrl.visibleToModel)
        ctrl.setVisibleToModel(false)
        #expect(!ctrl.visibleToModel)
        #expect(notifications == 1)

        let filterHidden = OwnWindowFilter.choose(
            includeOwn: false,
            drawVisible: OwnWindows.drawLayer().visible,
            drawWindows: [77]
        )
        #expect(!filterHidden.shows(77, isOurs: true))

        ctrl.setVisibleToModel(true)
        #expect(notifications == 2)
        let filterVisible = OwnWindowFilter.choose(
            includeOwn: false,
            drawVisible: OwnWindows.drawLayer().visible,
            drawWindows: [77]
        )
        #expect(filterVisible.shows(77, isOurs: true))
    }

    @Test func bundledFallbackURLExistsAlongsideCompiledJSAndCSS() throws {
        let htmlURL = try #require(ScreenLayerHostController.bundledFallbackURL())
        let dir = htmlURL.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: htmlURL.path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("screen-layer-host.js").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("screen-layer-host.css").path))

        let html = try String(contentsOf: htmlURL, encoding: .utf8)
        #expect(html.contains("screen-layer-host.js") && html.contains("screen-layer-host.css"))
    }

    @Test func daemonURLResolutionOrder() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("xdive-sl-url-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent(".xdive"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Default when neither env nor file exists
        #expect(ScreenLayerHostController.daemonURL(home: tmp, environment: [:]) == ScreenLayerHostController.defaultDaemonURL)

        // Reads ~/.xdive/screen-layer-url when present
        let file = tmp.appendingPathComponent(".xdive/screen-layer-url")
        try "http://127.0.0.1:9911/\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(ScreenLayerHostController.daemonURL(home: tmp, environment: [:]).absoluteString == "http://127.0.0.1:9911/")

        // Environment variable overrides file
        #expect(
            ScreenLayerHostController.daemonURL(
                home: tmp,
                environment: ["XDIVE_SCREEN_LAYER_URL": "http://127.0.0.1:9922/"]
            ).absoluteString == "http://127.0.0.1:9922/"
        )
    }

    @Test func secureFieldsCoversProtectsPasswordRects() {
        let field = CGRect(x: 200, y: 200, width: 180, height: 28)
        #expect(SecureFields.covers(CGRect(x: 210, y: 205, width: 40, height: 20), fields: [field]))
        #expect(!SecureFields.covers(CGRect(x: 10, y: 10, width: 40, height: 20), fields: [field]))
    }

    @MainActor
    @Test func clientSessionPauseAndPlacedItemsSyncIntoScreenLayer() {
        let overlay = OverlayController()
        var cfg = SessionConfig()
        cfg.inputTap = false
        let session = ClientSession(config: cfg, overlay: overlay)

        var emitted: [DrawEvent] = []
        overlay.screenLayer.onEvent = { emitted.append($0) }
        overlay.screenLayer.setPaused(true)
        #expect(overlay.screenLayer.isPaused)
        #expect(emitted.last?.kind == "paused")
        overlay.screenLayer.setPaused(false)
        #expect(!overlay.screenLayer.isPaused)
        #expect(emitted.last?.kind == "resumed")

        let item = PlacedItem(item_id: "p1", space: "desktop", kind: "text", made_by: "agent:codex", payload: ["text": .string("Hi")])
        let env = Envelope(type: EventType.placedUpdated, ts: 1, data: try! JSONValue.from(PlacedUpdated(items: [item])))
        session.handle(env)
        #expect(overlay.screenLayer.currentPlacedItems == [item])
    }
}
