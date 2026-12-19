import XdiveClient
import XdiveCore
import SwiftUI

private struct PopoverShotStaticKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True only inside `ImageRenderer` screenshot captures where AppKit-backed views
    /// need deterministic frames. Always false in the live app.
    var popoverShotStatic: Bool {
        get { self[PopoverShotStaticKey.self] }
        set { self[PopoverShotStaticKey.self] = newValue }
    }
}

/// Menu-bar popover: ultra-calm, zero-repetition Liquid Glass command jewel.
/// Width 360, height <= 420.
struct PopoverView: View {
    /// Fixed horizontal width so no child can ever widen or clip the menu-bar popover.
    static let fixedWidth: CGFloat = 360
    /// Hard compact ceiling so the popover never overflows the screen.
    static let maxCompactHeight: CGFloat = 420
    /// Continuous corner radius of the unified popover card silhouette.
    static let cornerRadius: CGFloat = PopoverBubbleShape.defaultCornerRadius
    /// Height of the seamless top arrow caret pointing at the menu-bar icon.
    static let arrowHeight: CGFloat = PopoverBubbleShape.defaultArrowHeight

    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var openGuide: () -> Void = {}
    /// The tallest the box may be on the screen it opens on (`CommandBox.maxHeight`);
    /// nil for previews and `--shot` renders. Always bounded by `maxCompactHeight`.
    var maximumHeight: CGFloat?
    /// Step trace is collapsed by default so the active card reads cleanly in 0.5 seconds.
    var initialStepsExpanded: Bool = false
    /// Whether to include the seamless top arrow caret (true in the menu-bar popover
    /// and screenshots; false in the detached floating fallback window).
    var showArrow: Bool = true
    /// Horizontal center of the top arrow caret in local coordinates (`0...fixedWidth`).
    /// `nil` centers the caret at `fixedWidth / 2`.
    var arrowOffsetX: CGFloat? = nil

