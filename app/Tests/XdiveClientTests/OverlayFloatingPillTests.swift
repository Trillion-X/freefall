import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import XdiveCore

@testable import XdiveClient

@Suite struct OverlayFloatingPillTests {
    @Test func clampingKeepsFloatingPillStrictlyInsideVisibleFrame() {
        let visibleFrame = CGRect(x: 0, y: 25, width: 1440, height: 815)
        let pillSize = CGSize(width: 124, height: 30)
        let margin = BuddyModel.floatingPillEdgeMargin
        let anchor = BuddyModel.defaultFloatingPillAnchor(in: visibleFrame)

        #expect(anchor.x == visibleFrame.midX)
        #expect(anchor.y == visibleFrame.maxY - BuddyModel.floatingPillDefaultBottomInset)

        // Drag far past every screen edge -> pill must stay fully inside visibleFrame with edge margin.
        let extremes: [CGSize] = [
            CGSize(width: -5000, height: -5000),
            CGSize(width: 5000, height: -5000),
            CGSize(width: -5000, height: 5000),
            CGSize(width: 5000, height: 5000),
        ]
        for offset in extremes {
            let result = BuddyModel.clampedFloatingPillPosition(
                anchor: anchor,
                offset: offset,
                pillSize: pillSize,
                in: visibleFrame,
                margin: margin
            )
            let pillFrame = CGRect(
                x: result.center.x - pillSize.width * 0.5,
                y: result.center.y - pillSize.height * 0.5,
                width: pillSize.width,
                height: pillSize.height
            )
            #expect(pillFrame.minX >= visibleFrame.minX + margin - 1e-6)
            #expect(pillFrame.maxX <= visibleFrame.maxX - margin + 1e-6)
            #expect(pillFrame.minY >= visibleFrame.minY + margin - 1e-6)
            #expect(pillFrame.maxY <= visibleFrame.maxY - margin + 1e-6)
        }

        // In-bounds custom offset is preserved verbatim.
        let gentle = CGSize(width: 180, height: -220)
        let placed = BuddyModel.clampedFloatingPillPosition(
            anchor: anchor,
            offset: gentle,
            pillSize: pillSize,
            in: visibleFrame
        )
        #expect(abs(placed.offset.width - gentle.width) < 1e-6)
        #expect(abs(placed.offset.height - gentle.height) < 1e-6)
    }

    @Test func customFloatingPillOffsetPersistsRestoresAndResets() throws {
        let suite = "ai.xdive.floating-pill-offset-tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }

        let model = BuddyModel(defaults: store)
        #expect(model.floatingPillOffset == .zero)
        #expect(model.hasCustomFloatingPillOffset == false)

        // Persist user-dragged offset.
        let custom = CGSize(width: 245, height: -310)
        model.setFloatingPillOffset(custom, persist: true)
        #expect(model.floatingPillOffset == custom)
        #expect(model.hasCustomFloatingPillOffset == true)
        #expect(store.dictionary(forKey: BuddyModel.floatingPillOffsetKey) != nil)

        // Fresh launch restores the exact persisted offset.
        let relaunched = BuddyModel(defaults: store)
        #expect(abs(relaunched.floatingPillOffset.width - custom.width) < 1e-6)
        #expect(abs(relaunched.floatingPillOffset.height - custom.height) < 1e-6)
        #expect(relaunched.hasCustomFloatingPillOffset == true)

        // Double-click / Settings reset returns to default and removes the stored key.
        relaunched.resetFloatingPillPosition()
        #expect(relaunched.floatingPillOffset == .zero)
        #expect(relaunched.hasCustomFloatingPillOffset == false)
        #expect(store.dictionary(forKey: BuddyModel.floatingPillOffsetKey) == nil)
    }

