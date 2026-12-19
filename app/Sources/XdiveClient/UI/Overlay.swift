import AppKit
import SwiftUI
import XdiveCore

/// Transparent panel covering one screen at screen-saver level. Click-through
/// everywhere except over a pill (stop, cancel, now): `OverlayController`
/// turns mouse events on only while the pointer is over one. Never activates
/// Freefall. `sharingType = .none` keeps it out of ScreenCaptureKit unless the
/// user lets the model see Freefall.
final class OverlayPanel: NSPanel {
    let displayID: CGDirectDisplayID

    init(screen: NSScreen, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        setFrame(screen.frame, display: false)
    }
    /// Drive mode lets clicks through this window only while it ignores mouse events.
    override var ignoresMouseEvents: Bool {
        didSet { OwnWindows.set(windowNumber, ignoresMouseEvents: ignoresMouseEvents) }
    }
    override var canBecomeKey: Bool { true }  // Esc on the confirmation pill
    override var canBecomeMain: Bool { false }

    /// Input Freefall posted itself never reaches the pill: the agent cannot
    /// answer its own question.
    override func sendEvent(_ event: NSEvent) {
        if Self.dropsInjected(event.type, event.cgEvent) { return }
        super.sendEvent(event)
    }

    static let inputTypes: Set<NSEvent.EventType> = [
        .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp,
    ]

    static func dropsInjected(_ type: NSEvent.EventType, _ event: CGEvent?) -> Bool {
        inputTypes.contains(type) && InjectedInput.isOurs(event)
    }
}

struct PillFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if !n.isNull { value = n }
    }
}

/// Everything drawn on one screen: ink, trail, ripple, buddy, bubble, pill, floating actor cursors.
struct OverlayRootView: View {
    @ObservedObject var model: BuddyModel
    @ObservedObject var actionState: FloatingActorActionState
    let displayID: CGDirectDisplayID
    /// Quartz origin of this screen (global points, top-left).
    let origin: CGPoint
    let size: CGSize
    /// Screen-local Quartz visible frame (excluding menu bar & Dock) for clamping the draggable pill.
    let visibleFrame: CGRect

    @ViewState private var measuredPillSize: CGSize = CGSize(width: 124, height: 30)
    @ViewState private var dragStartOffset: CGSize?
    @ViewState private var liveDragDelta: CGSize = .zero
    @ViewState private var hoveringListeningPill = false
    @ViewState private var cursorPushed = false

    init(
        model: BuddyModel,
        actionState: FloatingActorActionState = FloatingActorActionState(),
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        origin: CGPoint,
        size: CGSize,
        visibleFrame: CGRect? = nil
    ) {
        self.model = model
        self.actionState = actionState
        self.displayID = displayID
        self.origin = origin
        self.size = size
        self.visibleFrame = visibleFrame ?? CGRect(origin: .zero, size: size)
    }

    func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    /// Listening presents ONE unified, serene hazy silk-wave capsule on screen (never stacking a duplicate
    /// floating orb above the listening wave). Other active/resting states show the single companion.
    static func showsBuddyOrb(state: BuddyState, hasConfirm: Bool) -> Bool {
        !(state == .listening && !hasConfirm)
    }