    @ViewState private var activityHeight: CGFloat = 0
    @State private var stepsExpanded: Bool
    @State private var focusedActorID: String?
    @State private var stepsHovered = false
    @State private var micHovered = false
    @ViewState private var inviteCopied = false
    @ViewState private var inviteHovered = false
    @ViewState private var installedHarnesses: [InstalledHarnessItem] = []
    @ViewState private var loadingHarnesses = false
    @ViewState private var openInPresented = false
    @ViewState private var messageExpanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.popoverShotStatic) private var shotStatic

    init(
        state: AppState,
        openSettings: @escaping () -> Void = {},
        openHistory: @escaping () -> Void = {},
        openGuide: @escaping () -> Void = {},
        maximumHeight: CGFloat? = nil,
        initialStepsExpanded: Bool = false,
        showArrow: Bool = true,
        arrowOffsetX: CGFloat? = nil
    ) {
        self.state = state
        self.openSettings = openSettings
        self.openHistory = openHistory
        self.openGuide = openGuide
        self.maximumHeight = maximumHeight
        self.initialStepsExpanded = initialStepsExpanded
        self.showArrow = showArrow
        self.arrowOffsetX = arrowOffsetX
        _stepsExpanded = State(initialValue: initialStepsExpanded)
    }

    /// Effective vertical ceiling when hosted in the menu-bar popover or floating panel.
    var effectiveMaxHeight: CGFloat? {
        maximumHeight.map { min($0, Self.maxCompactHeight) }
    }

    private var connectedActorNames: Set<String> {
        Set(state.agentNames).union(state.seatsByAgent.keys)
    }

    private var liveAgents: ActiveActors.Strip {
        ActiveActors.strip(from: state.actors, connectedNames: connectedActorNames)
    }

    private var hasActivity: Bool {
        state.answer != nil || state.current != nil
    }

    private var isLiveOn: Bool { state.live || state.handsFree }

    private var isActivelyEngaged: Bool {
        state.listening || isLiveOn || state.menuBarActivity.isActive
    }

    private var focusedActor: ActorSeen? {
        guard let id = focusedActorID else { return nil }
        return liveAgents.visible.first(where: { $0.id == id })
    }

    private var controlSocketPort: Int {
        if let port = state.brain.listeningPort { return port }
        if let port = URL(string: state.brainURL)?.port { return port }
        return 8765
    }

    private var controlSocketPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".xdive/control-\(controlSocketPort).sock").path
    }

    private func copyInviteAndAttach() {
        let line = GroupCallInvite.line(port: controlSocketPort)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(line, forType: .string)
        withAnimation(Theme.Motion.snappy) {
            inviteCopied = true
        }
        let socketPath = controlSocketPath
        Task {
            _ = try? await BrainControlSocketClient.send(
                socketPath: socketPath,
                payload: ["op": "attach_all_harnesses"],
                timeoutSeconds: 4.0
            )
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            withAnimation(Theme.Motion.snappy) {
                inviteCopied = false
            }
        }
    }

    private func loadInstalledHarnesses(for actor: ActorSeen) {
        let socketPath = controlSocketPath
        loadingHarnesses = true
        var payload: [String: Any] = [
            "op": "installed_harnesses",
            "actor_id": actor.id,
        ]
        if let provider = actor.provider {
            payload["provider"] = provider
        }
        Task { @MainActor in
            defer { loadingHarnesses = false }
            guard let reply = try? await BrainControlSocketClient.send(
                socketPath: socketPath,
                payload: payload,
                timeoutSeconds: 4.0
            ),
            let rawList = reply["harnesses"],
            let data = try? JSONSerialization.data(withJSONObject: rawList),
            let decoded = try? JSONDecoder().decode([InstalledHarnessItem].self, from: data) else {
                return
            }
            installedHarnesses = decoded
        }
    }

    private func openActor(_ actor: ActorSeen, in harness: InstalledHarnessItem) {
        let socketPath = controlSocketPath
        var payload: [String: Any] = [
            "op": "actor_open_in",
            "actor_id": actor.id,
            "actor_name": actor.name,
            "harness_id": harness.id,
        ]
        if let provider = actor.provider {
            payload["provider"] = provider
        }
        Task {
            _ = try? await BrainControlSocketClient.send(
                socketPath: socketPath,
                payload: payload,
                timeoutSeconds: 5.0
            )
        }
    }

    private func sendMessage(to actor: ActorSeen, text: String) async -> Bool {
        let socketPath = controlSocketPath
        let payload: [String: Any] = [
            "op": "actor_steer",
            "actor_id": actor.id,
            "text": text,
            "modality": "text",
        ]
        let reply = try? await BrainControlSocketClient.send(
            socketPath: socketPath,
            payload: payload,
            timeoutSeconds: 5.0
        )
        return (reply?["ok"] as? Bool) ?? false
    }

    private func leaveCall(for actor: ActorSeen) {
        let socketPath = controlSocketPath
        withAnimation(Theme.Motion.snappy) {
            focusedActorID = nil
            openInPresented = false
            messageExpanded = false
        }
        Task {
            _ = try? await BrainControlSocketClient.send(
                socketPath: socketPath,
                payload: ["op": "actor_leave", "actor_id": actor.id],
                timeoutSeconds: 4.0
            )
        }
    }

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        let activeArrowHeight: CGFloat = showArrow ? Self.arrowHeight : 0
        let bubbleShape = PopoverBubbleShape(
            cornerRadius: Self.cornerRadius,
            arrowWidth: PopoverBubbleShape.defaultArrowWidth,
            arrowHeight: activeArrowHeight,
            arrowOffsetX: arrowOffsetX
        )

        ZStack(alignment: .top) {
            popoverGlassBacking

            // Continuous optical prism refraction flowing smoothly from the triangle
            // tip (y = 0) down through the header and softly fading to 0 around y = 140pt.
            // Never clipped internally — the outer PopoverBubbleShape is the single clip.
            prismaticEdgeRefraction
                .frame(width: Self.fixedWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            VStack(spacing: 14) {
                header

                if let note = state.brainNote, state.status != .connected {
                    brainProblem(note)
                }
                if let offer = state.modelOffer {
                    modelOffer(offer)
                }

                askField

                if let note = state.talkMovedNote ?? state.shortcutNote {
                    shortcutNotice(note, dismissable: state.talkMovedNote != nil)
                }
                if let note = state.updateNote {
                    updateNotice(note)
                }

                if hasActivity {
                    if effectiveMaxHeight != nil {
                        ScrollView {
                            activity
                                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                        }
                        .frame(idealHeight: activityHeight, maxHeight: activityHeight)
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        activity
                    }
                }

                footer
            }
            .padding(.top, activeArrowHeight + 16)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .frame(width: Self.fixedWidth)
        }
        .frame(width: Self.fixedWidth)
        .frame(maxHeight: effectiveMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(bubbleShape)
        .overlay(
            bubbleShape
                .inset(by: 0.75)
                .strokeBorder(popoverSpecularRim, lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .overlay(
            bubbleShape
                .strokeBorder(P.glassBorder, lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .contentShape(bubbleShape)
        .animation(.easeOut(duration: 0.18), value: stepsExpanded)
        .animation(Theme.Motion.snappy, value: focusedActorID)
    }

    /// Crisp high-contrast Liquid Glass backing spanning the entire unified
    /// `PopoverBubbleShape` (from the triangle apex at `y = 0` to the bottom edge)
    /// with a gentle continuous top-to-bottom depth gradient and zero interior seams.
    private var popoverGlassBacking: some View {
        let solid = Theme.Accessibility.reduceTransparency || Theme.Accessibility.increaseContrast
        return Group {
            if solid {
                P.surface
            } else {
                ZStack {
                    P.popoverGlassBacking
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.045), Color.white.opacity(0.012), Color.clear]
                            : [Color.white.opacity(0.42), Color.white.opacity(0.10), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
    }

    /// Subtle inner top-edge specular catchlight that follows the unified
    /// `PopoverBubbleShape` contour up into the arrow tip and dissolves smoothly.
    private var popoverSpecularRim: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: P.glassRim.opacity(colorScheme == .dark ? 0.55 : 0.85), location: 0.0),
                .init(color: P.glassRim.opacity(colorScheme == .dark ? 0.18 : 0.35), location: 0.18),
                .init(color: Color.clear, location: 0.42),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Continuous optical Liquid Glass prism refraction starting at `y = 0` (so warm
    /// light flows unbroken all the way into the rounded triangle tip) and feathering
    /// smoothly to 0.0 around `y = 140pt` with zero horizontal cut line.
    private var prismaticEdgeRefraction: some View {
        let boost: Double = isActivelyEngaged ? 1.0 : 0.65
        return ZStack(alignment: .top) {
            HStack(spacing: -26) {
                Ellipse()
                    .fill(P.prismWarm.opacity(boost))
                    .frame(width: 124, height: 76)
                    .blur(radius: 34)
                Ellipse()
                    .fill(P.prismCoral.opacity(boost))
                    .frame(width: 108, height: 72)
                    .blur(radius: 36)
                Ellipse()
                    .fill(P.prismViolet.opacity(boost))
                    .frame(width: 104, height: 74)
                    .blur(radius: 36)
                Ellipse()
                    .fill(P.prismCobalt.opacity(boost))
                    .frame(width: 120, height: 76)
                    .blur(radius: 34)
            }
            .offset(x: 8, y: -24)
        }
        .frame(width: Self.fixedWidth, height: 148, alignment: .top)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black.opacity(0.92), location: 0.16),
                    .init(color: .black.opacity(0.46), location: 0.46),
                    .init(color: .black.opacity(0.10), location: 0.78),
                    .init(color: .clear, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var activity: some View {
        VStack(spacing: 10) {
            if let a = state.answer {
                answerCard(a)
            }
            if let t = state.current {
                now(t)
            }
        }
    }

    var statusText: (word: String, color: Color, pulsing: Bool) {
        switch state.status {
        case .off: return ("Offline", P.ink3, false)
        case .connecting: return ("Connecting", P.ink2, true)
        case .unreachable: return ("Offline", P.cutaway, false)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            switch s {
            case .idle: return ("Ready", P.landed, false)
            case .listening: return ("Listening", P.canopy, true)
            case .thinking: return ("Thinking", P.canopy, true)
            case .working: return ("Working", P.canopy, true)
            case .waiting: return ("Waiting", P.ink, true)
            case .paused: return ("Paused", P.ink3, false)
            case .error: return ("Error", P.cutaway, false)
            case .done: return ("Ready", P.landed, false)
            }
        }
    }

    // MARK: - Header (1 clean line: brand + quiet utility icons; zero redundant pills)

    var header: some View {
        let status = statusText
        let showProblem = (state.status != .connected) || (state.menuBarActivity.displayLabel == .error)
        return HStack(spacing: 8) {
            XdiveMark(size: 22)
            Text("xdive")
                .font(.system(size: 14.5, weight: .semibold))
                .tracking(-0.3)
                .foregroundStyle(P.ink)

            if showProblem {
                HStack(spacing: 5) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(status.word)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(P.ink2)
                }
                .help(state.brainNote ?? "Not connected")
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Status: \(status.word)")
            }

            Spacer(minLength: 6)

            Button(action: copyInviteAndAttach) {
                HStack(spacing: 4) {
                    Image(systemName: inviteCopied ? "checkmark" : "plus")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(inviteCopied ? "Copied invite" : "Invite")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(inviteCopied ? P.landed : (inviteHovered ? P.ink : P.ink2))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(inviteCopied ? P.landedSoft : (inviteHovered ? P.glassHover : Color.clear))
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
            }
            .buttonStyle(TactilePressStyle())
            .onHover { inviteHovered = $0 }
            .help("Copy 1-line invite to drop into any chat and attach installed harnesses")
            .accessibilityLabel(inviteCopied ? "Copied invite" : "Invite chat")

            HStack(spacing: 2) {
                GlassActionButton(icon: "clock.arrow.circlepath", tooltip: "History", action: openHistory)
                GlassActionButton(icon: "gearshape", tooltip: "Settings (⌘,)", action: openSettings)
                GlassActionButton(icon: "power", tooltip: "Quit xdive (⌘Q)", destructive: true) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    // MARK: - Living Signal Ribbon (velvety Siri-silk wave with generous vertical breathing room)

    private var speakingActor: ActorSeen? {
        liveAgents.visible.first(where: { $0.speaking })
    }

    var askField: some View {
        let isActiveMic = state.listening || isLiveOn
        let speaker = speakingActor
        let active = isActiveMic || speaker != nil
        let shortcutWords = state.companion.talk.words
        // Always gently undulating and breathing at rest; paused only under Reduce Motion or static PNG shots.
        let paused = reduceMotion || shotStatic
        return Button {
            if state.live {
                state.setLive(false)
            } else if state.listening {
                state.stopListening()
            } else {
                state.startListening()
            }
        } label: {
            TimelineView(.animation(paused: paused)) { ctx in
                popoverWaveContent(at: ctx.date, active: active)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePressStyle())
        .onHover { micHovered = $0 }
        .accessibilityLabel(active ? "Stop listening" : "Talk to xdive")
        .help(active ? "Click to stop listening" : "Click or hold \(shortcutWords) to talk")
    }

    @ViewBuilder
    private func popoverWaveContent(at date: Date, active: Bool) -> some View {
        let t = reduceMotion ? 0.0 : (shotStatic ? 1.45 : date.timeIntervalSinceReferenceDate)
        let rawMic = LivingSignalMath.clamp01(state.overlay.model.micLevel)
        // Live app reads pure real microphone energy (zero fake undulation when silent);
        // static `--shot` preview renders may supply a fixture level so active screenshots stay crisp.
        let level: Double = (shotStatic && active && rawMic < LivingSignalTokens.silenceThreshold) ? 0.45 : rawMic
        let bands: [Double] = (0..<12).map { i in
            let spread = 1.0 - abs(Double(i) - 5.5) / 6.5
            return LivingSignalMath.clamp01(level * (0.65 + 0.35 * spread))
        }

        CenterWaveView(
            signal: bands,
            colors: LivingSignalPalette.screenLookPrism,
            active: active,
            compact: false,
            time: t,
            ribbonCount: 14,
            reduceMotion: reduceMotion
        )
        .frame(maxWidth: .infinity)
    }

    // MARK: - Conditional Notices

    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .center, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.caption).foregroundStyle(P.ink2).lineLimit(2)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton(color: P.canopy)) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }

    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.hold)
                Text(offer.note).font(T.callout).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                Button(offer.title) { if !state.acceptModelOffer() { openSettings() } }.buttonStyle(PrimaryButton())
                if offer.provider != nil {
                    Button("Other models") { openSettings() }.buttonStyle(LinkButton())
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.hold.opacity(0.55), lineWidth: 0.75))
        .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 10.5)).foregroundStyle(P.hold)
            Text(note).font(T.caption).foregroundStyle(P.ink2).lineLimit(2)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton(color: P.ink))
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton(color: P.ink))
            }
        }
    }

    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 10.5)).foregroundStyle(P.sky)
            Text(note).font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton(color: P.ink))
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Active Task & Answer Cards (calm, spacious, zero duplication)

    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                if state.answerIsProblem {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.cutaway)
                        .padding(.top, 3)
                }
                Text(text)
                    .font(.system(size: 13.5, weight: .regular))
                    .lineSpacing(4.5)
                    .tracking(-0.1)
                    .foregroundStyle(P.ink.opacity(0.90))
                    .allowsTightening(false)
                    .multilineTextAlignment(.leading)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                AnswerDismissButton {
                    state.answer = nil
                }
                .offset(x: 3, y: -2)
            }
            HStack(spacing: 4) {
                AnswerMicroActionButton(
                    icon: "doc.on.doc",
                    label: "Copy",
                    tooltip: "Copy answer"
                ) {
                    state.copyAnswer()
                }
                if !state.answerIsProblem {
                    AnswerMicroActionButton(
                        icon: "arrow.turn.down.left",
                        label: "Insert",
                        tooltip: "Types the answer into the focused field through the safety checks."
                    ) {
                        state.insertAnswer()
                    }
                } else {
                    AnswerMicroActionButton(
                        icon: "doc.on.doc",
                        label: "Copy report",
                        tooltip: DiagnosticReport.contents
                    ) {
                        state.copyReport()
                    }
                }
                Spacer(minLength: 8)
                if let note = state.answerNote {
                    Text(note)
                        .font(T.caption)
                        .foregroundStyle(P.ink3)
                }
            }
            .padding(.leading, -6)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(state.answerIsProblem ? P.cutaway.opacity(0.4) : P.glassBorder, lineWidth: 0.5)
        )
    }

    private var activeTaskActor: ActorSeen? {
        liveAgents.visible.first(where: { $0.speaking || !($0.working_on?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) })
    }

    private var activeTaskActorName: String {
        if let actor = activeTaskActor {
            return ActiveActors.shortName(for: actor.name)
        }
        if let seat = state.agentNames.first, !seat.isEmpty { return ActiveActors.shortName(for: seat) }
        return "xdive"
    }

    func now(_ t: TaskRecord) -> some View {
        let waitingCount = t.steps.filter { $0.status == .waiting }.count
        let needsApproval = waitingCount > 0 || state.overlay.model.confirm != nil
        let pendingSummary = state.pendingApprovalSummary?.trimmingCharacters(in: .whitespacesAndNewlines)

        let primaryHeadline: String = {
            if needsApproval, let summary = pendingSummary, !summary.isEmpty {
                return summary.hasSuffix("?") ? summary : "\(summary)?"
            }
            return t.title
        }()

        let quietSubtitle: String? = {
            if needsApproval, let summary = pendingSummary, !summary.isEmpty {
                let cleanTitle = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanTitle.isEmpty && cleanTitle.caseInsensitiveCompare(summary) != .orderedSame {
                    return cleanTitle
                }
                return nil
            }
            if state.menuBarActivity.displayLabel == .paused { return "Paused" }
            if let activeStep = t.steps.first(where: { $0.status == .active }) {
                let text = activeStep.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty && text.caseInsensitiveCompare(t.title) != .orderedSame {
                    return text
                }
            }
            return nil
        }()

        return TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let countdownSecs = state.pendingApprovalCountdownSeconds()
            VStack(alignment: .leading, spacing: 0) {
                // Top line: overlapping actor avatar + model logo stack + name on left, calm single timing signal on right.
                HStack(spacing: 8) {
                    ActorIdentityStack(
                        actorId: activeTaskActorName,
                        size: 26,
                        status: needsApproval ? .needsYou : ((activeTaskActor?.speaking ?? false) ? .speaking : .working),
                        speechLevel: state.overlay.model.micLevel,
                        provider: activeTaskActor.flatMap { ActiveActors.provider(for: $0, fallback: state.provider) } ?? state.provider
                    )
                    Text(activeTaskActorName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    if needsApproval {
                        Text("in \(countdownSecs) s")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(P.hold)
                            .fixedSize()
                    } else {
                        Text(elapsed(t.duration))
                            .font(T.mono.monospacedDigit())
                            .foregroundStyle(P.ink3)
                            .fixedSize()
                        Button { state.stop() } label: {
                            Text("Stop")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(P.ink2)
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .glassControlFace(elevated: true, cornerRadius: Theme.Radius.chip)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel("Stop task")
                        .help("Stop (Esc twice)")
                    }
                }

                // Main line: 1 clear human phrase + quiet subtitle + subtle expandable step toggle.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(primaryHeadline)
                            .font(.system(size: 15, weight: .semibold))
                            .tracking(-0.2)
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        if let quietSubtitle {
                            Text(quietSubtitle)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(P.ink2)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 6)

                    if !t.steps.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                stepsExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(t.steps.count) \(t.steps.count == 1 ? "step" : "steps")")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .rotationEffect(.degrees(stepsExpanded ? 180 : 0))
                            }
                            .foregroundStyle(stepsHovered ? P.ink : P.ink3)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                    .fill(stepsHovered ? P.glassHover : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                        }
                        .buttonStyle(TactilePressStyle())
                        .padding(.trailing, -7)
                        .onHover { stepsHovered = $0 }
                        .accessibilityLabel(stepsExpanded ? "Hide \(t.steps.count) steps" : "Show \(t.steps.count) steps")
                        .accessibilityValue(stepsExpanded ? "Expanded" : "Collapsed")
                        .help(stepsExpanded ? "Hide step trace" : "Inspect \(t.steps.count) steps")
                    }
                }
                .padding(.top, 12)

                // Spacious, zero-duplication action row: pure "Allow" beside subtle "Stop".
                if needsApproval {
                    HStack(spacing: 8) {
                        Button {
                            state.approvePendingAction(source: .click)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Allow")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(P.buttonPrimaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .buttonFace(primary: true, pressed: false, cornerRadius: Theme.Radius.button)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel("Allow")
                        .help("Approve now (auto-runs in \(countdownSecs) s)")

                        Button { state.stop() } label: {
                            Text("Stop")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(P.ink2)
                                .padding(.horizontal, 16)
                                .frame(height: 32)
                                .glassControlFace(elevated: true, cornerRadius: Theme.Radius.button)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel("Stop task")
                        .help("Stop (Esc twice)")
                    }
                    .padding(.top, 14)
                }

                // Expandable developer trace: collapsed by default so the card breathes effortlessly.
                if stepsExpanded && !t.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(t.steps.enumerated()), id: \.element.id) { index, s in
                            stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate, countdownSecs: countdownSecs, hasNext: index < t.steps.count - 1)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(16)
            .glassControlFace(elevated: false, cornerRadius: Theme.Radius.card)
            .animation(Theme.Motion.soft, value: t.steps)
        }
    }

    @ViewBuilder
    func stepRow(_ s: Step, time: Double, countdownSecs: Int, hasNext: Bool) -> some View {
        let content = HStack(spacing: 9) {
            StepGlyph(status: s.status, time: time)
                .overlay(alignment: .bottom) {
                    if hasNext {
                        Rectangle()
                            .fill(P.hairlineStrong)
                            .frame(width: 1, height: 6)
                            .offset(y: 9)
                    }
                }
            Text(s.text)
                .font(s.status == .active || s.status == .waiting ? T.label : T.callout)
                .foregroundStyle(s.status == .todo ? P.ink2 : P.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if s.status == .waiting {
                Text("Waiting")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(P.hold)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000))
                    .font(T.mono.monospacedDigit())
                    .foregroundStyle(P.ink3)
            } else if s.status == .todo {
                Text("Queued")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(P.ink3)
            }
        }
        .frame(height: 25)

        if s.status == .waiting {
            Button {
                state.approvePendingAction(source: .click)
            } label: {
                content
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(P.hold.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .strokeBorder(P.hold.opacity(0.22), lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -6)
            .accessibilityLabel("Allow \(s.text)")
            .help("Click to allow \(s.text) now")
        } else {
            content
                .accessibilityElement(children: .combine)
                .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
        }
    }

    // MARK: - Single Calm Footer Row (teammate chips on left + Live / Talk button on right)

    var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if !liveAgents.visible.isEmpty {
                    TeammatesView(
                        actors: state.actors,
                        connectedNames: connectedActorNames,
                        speechLevel: state.overlay.model.micLevel,
                        attentionActorID: state.hasPendingApproval ? activeTaskActor?.id : nil,
                        focusedActorID: $focusedActorID,
                        showFocusedDetail: false,
                        inviteCopied: inviteCopied,
                        onInvite: { _ in copyInviteAndAttach() },
                        onLeave: { leaveCall(for: $0) },
                        onRename: { state.promptRenameActor($0) },
                        onRequestOpenIn: { actor in
                            loadInstalledHarnesses(for: actor)
                            openInPresented = true
                        },
                        onRequestMessage: { _ in
                            withAnimation(Theme.Motion.snappy) {
                                messageExpanded = true
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(0)
                } else {
                    Text("Hold \(state.companion.talk.display) to talk")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .layoutPriority(0)
                }

                FooterLiveButton(
                    icon: "waveform",
                    label: isLiveOn ? "Live" : "Talk",
                    active: isLiveOn,
                    tooltip: isLiveOn ? (state.liveDetail ?? "Live voice is on — click to stop") : "Talk while xdive watches and acts"
                ) {
                    state.setLive(!isLiveOn)
                }
                .fixedSize()
                .layoutPriority(1)
            }
            .frame(maxWidth: .infinity)

            if let selected = focusedActor {
                FocusedActorDetailStrip(
                    actor: selected,
                    connectedNames: connectedActorNames,
                    installedHarnesses: installedHarnesses,
                    loadingHarnesses: loadingHarnesses,
                    inviteCopied: inviteCopied,
                    openInPresented: $openInPresented,
                    messageExpanded: $messageExpanded,
                    onLoadHarnesses: { loadInstalledHarnesses(for: selected) },
                    onOpenIn: { actor, harness in openActor(actor, in: harness) },
                    onSendMessage: { actor, text in await sendMessage(to: actor, text: text) },
                    onInvite: { _ in copyInviteAndAttach() },
                    onLeave: { leaveCall(for: $0) },
                    onRename: { state.promptRenameActor($0) }
                )
            }
        }
        .onChange(of: focusedActorID) { _, newValue in
            openInPresented = false
            messageExpanded = false
            if let id = newValue, let actor = liveAgents.visible.first(where: { $0.id == id }) {
                loadInstalledHarnesses(for: actor)
            }
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// Clean trailing Live / Talk toggle pill in the single calm footer row.
private struct FooterLiveButton: View {
    let icon: String
    let label: String
    let active: Bool
    let tooltip: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? P.canopy : P.ink2)
                Text(label)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? P.ink : P.ink2)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .glassControlFace(elevated: active, hovered: hovered, cornerRadius: Theme.Radius.button)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Whisper-quiet top-right dismiss control inside `answerCard`.
private struct AnswerDismissButton: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovered ? P.ink2 : P.ink3)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        .fill(hovered ? P.glassHover : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .accessibilityLabel("Dismiss")
        .help("Dismiss")
    }
}

