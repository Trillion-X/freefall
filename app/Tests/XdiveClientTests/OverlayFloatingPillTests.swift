import CoreGraphics
import Foundation
import Testing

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
}