    private func updatePillCursor(hovering: Bool, dragging: Bool) {
        if dragging {
            if !cursorPushed {
                NSCursor.closedHand.push()
                cursorPushed = true
            } else {
                NSCursor.closedHand.set()
            }
        } else if hovering {
            if !cursorPushed {
                NSCursor.openHand.push()
                cursorPushed = true
            } else {
                NSCursor.openHand.set()
            }
        } else if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    private func releasePillInteraction() {
        dragStartOffset = nil
        liveDragDelta = .zero
        hoveringListeningPill = false
        if model.isDraggingPill { model.isDraggingPill = false }
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    /// Computes a clamped live GPU drag delta relative to the pill's resting position
    /// alongside the final committed offset/center — keeping `.onChanged` completely
    /// free of `@Published` `BuddyModel` mutations and `UserDefaults` writes for 120fps drag.
    static func clampedDragUpdate(
        startOffset: CGSize,
        translation: CGSize,
        anchor: CGPoint,
        pillSize: CGSize,
        in visibleFrame: CGRect,
        margin: CGFloat = BuddyModel.floatingPillEdgeMargin
    ) -> (liveDelta: CGSize, committedOffset: CGSize, committedCenter: CGPoint) {
        let base = BuddyModel.clampedFloatingPillPosition(
            anchor: anchor,
            offset: startOffset,
            pillSize: pillSize,
            in: visibleFrame,
            margin: margin
        )
        let proposed = CGSize(
            width: startOffset.width + translation.width,
            height: startOffset.height + translation.height
        )
        let clamped = BuddyModel.clampedFloatingPillPosition(
            anchor: anchor,
            offset: proposed,
            pillSize: pillSize,
            in: visibleFrame,
            margin: margin
        )
        let delta = CGSize(
            width: clamped.center.x - base.center.x,
            height: clamped.center.y - base.center.y
        )
        return (delta, clamped.offset, clamped.center)
    }

    var body: some View {
        let pose = model.pose
        let tip = local(pose.tip)
        let center = CGPoint(x: tip.x + Theme.Buddy.tipToCenter.width, y: tip.y + Theme.Buddy.tipToCenter.height)
        let onThisScreen = CGRect(origin: .zero, size: size).insetBy(dx: -60, dy: -60).contains(tip)
        let livingActive = model.state == .listening || model.state == .thinking || model.state == .working
        let showOrb = Self.showsBuddyOrb(state: model.state, hasConfirm: model.confirm != nil)
        let isDraggableListeningPill = !showOrb
        let timelinePaused = Theme.Motion.reduce || !livingActive

        let pillAnchor: CGPoint = isDraggableListeningPill
            ? (model.followPointer ? center : BuddyModel.defaultFloatingPillAnchor(in: visibleFrame))
            : CGPoint(x: center.x, y: center.y + Theme.Buddy.pillGap + 15)
        let pillPos: CGPoint = isDraggableListeningPill
            ? BuddyModel.clampedFloatingPillPosition(
                anchor: pillAnchor,
                offset: model.floatingPillOffset,
                pillSize: measuredPillSize,
                in: visibleFrame
            ).center
            : BuddyModel.clampFloatingPillCenter(
                pillAnchor,
                pillSize: measuredPillSize,
                in: visibleFrame,
                margin: 8
            )
        let bubbleAnchor = isDraggableListeningPill ? pillPos : center
        let liveFloatingActors = model.floatingActors
        let anchoredActors: [(actor: ActorSeen, anchor: CGPoint)] = liveFloatingActors.compactMap { actor in
            guard let pt = model.cursorAnchor(for: actor) else { return nil }
            return (actor, pt)
        }
        let anchoredIDs = Set(anchoredActors.map { $0.actor.id })
        let dockedActors = liveFloatingActors.filter { !anchoredIDs.contains($0.id) }

        ZStack(alignment: .topLeading) {
            Color.clear
            TimelineView(.animation(paused: timelinePaused)) { _ in
                let liveTime = Theme.Motion.reduce ? pose.time : BuddyModel.now
                LivingPerimeterAuraView(
                    level: model.micLevel,
                    time: liveTime,
                    active: model.state == .listening,
                    hideForCapture: model.hideForCapture
                )
            }
            if !model.ink.isEmpty { InkLayer(inks: model.ink, origin: origin, time: pose.time) }
            if !model.visiblePlacedItems.isEmpty {
                PlacedItemsLayer(items: model.visiblePlacedItems, origin: origin, size: size)
            }
            if !pose.trail.isEmpty && !Theme.Motion.reduce {
                Canvas { ctx, _ in
                    for d in pose.trail {
                        let p = local(d.point)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - d.size / 2, y: p.y - d.size / 2, width: d.size, height: d.size)),
                                 with: .color(Theme.Palette.canopy.opacity(d.alpha)))
                    }
                }
                .allowsHitTesting(false)
            }
            if let r = model.ripple {
                let k = max(0, (pose.time - r.time) / 0.6)
                Circle().stroke(Theme.Palette.canopy, lineWidth: 2)
                    .frame(width: 26, height: 26)
                    .scaleEffect(0.4 + 1.2 * k)
                    .opacity(max(0, 0.7 * (1 - k)))
                    .position(local(r.point))
                    .allowsHitTesting(false)
            }
            if model.visible && onThisScreen {
                TimelineView(.animation(paused: timelinePaused)) { _ in
                    let liveTime = (Theme.Motion.reduce || timelinePaused) ? pose.time : BuddyModel.now
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        if showOrb {
                            BuddyView(state: model.state, micLevel: model.micLevel, time: liveTime, breath: 0,
                                      burst: model.burstStart.map { pose.time - $0 })
                                .scaleEffect(pose.scale, anchor: UnitPoint(x: 16 / 28, y: 16 / 28))
                                .rotationEffect(.degrees(pose.tilt), anchor: UnitPoint(x: 16 / 28, y: 16 / 28))
                                .livingMaterialize(visible: model.visible, active: false)
                                .position(x: tip.x - 3 + 14 + pose.shake, y: tip.y - 3 + 14)
                                .allowsHitTesting(false)
                        }
                        if let b = model.bubble {
                            let bubbleWidth = SpeechBubble.maxBubbleWidth
                            let flip = bubbleAnchor.x + 24 + bubbleWidth > size.width
                            let w: CGFloat = bubbleWidth + 8, h: CGFloat = 160
                            // Bubble sits 16 pt from the body centre (bubble edge 24 pt).
                            let x = flip ? bubbleAnchor.x - 16 - w / 2 : bubbleAnchor.x + 16 + w / 2
                            SpeechBubble(bubble: b, time: pose.time, tailOnLeft: !flip)
                                .livingMaterialize(visible: model.visible, active: livingActive)
                                .frame(width: w, height: h, alignment: flip ? .trailing : .leading)
                                .position(x: x, y: bubbleAnchor.y)
                                .allowsHitTesting(false)
                        }
                        // Unified listening pill floats smoothly and can be dragged anywhere inside `visibleFrame`.
                        pillInteractiveView(
                            time: model.confirm != nil ? pose.time : liveTime,
                            draggable: isDraggableListeningPill,
                            anchor: pillAnchor,
                            dockedActors: dockedActors
                        )
                        .livingMaterialize(visible: model.visible, active: false)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: PillFrameKey.self, value: g.frame(in: .named("overlay")))
                        })
                        .frame(width: 720, height: 60)
                        .position(x: pillPos.x, y: pillPos.y)
                        .offset(x: liveDragDelta.width, y: liveDragDelta.height)
                    }
                }
            }

            // Floating on-screen per-actor cursors / avatars anchored at their live screen coordinates.
            if model.visible && !anchoredActors.isEmpty {
                ForEach(anchoredActors, id: \.actor.id) { entry in
                    let localPt = local(entry.anchor)
                    if CGRect(origin: .zero, size: size).insetBy(dx: -80, dy: -80).contains(localPt) {
                        let clampedPt = CGPoint(
                            x: min(max(visibleFrame.minX + 70, localPt.x), max(visibleFrame.minX + 70, visibleFrame.maxX - 70)),
                            y: min(max(visibleFrame.minY + 24, localPt.y), max(visibleFrame.minY + 24, visibleFrame.maxY - 24))
                        )
                        FloatingActorCursorBadge(
                            actor: entry.actor,
                            connectedNames: model.connectedActorNames,
                            speechLevel: model.micLevel,
                            selected: actionState.actor?.id == entry.actor.id,
                            showCursorArrow: true
                        ) { expandMessage in
                            let fallbackRect = CGRect(
                                x: origin.x + clampedPt.x - 56,
                                y: origin.y + clampedPt.y - 15,
                                width: 112,
                                height: 30
                            )
                            let rect = model.actorBadgeRects[entry.actor.id] ?? fallbackRect
                            model.onActorBadgeInteract?(entry.actor, rect, expandMessage)
                        }
                        .background(GeometryReader { g in
                            Color.clear.preference(
                                key: ActorBadgeFramesKey.self,
                                value: [entry.actor.id: g.frame(in: .named("overlay"))]
                            )
                        })
                        .position(x: clampedPt.x, y: clampedPt.y)
                    }
                }
            }
        }
        .coordinateSpace(name: "overlay")
        .frame(width: size.width, height: size.height)
        .onPreferenceChange(PillFrameKey.self) { r in
            // Skip hit-rect & size churn while actively dragging — `isDraggingPill` already holds mouse capture.
            guard !model.isDraggingPill else { return }
            if !r.isNull && !r.isEmpty && model.visible && onThisScreen {
                if abs(measuredPillSize.width - r.size.width) > 0.5 || abs(measuredPillSize.height - r.size.height) > 0.5 {
                    measuredPillSize = r.size
                }
                model.setPillRect(r.offsetBy(dx: origin.x, dy: origin.y), for: displayID)
            } else {
                model.setPillRect(nil, for: displayID)
            }
        }
        .onPreferenceChange(ActorBadgeFramesKey.self) { localRects in
            guard model.visible else {
                model.setActorBadgeRects([:], for: displayID)
                return
            }
            var globalRects: [String: CGRect] = [:]
            for (actorID, r) in localRects where !r.isNull && !r.isEmpty {
                globalRects[actorID] = r.offsetBy(dx: origin.x, dy: origin.y)
            }
            model.setActorBadgeRects(globalRects, for: displayID)
        }
        .onChange(of: model.visible) { _, visible in
            if !visible {
                model.setPillRect(nil, for: displayID)
                model.setActorBadgeRects([:], for: displayID)
                releasePillInteraction()
            }
        }
        .onChange(of: isDraggableListeningPill) { _, draggable in
            if !draggable {
                releasePillInteraction()
            }
        }
        .onDisappear {
            model.setPillRect(nil, for: displayID)
            model.setActorBadgeRects([:], for: displayID)
            releasePillInteraction()
        }
        .accessibilityHidden(model.confirm == nil && liveFloatingActors.isEmpty)
    }

    @ViewBuilder
    private func pillInteractiveView(
        time: Double,
        draggable: Bool,
        anchor: CGPoint,
        dockedActors: [ActorSeen]
    ) -> some View {
        let base = PillContent(
            model: model,
            time: time,
            dockedActors: dockedActors,
            selectedActorID: actionState.actor?.id,
            onInteractActor: { actor, expandMessage in
                let fallbackRect = model.pillRect ?? CGRect(
                    x: origin.x + anchor.x - 56,
                    y: origin.y + anchor.y - 15,
                    width: 112,
                    height: 30
                )
                let rect = model.actorBadgeRects[actor.id] ?? fallbackRect
                model.onActorBadgeInteract?(actor, rect, expandMessage)
            }
        )
        if draggable {
            base
                .onHover { inside in
                    hoveringListeningPill = inside
                    updatePillCursor(hovering: inside, dragging: model.isDraggingPill)
                }
                .onTapGesture(count: 2) {
                    withAnimation(Theme.Motion.snappy) {
                        liveDragDelta = .zero
                        model.resetFloatingPillPosition()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .named("overlay"))
                        .onChanged { value in
                            let start: CGSize
                            if let existing = dragStartOffset {
                                start = existing
                            } else {
                                start = model.floatingPillOffset
                                dragStartOffset = start
                                model.isDraggingPill = true
                                updatePillCursor(hovering: hoveringListeningPill, dragging: true)
                            }
                            let update = Self.clampedDragUpdate(
                                startOffset: start,
                                translation: value.translation,
                                anchor: anchor,
                                pillSize: measuredPillSize,
                                in: visibleFrame
                            )
                            var tx = Transaction(animation: nil)
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                liveDragDelta = update.liveDelta
                            }
                        }
                        .onEnded { value in
                            let start = dragStartOffset ?? model.floatingPillOffset
                            let update = Self.clampedDragUpdate(
                                startOffset: start,
                                translation: value.translation,
                                anchor: anchor,
                                pillSize: measuredPillSize,
                                in: visibleFrame
                            )
                            var tx = Transaction(animation: nil)
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                liveDragDelta = .zero
                                model.setFloatingPillOffset(update.committedOffset, persist: true)
                            }
                            let finalLocalRect = CGRect(
                                x: update.committedCenter.x - measuredPillSize.width * 0.5,
                                y: update.committedCenter.y - measuredPillSize.height * 0.5,
                                width: measuredPillSize.width,
                                height: measuredPillSize.height
                            )
                            model.setPillRect(finalLocalRect.offsetBy(dx: origin.x, dy: origin.y), for: displayID)
                            dragStartOffset = nil
                            model.isDraggingPill = false
                            updatePillCursor(hovering: hoveringListeningPill, dragging: false)
                        }
                )
        } else {
            base
        }
    }
}