    @Test func hitTestRectIncludesFloatingListeningPillWhenVisibleAndRemainsClickThroughElsewhere() {
        let model = BuddyModel()
        model.visible = true
        model.set(state: .listening)
        #expect(model.confirm == nil)
        #expect(OverlayRootView.showsBuddyOrb(state: model.state, hasConfirm: false) == false)

        // Floating listening pill reports its screen rect on display 1; display 2 reports nil (must not clobber).
        let listeningPillRect = CGRect(x: 658, y: 781, width: 124, height: 30)
        model.setPillRect(listeningPillRect, for: 1)
        model.setPillRect(nil, for: 2)
        #expect(model.pillRect == listeningPillRect)

        let hitRect = OverlayController.interactivePillHitRect(visible: model.visible, pillRect: model.pillRect)
        #expect(hitRect != nil)
        #expect(hitRect?.contains(CGPoint(x: 720, y: 796)) == true)

        // Hovering over the floating listening pill captures mouse events; every other pixel stays click-through.
        #expect(OverlayController.shouldCaptureMouseEvents(
            pointer: CGPoint(x: 720, y: 796),
            visible: model.visible,
            pillRect: model.pillRect,
            isDraggingPill: false
        ) == true)
        #expect(OverlayController.shouldCaptureMouseEvents(
            pointer: CGPoint(x: 120, y: 120),
            visible: model.visible,
            pillRect: model.pillRect,
            isDraggingPill: false
        ) == false)

        // While actively dragging, fast cursor motion temporarily outside the pill rect must NOT drop mouse capture.
        #expect(OverlayController.shouldCaptureMouseEvents(
            pointer: CGPoint(x: 120, y: 120),
            visible: model.visible,
            pillRect: model.pillRect,
            isDraggingPill: true
        ) == true)

        // When hidden, nothing captures clicks.
        #expect(OverlayController.interactivePillHitRect(visible: false, pillRect: model.pillRect) == nil)
        #expect(OverlayController.shouldCaptureMouseEvents(
            pointer: CGPoint(x: 720, y: 796),
            visible: false,
            pillRect: model.pillRect,
            isDraggingPill: false
        ) == false)
    }

    @Test func smoothDragComputesLiveDeltaWithoutMutatingModelAndCommitsOnceOnEnd() throws {
        let suite = "ai.xdive.floating-pill-smooth-drag-tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        store.removePersistentDomain(forName: suite)
        defer { store.removePersistentDomain(forName: suite) }

        let model = BuddyModel(defaults: store)
        var offsetChangeEvents = 0
        model.onFloatingPillOffsetChanged = { _ in offsetChangeEvents += 1 }

        let visibleFrame = CGRect(x: 0, y: 25, width: 1440, height: 815)
        let pillSize = CGSize(width: 124, height: 30)
        let anchor = BuddyModel.defaultFloatingPillAnchor(in: visibleFrame)
        let startOffset = model.floatingPillOffset

        // Simulate 120fps drag frames without touching BuddyModel or UserDefaults.
        var lastUpdate = OverlayRootView.clampedDragUpdate(
            startOffset: startOffset,
            translation: .zero,
            anchor: anchor,
            pillSize: pillSize,
            in: visibleFrame
        )
        for step in 1...60 {
            let tx = CGSize(width: CGFloat(step) * 3.0, height: -CGFloat(step) * 4.0)
            lastUpdate = OverlayRootView.clampedDragUpdate(
                startOffset: startOffset,
                translation: tx,
                anchor: anchor,
                pillSize: pillSize,
                in: visibleFrame
            )
            #expect(abs(lastUpdate.liveDelta.width - tx.width) < 1e-6)
            #expect(abs(lastUpdate.liveDelta.height - tx.height) < 1e-6)
        }
        // Zero @Published mutations and zero UserDefaults writes during drag.
        #expect(model.floatingPillOffset == .zero)
        #expect(offsetChangeEvents == 0)
        #expect(store.dictionary(forKey: BuddyModel.floatingPillOffsetKey) == nil)

        // Clamping beyond the screen edge bounds liveDelta cleanly inside visibleFrame.
        let extreme = OverlayRootView.clampedDragUpdate(
            startOffset: startOffset,
            translation: CGSize(width: 9000, height: -9000),
            anchor: anchor,
            pillSize: pillSize,
            in: visibleFrame
        )
        #expect(extreme.committedCenter.x + pillSize.width * 0.5 <= visibleFrame.maxX - BuddyModel.floatingPillEdgeMargin + 1e-6)
        #expect(extreme.committedCenter.y - pillSize.height * 0.5 >= visibleFrame.minY + BuddyModel.floatingPillEdgeMargin - 1e-6)

        // Single commit on drag end persists once and matches final delta.
        model.setFloatingPillOffset(lastUpdate.committedOffset, persist: true)
        #expect(offsetChangeEvents == 1)
        #expect(abs(model.floatingPillOffset.width - 180) < 1e-6)
        #expect(abs(model.floatingPillOffset.height + 240) < 1e-6)
        #expect(store.dictionary(forKey: BuddyModel.floatingPillOffsetKey) != nil)
    }

    @MainActor
    @Test func speechBubbleUsesEditorialGeometryAndHugsShortTextWhileWrappingLongText() throws {
        _ = NSApplication.shared
        #expect(SpeechBubble.maxBubbleWidth == 296)
        #expect(SpeechBubble.cornerRadius == 16)

        let shortSay = BuddyModel.Bubble(text: "Opened Slack.", style: .say, start: 0)
        let longTranscript = BuddyModel.Bubble(
            text: "Check that the floating text bubble next to the cursor reads cleanly across light and dark surfaces",
            style: .transcript,
            start: 0
        )

        let shortHost = NSHostingController(rootView: SpeechBubble(bubble: shortSay, time: 2.0, tailOnLeft: true))
        let shortSize = shortHost.sizeThatFits(in: CGSize(width: 400, height: 200))
        #expect(shortSize.width > 80 && shortSize.width < 220, "short bubble should hug text instead of stretching to 296pt, got \(shortSize.width)")

        let longHost = NSHostingController(rootView: SpeechBubble(bubble: longTranscript, time: 0.0, tailOnLeft: true))
        let longSize = longHost.sizeThatFits(in: CGSize(width: 400, height: 200))
        #expect(longSize.width <= SpeechBubble.maxBubbleWidth + 0.5, "long bubble width \(longSize.width) exceeded 296pt")
        #expect(longSize.height > shortSize.height, "multi-line transcript should wrap vertically")

        for scheme in [ColorScheme.dark, ColorScheme.light] {
            for (bubble, t) in [(shortSay, 2.0), (longTranscript, 0.0)] {
                let view = SpeechBubble(bubble: bubble, time: t, tailOnLeft: true)
                    .padding(16)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let cg = try #require(renderer.cgImage)
                #expect(cg.width > 100 && cg.height > 40)
            }
        }
    }

    @MainActor
    @Test func floatingListeningPillStaysSoloWithoutHorizontalAgentTrain() throws {
        _ = NSApplication.shared
        let model = BuddyModel()
        model.visible = true
        model.set(state: .listening)
        model.activeActors = (1...6).map { i in
            ActorSeen(
                id: "present:mcp_agent_\(i)",
                name: "Agent\(i)",
                voice: "am_michael",
                working_on: "Background work \(i)",
                speaking: false,
                provider: "claude",
                on_call: true
            )
        }

        // PillContent renders ONLY the sleek compact LabelPill (~120–140pt), never a 500pt+ horizontal train of 6 agents.
        let host = NSHostingController(rootView: PillContent(model: model, time: 0))
        let pillSize = host.sizeThatFits(in: CGSize(width: 800, height: 80))
        #expect(pillSize.width > 90 && pillSize.width < 180,
                "floating listening pill must stay compact & solo without a horizontal agent train, got width \(pillSize.width)")
        #expect(pillSize.height <= 36)
    }
}