/// Sleek, whisper-quiet borderless micro-action control inside `answerCard`
/// (compact icon + 11.5pt medium label, subtle hover tint only — zero chunky pill boxes).
private struct AnswerMicroActionButton: View {
    let icon: String
    let label: String
    let tooltip: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(hovered ? P.ink : P.ink2)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(hovered ? P.glassHover : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(label)
    }
}

/// Live horizontal arrow-caret anchor shared between `AppDelegate`'s borderless
/// `PopoverPanel` and SwiftUI `PopoverView` so clamping near display edges updates
/// the caret offset seamlessly without tearing down the view hierarchy.
final class PopoverAnchorState: ObservableObject {
    @Published var arrowOffsetX: CGFloat?
}

/// Transparent shadow-bleed container for `PopoverPanel`: SwiftUI draws the clean
/// ambient shadow around the unified `PopoverBubbleShape` while reporting layout
/// height changes back to AppKit so the arrow tip stays pinned beneath the `X` icon.
struct PopoverPanelHostView: View {
    @ObservedObject var anchor: PopoverAnchorState
    let buildContent: (CGFloat?) -> PopoverView
    let onSizeChange: (CGSize) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        buildContent(anchor.arrowOffsetX)
            .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
                guard size.width > 0, size.height > 0 else { return }
                onSizeChange(size)
            }
            .shadow(
                color: Color.black.opacity(isDark ? 0.58 : 0.16),
                radius: 20,
                x: 0,
                y: 12
            )
            .shadow(
                color: Color.black.opacity(isDark ? 0.32 : 0.07),
                radius: 3,
                x: 0,
                y: 1
            )
            .padding(.top, PopoverPlacement.shadowTop)
            .padding(.bottom, PopoverPlacement.shadowBottom)
            .padding(.horizontal, PopoverPlacement.shadowHorizontal)
    }
}