/// All ink on one screen, drawn in one canvas. Shapes are clipped to their
/// `clip` rects (the target app's windows); labels are not, so a label next
/// to a window edge stays readable.
struct InkLayer: View {
    let inks: [BuddyModel.Ink]
    let origin: CGPoint
    let time: Double

    var body: some View {
        Canvas { ctx, size in
            for ink in inks {
                var c = ctx
                c.opacity = ink.opacity(at: time)
                let r = ink.rect.offsetBy(dx: -origin.x, dy: -origin.y)
                if let clip = ink.clip, ink.shape != "label" {
                    var p = Path()
                    for w in clip { p.addRect(w.offsetBy(dx: -origin.x, dy: -origin.y)) }
                    c.clip(to: p)
                }
                switch ink.shape {
                case "circle":
                    c.stroke(Path(ellipseIn: r), with: .color(ink.color), lineWidth: 3)
                case "highlight":
                    let p = Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: 6)
                    c.fill(p, with: .color(ink.color.opacity(0.14)))
                    c.stroke(p, with: .color(ink.color), lineWidth: 2.5)
                case "arrow":
                    guard let e = ink.end else { continue }
                    Self.arrow(&c, from: r.origin, to: CGPoint(x: e.x - origin.x, y: e.y - origin.y), color: ink.color)
                case "label":
                    Self.label(&c, ink.text ?? "", near: r, size: size, color: ink.color)
                case "text":
                    c.draw(c.resolve(Text(ink.text ?? "").font(Theme.Typography.headline).foregroundColor(ink.color)),
                           at: CGPoint(x: r.midX, y: r.midY))
                case "target-lock":
                    let layout = LivingSignalMath.cornerBracketLayout(rect: r, progress: 1.0)
                    var brackets = Path()
                    for corner in layout.corners {
                        brackets.move(to: corner.start)
                        brackets.addLine(to: corner.vertex)
                        brackets.addLine(to: corner.end)
                    }
                    c.stroke(brackets, with: .color(ink.color),
                             style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                default:  // rect (inspect)
                    c.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(ink.color),
                             style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
        }
        .allowsHitTesting(false)
    }

    static func arrow(_ c: inout GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        let angle = atan2(b.y - a.y, b.x - a.x), head: CGFloat = 14
        var line = Path()
        line.move(to: a)
        line.addLine(to: CGPoint(x: b.x - cos(angle) * head * 0.6, y: b.y - sin(angle) * head * 0.6))
        c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var tip = Path()
        tip.move(to: b)
        tip.addLine(to: CGPoint(x: b.x - cos(angle - .pi / 7) * head, y: b.y - sin(angle - .pi / 7) * head))
        tip.addLine(to: CGPoint(x: b.x - cos(angle + .pi / 7) * head, y: b.y - sin(angle + .pi / 7) * head))
        tip.closeSubpath()
        c.fill(tip, with: .color(color))
    }

    /// A bubble below the target (above it near the bottom edge), kept on screen.
    static func label(_ c: inout GraphicsContext, _ text: String, near r: CGRect, size: CGSize, color: Color) {
        guard !text.isEmpty else { return }
        let t = c.resolve(Text(text).font(Theme.Typography.headline).foregroundColor(.white))
        let m = t.measure(in: CGSize(width: 280, height: 60))
        let w = m.width + 20, h = m.height + 10
        let below = r.maxY + 10 + h < size.height
        let x = min(max(8, r.midX - w / 2), size.width - w - 8)
        let y = below ? r.maxY + 10 : r.minY - 10 - h
        let box = CGRect(x: x, y: y, width: w, height: h)
        c.fill(Path(roundedRect: box, cornerRadius: h / 2), with: .color(color))
        c.draw(t, in: box.insetBy(dx: 10, dy: 5))
    }
}

/// Renders canonical screen-layer placed items (tools/drive-the-screen put-item.mjs) independently of the
/// orange buddy cursor: persistent on-screen text, notes, badges, and cards stay readable on screen until cleared.
struct PlacedItemsLayer: View {
    let items: [PlacedItem]
    let origin: CGPoint
    let size: CGSize

    private var dockedItems: [PlacedItem] { items.filter { $0.at == nil } }
    private var pinnedItems: [PlacedItem] { items.filter { $0.at != nil } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Docked persistent stack (top-right safe area on primary screen)
            if !dockedItems.isEmpty && origin == .zero {
                VStack(alignment: .trailing, spacing: 8) {
                    ForEach(dockedItems) { item in
                        PlacedItemCard(item: item)
                    }
                }
                .frame(maxWidth: 360, alignment: .trailing)
                .position(x: max(200, size.width - 200), y: min(max(90, CGFloat(dockedItems.count) * 44 + 44), size.height - 60))
            }
            // Pinned items at explicit global coordinates
            ForEach(pinnedItems) { item in
                if let pt = item.at {
                    let lx = CGFloat(pt.x) - origin.x
                    let ly = CGFloat(pt.y) - origin.y
                    if lx >= -40 && lx <= size.width + 40 && ly >= -40 && ly <= size.height + 40 {
                        PlacedItemCard(item: item)
                            .position(
                                x: min(max(170, lx), max(170, size.width - 170)),
                                y: min(max(44, ly), max(44, size.height - 44))
                            )
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

struct PlacedItemCard: View {
    let item: PlacedItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.made_by)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.Palette.canopy)
                Text("· \(item.kind)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.Palette.ink.opacity(0.6))
                Spacer(minLength: 4)
            }
            if let title = item.displayTitle {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink)
            }
            Text(item.displayText)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 340, alignment: .leading)
        .floatingSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), material: .regularMaterial)
        .livingMaterialize(visible: true, active: false)
    }
}

