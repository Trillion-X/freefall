import XdiveClient
import XdiveCore
import SwiftUI

private struct PopoverShotStaticKey: EnvironmentKey { static let defaultValue = false }
private struct PopoverControlsInitiallyOpenKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True only inside `ImageRenderer` screenshot captures where AppKit-backed `TextField`
    /// renders a yellow placeholder box. Always false in the live app.
    var popoverShotStatic: Bool {
        get { self[PopoverShotStaticKey.self] }
        set { self[PopoverShotStaticKey.self] = newValue }
    }

    /// True only for expanded-drawer screenshot captures. Always false at rest in the live app.
    var popoverControlsInitiallyOpen: Bool {
        get { self[PopoverControlsInitiallyOpenKey.self] }
        set { self[PopoverControlsInitiallyOpenKey.self] = newValue }
    }
}

/// Menu-bar popover: calm, ultra-clean Liquid Glass command jewel at rest
/// with 1-click progressive disclosure for modes, live agents, and power controls.
/// Width 360, height <= 420.
struct PopoverView: View {
    /// Hard compact ceiling so the popover never overflows the screen.
    static let maxCompactHeight: CGFloat = 420

    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var openGuide: () -> Void = {}
    /// The tallest the box may be on the screen it opens on (`CommandBox.maxHeight`);
    /// nil for previews and `--shot` renders. Always bounded by `maxCompactHeight`.
    var maximumHeight: CGFloat?
    /// Progressive disclosure drawer: collapsed at rest for zero visual noise;
    /// 1 click opens mode switch, live agents, and quick capability toggles.
    var initialControlsOpen: Bool = false
    @ViewState private var activityHeight: CGFloat = 0
    @State private var controlsOpen: Bool
    @State private var statusPulse = false
    @State private var controlsHovered = false
    @State private var micHovered = false
    @FocusState var askFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.popoverShotStatic) private var shotStatic

    init(
        state: AppState,
        openSettings: @escaping () -> Void = {},
        openHistory: @escaping () -> Void = {},
        openGuide: @escaping () -> Void = {},
        maximumHeight: CGFloat? = nil,
        initialControlsOpen: Bool = false
    ) {
        self.state = state
        self.openSettings = openSettings
        self.openHistory = openHistory
        self.openGuide = openGuide
        self.maximumHeight = maximumHeight
        self.initialControlsOpen = initialControlsOpen
        _controlsOpen = State(initialValue: initialControlsOpen)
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

    private var liveAgentCount: Int {
        liveAgents.visible.count + liveAgents.overflowCount
    }

    private var workingAgentCount: Int {
        let activeInStrip = liveAgents.visible.filter {
            $0.speaking || !($0.working_on?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }.count
        return activeInStrip + liveAgents.overflowCount
    }

    /// Pending items awaiting a single user OK (confirmations, offers, or reconnects).
    private var needsYouCount: Int {
        var count = 0
        if case .unreachable = state.status { count += 1 }
        if state.modelOffer != nil { count += 1 }
        let waitingSteps = state.current?.steps.filter { $0.status == .waiting }.count ?? 0
        if waitingSteps > 0 {
            count += waitingSteps
        } else if state.overlay.model.confirm != nil {
            count += 1
        }
        return count
    }

    private var hasActivity: Bool {
        state.answer != nil || state.current != nil
    }

    private var isLiveOn: Bool { state.live || state.handsFree }

    private var isActivelyEngaged: Bool {
        state.listening || isLiveOn || state.menuBarActivity.isActive
    }

    private var isMicPaused: Bool {
        state.session?.micPaused ?? false
    }

    private var hasDraft: Bool {
        !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        ZStack(alignment: .top) {
            // Subtle optical prism refraction along the active glass edge;
            // restrained and calm at rest, deepens smoothly while actively listening/acting.
            prismaticEdgeRefraction
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 16)
                    .padding(.top, 15)
                    .padding(.bottom, 12)

                if let note = state.brainNote, state.status != .connected {
                    brainProblem(note)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
                if let offer = state.modelOffer {
                    modelOffer(offer)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }

                askField
                    .padding(.horizontal, 14)
                    .padding(.bottom, hasActivity ? 10 : 6)

                if let note = state.talkMovedNote ?? state.shortcutNote {
                    shortcutNotice(note, dismissable: state.talkMovedNote != nil)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                }
                if let note = state.updateNote {
                    updateNotice(note)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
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

                // Anchored disclosure bar stays fixed under the cursor; controls unfold cleanly BELOW it.
                footer
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                    .padding(.bottom, controlsOpen ? 6 : 11)

                if controlsOpen {
                    powerDrawer
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .frame(width: 360)
        .frame(maxHeight: effectiveMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface.opacity(Theme.Accessibility.reduceTransparency ? 1 : 0))
        .animation(.easeOut(duration: 0.18), value: controlsOpen)
    }

    /// Subtle optical glass prism refraction along the top-right edge (ARCFRONT / notch-pill DNA).
    /// Calm whisper at rest; blooms softly when actively listening, live, or acting.
    private var prismaticEdgeRefraction: some View {
        let boost: Double = isActivelyEngaged ? 1.0 : 0.55
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: -28) {
                Ellipse()
                    .fill(P.prismWarm.opacity(boost))
                    .frame(width: 112, height: 50)
                    .blur(radius: 28)
                Ellipse()
                    .fill(P.prismCoral.opacity(boost))
                    .frame(width: 96, height: 48)
                    .blur(radius: 30)
                Ellipse()
                    .fill(P.prismViolet.opacity(boost))
                    .frame(width: 92, height: 50)
                    .blur(radius: 30)
                Ellipse()
                    .fill(P.prismCobalt.opacity(boost))
                    .frame(width: 108, height: 52)
                    .blur(radius: 30)
            }
            .offset(x: 24, y: -28)

            LinearGradient(
                colors: [
                    Color.clear,
                    P.prismWarm.opacity(0.60 * boost),
                    P.prismCoral.opacity(0.50 * boost),
                    P.prismCobalt.opacity(0.60 * boost),
                    Color.clear,
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var activity: some View {
        VStack(spacing: 8) {
            if let a = state.answer {
                answerCard(a)
            }
            if let t = state.current {
                now(t)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 6)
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

    // MARK: - Header (zero redundancy: brand + problem dot only when offline/error + Needs you count)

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

            Spacer(minLength: 8)

            needsYouIndicator
        }
    }

    /// Plain-human Trillion X attention glance with number BEFORE text ("0 need you" / "1 needs you") —
    /// reads naturally in English without awkward trailing zero badges.
    private var needsYouIndicator: some View {
        let count = needsYouCount
        let hasItems = count > 0
        let verb = count == 1 ? "needs you" : "need you"
        return HStack(spacing: 6) {
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(hasItems ? P.ink : P.ink2)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .glassControlFace(elevated: hasItems, cornerRadius: Theme.Radius.chip)
            Text(verb)
                .font(.system(size: 11.5, weight: hasItems ? .semibold : .medium))
                .foregroundStyle(hasItems ? P.ink : P.ink2)
        }
        .help(hasItems ? "\(count) \(count == 1 ? "item" : "items") waiting for your OK" : "Nothing needs you")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(count) \(verb)")
    }

    // MARK: - Whimsical Siri-Style Flowing Multi-Ribbon Silk Voice Wave (canonical CenterWaveView)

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
            state.listening ? state.stopListening() : state.startListening()
        } label: {
            TimelineView(.animation(paused: paused)) { ctx in
                popoverWaveContent(at: ctx.date, active: active)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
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
        let raw = max(0.0, min(1.0, state.overlay.model.micLevel))
        let base = active ? max(0.54, raw) : (micHovered ? 0.24 : 0.12)
        let bands: [Double] = (0..<12).map { i in
            let spread = 1.0 - abs(Double(i) - 5.5) / 6.5
            let ripple = active
                ? (0.72 + 0.28 * sin(t * 5.8 + Double(i) * 0.65))
                : (0.75 + 0.25 * sin(t * 1.4 + Double(i) * 0.5))
            return max(0.0, min(1.0, base * spread * ripple))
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

    // MARK: - Progressive Disclosure Power Drawer (calm 2-row rhythm, unified glass surface)

    var powerDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            mode

            HStack(spacing: 5) {
                if !liveAgents.visible.isEmpty {
                    TeammatesView(
                        actors: state.actors,
                        connectedNames: connectedActorNames,
                        speechLevel: state.overlay.model.micLevel,
                        onRename: { state.promptRenameActor($0) }
                    )
                } else {
                    Spacer(minLength: 0)
                }
                DrawerCapabilityButton(
                    icon: "waveform",
                    label: isLiveOn ? "Live" : "Talk",
                    active: isLiveOn,
                    tooltip: isLiveOn ? (state.liveDetail ?? "Live voice is on — click to stop") : "Talk while xdive watches and acts"
                ) {
                    state.setLive(!isLiveOn)
                }
                DrawerCapabilityButton(
                    icon: "sparkles",
                    label: "Tour",
                    active: false,
                    tooltip: "Open interactive guided tour"
                ) {
                    openGuide()
                }
            }

            if state.voiceOn {
                SpeechSpeedView()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .glassControlFace(elevated: false, cornerRadius: Theme.Radius.button)
            }
        }
    }

    // MARK: - Mode Switcher (inside progressive disclosure drawer)

    var mode: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent)
            if BrainLaunch.provider(named: state.provider).scripted && state.mode != .guide {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.system(size: 10.5)).foregroundStyle(P.hold)
                    Text("Demo model plans without clicking.").font(T.caption).foregroundStyle(P.ink2)
                }
            }
        }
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
        .padding(10)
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

    // MARK: - Active Task & Answer Cards

    func answerCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                if state.answerIsProblem {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(P.cutaway)
                        .padding(.top, 2)
                }
                Text(text)
                    .font(T.body)
                    .foregroundStyle(P.ink)
                    .lineLimit(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { state.answer = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(P.ink3)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(TactilePressStyle())
                .accessibilityLabel("Dismiss")
                .help("Dismiss")
            }
            HStack(spacing: 6) {
                Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                if !state.answerIsProblem {
                    Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                        .help("Types the answer into the focused field through the safety checks.")
                } else {
                    Button("Copy report") { state.copyReport() }.buttonStyle(SecondaryButton())
                        .help(DiagnosticReport.contents)
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(state.answerIsProblem ? P.cutaway.opacity(0.4) : P.glassBorder, lineWidth: 0.5))
    }

    private var activeTaskActor: ActorSeen? {
        liveAgents.visible.first(where: { $0.speaking || !($0.working_on?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) })
    }

    private var activeTaskActorName: String {
        if let actor = activeTaskActor {
            return actor.name
        }
        if let seat = state.agentNames.first, !seat.isEmpty { return seat }
        return "xdive"
    }

    func now(_ t: TaskRecord) -> some View {
        let waitingCount = t.steps.filter { $0.status == .waiting }.count
        let needsApproval = waitingCount > 0 || state.overlay.model.confirm != nil
        let phaseLabel = needsApproval
            ? "Waiting for your OK"
            : (state.menuBarActivity.displayLabel == .paused ? "Paused" : "Working")
        let approvalActionLabel: String = {
            if let summary = state.pendingApprovalSummary, summary.count <= 20 {
                return "Allow · \(summary)"
            }
            return "Allow"
        }()
        return TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let countdownSecs = state.pendingApprovalCountdownSeconds()
            VStack(alignment: .leading, spacing: 0) {
                // Unmistakable WHO + STATE row so you know in 0.2s who is acting and whether they need you.
                HStack(spacing: 6) {
                    LivingActorAvatar(
                        actorId: ActiveActors.shortName(for: activeTaskActorName),
                        size: 22,
                        speaking: activeTaskActor?.speaking ?? false,
                        speechLevel: state.overlay.model.micLevel,
                        provider: activeTaskActor.flatMap { ActiveActors.provider(for: $0, fallback: state.provider) } ?? state.provider
                    )
                    Text(activeTaskActorName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Text("·")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(P.ink3)
                    Text(phaseLabel)
                        .font(.system(size: 11, weight: needsApproval ? .semibold : .medium))
                        .foregroundStyle(needsApproval ? P.hold : P.ink2)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(elapsed(t.duration))
                        .font(T.mono.monospacedDigit())
                        .foregroundStyle(P.ink2)
                        .fixedSize()
                    if !needsApproval {
                        Button { state.stop() } label: {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(P.canopy)
                                    .frame(width: 6, height: 6)
                                Text("Stop")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .glassControlFace(elevated: true, cornerRadius: Theme.Radius.chip)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel("Stop task")
                        .help("Stop (Esc twice)")
                    }
                }
                .padding(.bottom, 5)

                Text(t.title)
                    .font(T.headline)
                    .foregroundStyle(P.ink)
                    .lineLimit(1)
                    .padding(.bottom, (needsApproval || !t.steps.isEmpty) ? 8 : 0)

                if needsApproval {
                    HStack(spacing: 6) {
                        Button {
                            state.approvePendingAction(source: .click)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text(approvalActionLabel)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 4)
                                Text("\(countdownSecs)s")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .opacity(0.88)
                            }
                            .foregroundStyle(P.buttonPrimaryText)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .buttonFace(primary: true, pressed: false, cornerRadius: Theme.Radius.button)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel(approvalActionLabel)
                        .help("Approve now (auto-runs in \(countdownSecs) s)")

                        Button { state.stop() } label: {
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(P.canopy)
                                    .frame(width: 6, height: 6)
                                Text("Stop")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .glassControlFace(elevated: true, cornerRadius: Theme.Radius.button)
                        }
                        .buttonStyle(TactilePressStyle())
                        .accessibilityLabel("Stop task")
                        .help("Stop (Esc twice)")
                    }
                    .padding(.bottom, t.steps.isEmpty ? 0 : 8)
                }

                if !t.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(t.steps.enumerated()), id: \.element.id) { index, s in
                            stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate, countdownSecs: countdownSecs, hasNext: index < t.steps.count - 1)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
            }
            .padding(13)
            .glassControlFace(elevated: false, cornerRadius: Theme.Radius.card)
            .animation(Theme.Motion.soft, value: t.steps)
        }
    }

    @ViewBuilder
    func stepRow(_ s: Step, time: Double, countdownSecs: Int, hasNext: Bool) -> some View {
        let content = HStack(spacing: 9) {
            // 25pt row + 3pt spacing = 28pt center-to-center; 16pt glyph leaves 12pt edge-to-edge gap.
            // A 6pt connector offset by +9pt from bottom sits with an exact 3pt gap above and below.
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
                Text("in \(countdownSecs) s")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(P.hold)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .fill(P.hold.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                            .strokeBorder(P.hold.opacity(0.32), lineWidth: 0.5)
                    )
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

    // MARK: - Quiet Human Footer (zero divider, zero jargon, 1-click progressive disclosure)

    var footer: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        let working = workingAgentCount
        let summaryLabel: String = working > 0 ? "\(working) working" : "Controls"
        let footerActors = Array(liveAgents.visible.prefix(3))

        return HStack(spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { controlsOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    if !footerActors.isEmpty {
                        HStack(spacing: -1) {
                            ForEach(footerActors) { actor in
                                LivingActorAvatar(
                                    actorId: ActiveActors.shortName(for: actor.name),
                                    size: 18,
                                    speaking: actor.speaking,
                                    speechLevel: state.overlay.model.micLevel,
                                    provider: ActiveActors.provider(for: actor)
                                )
                                .overlay(Circle().stroke(P.surface, lineWidth: 1))
                            }
                        }
                        .accessibilityHidden(true)
                    } else {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(controlsOpen ? P.ink : P.ink2)
                            .accessibilityHidden(true)
                    }
                    Text(summaryLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(controlsOpen ? P.ink : P.ink2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(P.ink3)
                        .rotationEffect(.degrees(controlsOpen ? 180 : 0))
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background {
                    if controlsOpen {
                        GlassSurfaceBackground(elevated: true, cornerRadius: Theme.Radius.button)
                    } else if controlsHovered {
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(P.glassHover)
                    }
                }
                .contentShape(shape)
            }
            .buttonStyle(TactilePressStyle())
            .onHover { controlsHovered = $0 }
            .help(controlsOpen ? "Hide controls" : "Show controls, teammates, and quick actions")
            .accessibilityLabel(summaryLabel)
            .accessibilityValue(controlsOpen ? "Expanded" : "Collapsed")

            Spacer(minLength: 4)

            GlassActionButton(icon: "clock.arrow.circlepath", tooltip: "History", action: openHistory)
            GlassActionButton(icon: "gearshape", tooltip: "Settings (⌘,)", action: openSettings)
            GlassActionButton(icon: "power", tooltip: "Quit xdive (⌘Q)", destructive: true) {
                NSApp.terminate(nil)
            }
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// Compact 1-tap capability control inside the progressive-disclosure drawer.
/// Uses the exact same canonical `glassControlFace` primitive as every other control.
private struct DrawerCapabilityButton: View {
    let icon: String
    let label: String
    let active: Bool
    let tooltip: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? P.canopy : P.ink2)
                Text(label)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? P.ink : P.ink2)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 7.5)
            .frame(height: 26)
            .glassControlFace(elevated: active, hovered: hovered, cornerRadius: Theme.Radius.button)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