/// Confirmation pill when a confirm is pending, else the label pill + clickable floating actor badges.
struct PillContent: View {
    @ObservedObject var model: BuddyModel
    let time: Double
    var dockedActors: [ActorSeen] = []
    var selectedActorID: String? = nil
    var onInteractActor: ((ActorSeen, Bool) -> Void)? = nil

    var body: some View {
        Group {
            if let c = model.confirm {
                ConfirmPill(summary: c.summary, remaining: c.remaining(at: time), total: c.total, hovering: c.hoverStart != nil,
                            onApprove: { model.answerConfirm(true, source: $0) }, onCancel: { model.answerConfirm(false) })
                    .onHover { model.hoverConfirm($0) }
            } else if model.state == .listening || (model.state != .idle && !model.labelText.isEmpty) {
                HStack(spacing: 8) {
                    LabelPill(state: model.state, text: model.labelText, time: time, micLevel: model.micLevel, onStop: { model.onStop?() })
                    if !dockedActors.isEmpty {
                        FloatingActorStrip(
                            actors: dockedActors,
                            connectedNames: model.connectedActorNames,
                            speechLevel: model.micLevel,
                            selectedActorID: selectedActorID
                        ) { actor, expandMessage in
                            onInteractActor?(actor, expandMessage)
                        }
                    }
                }
            } else if !dockedActors.isEmpty {
                FloatingActorStrip(
                    actors: dockedActors,
                    connectedNames: model.connectedActorNames,
                    speechLevel: model.micLevel,
                    selectedActorID: selectedActorID
                ) { actor, expandMessage in
                    onInteractActor?(actor, expandMessage)
                }
            } else if !model.seatLabel.isEmpty {
                // Fallback when no structured ActorSeen rows have arrived yet.
                Text(model.seatLabel).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .floatingSurface(Capsule(), material: .ultraThinMaterial)
                    .fixedSize()
                    .accessibilityLabel("AIs: \(model.seatLabel)")
            }
        }
        .animation(Theme.Motion.snappy, value: model.state)
    }
}

/// Owns the overlay windows and steps the model at 60 Hz.
public final class OverlayController {
    public let model: BuddyModel
    /// The drawing layer: shapes, ink and the answer card (DrawOverlay.swift).
    public let drawing = DrawOverlayController()
    /// Lightweight anchored floating `NSPanel` for clicking/right-clicking on-screen actor badges.
    public let floatingActorActions = FloatingActorActionController()
    /// Callback bridge from floating on-screen actor badges to `AppState` (or tests).
    public var actorActions = FloatingActorActionHandlers()
    var panels: [OverlayPanel] = []
    var timer: Timer?
    var observer: NSObjectProtocol?

    public init(model: BuddyModel = BuddyModel()) {
        self.model = model
        self.model.onActorBadgeInteract = { [weak self] actor, anchorRect, expandMessage in
            self?.presentActorActions(for: actor, anchorRect: anchorRect, expandMessage: expandMessage)
        }
        self.floatingActorActions.isPointInActorBadge = { [weak self] quartzPt in
            guard let self else { return false }
            return Self.interactiveActorBadgeHitRects(
                visible: self.model.visible,
                actorBadgeRects: self.model.actorBadgeRects
            ).contains(where: { $0.contains(quartzPt) })
        }
    }

    /// Presents the floating `ActorQuickActionCard` anchored to a clicked/right-clicked actor cursor badge.
    public func presentActorActions(
        for actor: ActorSeen,
        anchorRect: CGRect,
        expandMessage: Bool = false,
        openPanelWindow: Bool = true
    ) {
        floatingActorActions.present(
            actor: actor,
            anchorRect: anchorRect,
            connectedNames: model.connectedActorNames,
            speechLevel: model.micLevel,
            expandMessage: expandMessage,
            handlers: actorActions,
            openPanelWindow: openPanelWindow
        )
    }

    public func dismissActorActions() {
        floatingActorActions.dismiss()
    }

    public func show() {
        drawing.show()
        rebuild()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.drawing.rebuild()
                self?.rebuild()
            }
        }
    }

    public func hide() {
        timer?.invalidate()
        timer = nil
        floatingActorActions.dismiss()
        panels.forEach { $0.orderOut(nil) }
        OwnWindows.setTakingClicks([])
        drawing.hide()
    }

    /// Let the model see Freefall: include the overlay in screen capture.
    public func setVisibleToCapture(_ on: Bool) {
        visibleToCapture = on
        model.hideForCapture = on
        panels.forEach { $0.sharingType = on ? .readOnly : .none }
        floatingActorActions.setVisibleToCapture(on)
    }

    /// True when the user lets the model see Freefall: then anything on the
    /// pill can reach the model through a frame.
    public private(set) var visibleToCapture = false

    /// Window numbers to exclude from capture by id (belt and braces).
    public var windowNumbers: [Int] {
        var nums = panels.map(\.windowNumber)
        if let actionNum = floatingActorActions.windowNumber {
            nums.append(actionNum)
        }
        return nums
    }

    /// Screen-local Quartz visible frame (excluding menu bar & Dock) for a display.
    static func localVisibleFrame(
        for screen: NSScreen,
        displayBounds: CGRect,
        mainDisplayHeight: CGFloat = CGDisplayBounds(CGMainDisplayID()).height
    ) -> CGRect {
        let vf = screen.visibleFrame
        let quartz = CGRect(
            x: vf.minX,
            y: mainDisplayHeight - vf.maxY,
            width: vf.width,
            height: vf.height
        )
        let local = quartz.offsetBy(dx: -displayBounds.origin.x, dy: -displayBounds.origin.y)
        let bounds = CGRect(origin: .zero, size: displayBounds.size)
        let clipped = local.intersection(bounds)
        return clipped.isNull || clipped.isEmpty ? bounds : clipped
    }

    /// Global hit-test rectangle covering the visible interactive pill (floating listening pill, status pill,
    /// or Confirm pill), or `nil` when hidden/absent so every pixel stays 100% click-through.
    public static func interactivePillHitRect(
        visible: Bool,
        pillRect: CGRect?,
        padding: CGFloat = 4
    ) -> CGRect? {
        guard visible, let rect = pillRect, !rect.isNull, !rect.isEmpty else { return nil }
        return rect.insetBy(dx: -padding, dy: -padding)
    }

    /// Global hit-test rectangles covering interactive floating actor cursor/avatar pills,
    /// or empty when hidden so every empty screen pixel remains 100% click-through.
    public static func interactiveActorBadgeHitRects(
        visible: Bool,
        actorBadgeRects: [String: CGRect],
        padding: CGFloat = 4
    ) -> [CGRect] {
        guard visible else { return [] }
        return actorBadgeRects.values.compactMap { rect in
            guard !rect.isNull, !rect.isEmpty else { return nil }
            return rect.insetBy(dx: -padding, dy: -padding)
        }
    }

    /// All interactive hit-test rectangles on the overlay (companion pill + floating actor cursor badges).
    public static func interactiveHitRects(
        visible: Bool,
        pillRect: CGRect?,
        actorBadgeRects: [String: CGRect] = [:],
        padding: CGFloat = 4
    ) -> [CGRect] {
        var rects: [CGRect] = []
        if let pill = interactivePillHitRect(visible: visible, pillRect: pillRect, padding: padding) {
            rects.append(pill)
        }
        rects.append(contentsOf: interactiveActorBadgeHitRects(visible: visible, actorBadgeRects: actorBadgeRects, padding: padding))
        return rects
    }

    /// True when the overlay panel must accept mouse events (hovering over the interactive pill,
    /// hovering over a floating actor cursor/avatar badge, or actively dragging the pill).
    /// Empty desktop space ALWAYS returns `false` so `ignoresMouseEvents` stays `true`.
    public static func shouldCaptureMouseEvents(
        pointer: CGPoint,
        visible: Bool,
        pillRect: CGRect?,
        actorBadgeRects: [String: CGRect] = [:],
        isDraggingPill: Bool
    ) -> Bool {
        if isDraggingPill { return true }
        let hitRects = interactiveHitRects(visible: visible, pillRect: pillRect, actorBadgeRects: actorBadgeRects)
        return hitRects.contains(where: { $0.contains(pointer) })
    }

    func rebuild() {
        for p in panels {
            p.orderOut(nil)
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: false)  // the number may go to another window of ours
        }
        let mainH = CGDisplayBounds(CGMainDisplayID()).height
        panels = NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            let p = OverlayPanel(screen: screen, displayID: id)
            let b = CGDisplayBounds(id)
            let localVisible = Self.localVisibleFrame(for: screen, displayBounds: b, mainDisplayHeight: mainH)
            let host = NSHostingView(rootView: OverlayRootView(
                model: model,
                actionState: floatingActorActions.state,
                displayID: id,
                origin: b.origin,
                size: b.size,
                visibleFrame: localVisible
            ))
            p.contentView = host
            p.orderFrontRegardless()
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: p.ignoresMouseEvents)
            return p
        }
    }

    func step() {
        let pointer = Displays.pointer
        model.advance(pointer: pointer)
        drawing.step(pointer: pointer, now: model.pose.time)
        if floatingActorActions.isPresented {
            floatingActorActions.state.speechLevel = model.micLevel
        }
        // Safety guard: if the mouse button was released outside our panel, never stay stuck in drag mode.
        if model.isDraggingPill && NSEvent.pressedMouseButtons == 0 {
            model.isDraggingPill = false
        }
        // Clicks pass through everywhere except over the floating pill, interactive floating actor badges, or during a drag.
        let hitRects = Self.interactiveHitRects(
            visible: model.visible,
            pillRect: model.pillRect,
            actorBadgeRects: model.actorBadgeRects
        )
        // Interactive pills take clicks once the pointer reaches them, so drive mode
        // treats them as windows on top even while the panel lets clicks through everywhere else.
        OwnWindows.setTakingClicks(hitRects)
        let captureMouse = Self.shouldCaptureMouseEvents(
            pointer: pointer,
            visible: model.visible,
            pillRect: model.pillRect,
            actorBadgeRects: model.actorBadgeRects,
            isDraggingPill: model.isDraggingPill
        )
        for p in panels where p.ignoresMouseEvents == captureMouse {
            p.ignoresMouseEvents = !captureMouse
        }
    }
}
