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

    /// Pending items awaiting a single user press (confirmations, offers, or reconnects).
    private var needsYouCount: Int {
        var count = 0
        if case .unreachable = state.status { count += 1 }
        if state.modelOffer != nil { count += 1 }
        if let current = state.current {
            count += current.steps.filter { $0.status == .waiting }.count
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
                    .padding(.horizontal, 12)
                    .padding(.bottom, (hasActivity || controlsOpen) ? 10 : 8)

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

                if controlsOpen {
                    powerDrawer
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                        .padding(.bottom, hasActivity ? 10 : 6)
                        .transition(.opacity.combined(with: .move(edge: .top)))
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

                // Zero bottom divider: pure spatial rhythm into the quiet status/action footer.
                footer
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 11)
            }
        }
        .frame(width: 360)
        .frame(maxHeight: effectiveMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface.opacity(Theme.Accessibility.reduceTransparency ? 1 : 0))
        .animation(Theme.Motion.snappy, value: controlsOpen)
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
        case .connecting: return ("Connecting", P.hold, true)
        case .unreachable: return ("Offline", P.cutaway, false)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            switch s {
            case .idle: return ("Ready", P.landed, false)
            case .listening: return ("Listening", P.canopy, true)
            case .thinking: return ("Thinking", P.canopy, true)
            case .working: return ("Working", P.canopy, true)
            case .waiting: return ("Waiting", P.hold, true)
            case .paused: return ("Paused", P.hold, false)
            case .error: return ("Error", P.cutaway, false)
            case .done: return ("Ready", P.landed, false)
            }
        }
    }

    // MARK: - Header (zero redundancy: ONE calm signal + Needs you count)

    var header: some View {
        let status = statusText
        let showStateWord = (state.status != .connected)
            || (state.menuBarActivity.displayLabel != .idle && state.menuBarActivity.displayLabel != .done)
        return HStack(spacing: 8) {
            XdiveMark(size: 22)
            Text("xdive")
                .font(.system(size: 14.5, weight: .semibold))
                .tracking(-0.3)
                .foregroundStyle(P.ink)

            HStack(spacing: 5) {
                ZStack {
                    if status.pulsing && !reduceMotion {
                        Circle()
                            .fill(status.color.opacity(statusPulse ? 0.0 : 0.42))
                            .frame(width: 6, height: 6)
                            .scaleEffect(statusPulse ? 2.1 : 1.0)
                            .animation(.easeOut(duration: 1.2).repeatForever(autoreverses: false), value: statusPulse)
                    }
                    Circle()
                        .fill(status.color)
                        .frame(width: 6, height: 6)
                }
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

                if showStateWord {
                    Text(status.word)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(P.ink2)
                }
            }
            .help(state.status == .connected ? state.sendingText : (state.brainNote ?? "Not connected"))
            .onAppear { statusPulse = true }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Status: \(status.word)")

            Spacer(minLength: 8)

            needsYouIndicator
        }
    }

    /// Plain-human Trillion X attention glance ("Needs you 0" / "Needs you 1") —
    /// tells you in 0.5s whether anything awaits a press without duplicating status words.
    private var needsYouIndicator: some View {
        let count = needsYouCount
        let hasItems = count > 0
        return HStack(spacing: 6) {
            Text("Needs you")
                .font(.system(size: 11.5, weight: hasItems ? .semibold : .medium))
                .foregroundStyle(hasItems ? P.ink : P.ink2)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(hasItems ? P.hold : P.ink2)
                .padding(.horizontal, 6)
                .frame(height: 19)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(hasItems ? P.hold.opacity(0.16) : P.glassWell)
                )
        }
        .help(hasItems ? "\(count) item waiting for your press" : "Nothing needs you")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Needs you: \(count)")
    }

    // MARK: - Hero Command Well (the single focal jewel; 12pt outer − 6pt inset = 6pt inner)

    var askField: some View {
        let wellShape = RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: Theme.Radius.innerControl, style: .continuous)
        let isActiveMic = state.listening
        return HStack(spacing: 9) {
            Button { isActiveMic ? state.stopListening() : state.startListening() } label: {
                ZStack {
                    innerShape.fill(isActiveMic ? P.canopy : (micHovered ? P.glassHover : P.glassElevated))
                    if isActiveMic {
                        innerShape.fill(LinearGradient(colors: [P.buttonSheenTop, P.buttonSheenBottom], startPoint: .top, endPoint: .bottom))
                        innerShape.strokeBorder(P.buttonEdge, lineWidth: 0.75)
                    } else {
                        innerShape.strokeBorder(P.glassBorder, lineWidth: 0.5)
                    }
                    Image(systemName: isActiveMic ? "waveform" : "mic.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isActiveMic ? P.buttonPrimaryText : P.ink)
                }
                .frame(width: 32, height: 32)
                .shadow(color: isActiveMic ? P.canopy.opacity(0.32) : P.buttonContact.opacity(0.45), radius: isActiveMic ? 5 : 1, y: isActiveMic ? 2 : 0.5)
                .contentShape(innerShape)
            }
            .buttonStyle(TactilePressStyle())
            .onHover { micHovered = $0 }
            .accessibilityLabel(isActiveMic ? "Stop listening" : "Talk")
            .help("Talk: \(state.companion.talk.display) · \(state.talkMode.name)")

            if shotStatic {
                Text(state.draft.isEmpty ? "Ask xdive…" : state.draft)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(state.draft.isEmpty ? P.ink3 : P.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Ask xdive…", text: $state.draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(P.ink)
                    .focused($askFocused)
                    .onSubmit { state.ask(state.draft) }
            }

            if hasDraft {
                Button { state.ask(state.draft) } label: {
                    ZStack {
                        innerShape.fill(P.canopy)
                        innerShape.fill(LinearGradient(colors: [P.buttonSheenTop, P.buttonSheenBottom], startPoint: .top, endPoint: .bottom))
                        innerShape.strokeBorder(P.buttonEdge, lineWidth: 0.75)
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(P.buttonPrimaryText)
                    }
                    .frame(width: 32, height: 32)
                    .shadow(color: P.canopy.opacity(0.28), radius: 4, y: 1.5)
                    .contentShape(innerShape)
                }
                .buttonStyle(TactilePressStyle())
                .accessibilityLabel("Send")
                .help("Send (Return)")
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                Text(state.companion.talk.display)
                    .font(T.mono.weight(.medium))
                    .foregroundStyle(P.ink3)
                    .padding(.trailing, 4)
                    .help("Hold \(state.companion.talk.display) to talk (\(state.talkMode.name.lowercased()))")
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .background(wellShape.fill(P.glassWell))
        .overlay(
            wellShape.inset(by: 0.5)
                .stroke(P.glassRim.opacity(0.55), lineWidth: 0.5)
                .offset(y: 0.5)
                .mask(wellShape)
        )
        .overlay(
            wellShape.stroke(askFocused ? P.focusBorder : P.glassBorder, lineWidth: askFocused ? 1.25 : 0.5)
        )
        .animation(.easeOut(duration: 0.16), value: hasDraft)
    }

    // MARK: - Progressive Disclosure Power Drawer (1 click from resting footer)

    var powerDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            mode

            if !liveAgents.visible.isEmpty {
                TeammatesView(actors: state.actors, connectedNames: connectedActorNames)
            }

            quickCapabilities

            if state.voiceOn {
                SpeechSpeedView()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(P.glassWell))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
            }
        }
    }

    /// Three real plain-English capabilities inside the progressive-disclosure drawer:
    /// Talk (hands-free live voice), Guided tour, and Pause/Resume.
    private var quickCapabilities: some View {
        let paused = isMicPaused
        return HStack(spacing: 6) {
            DrawerCapabilityButton(
                icon: "waveform",
                label: isLiveOn ? "Listening" : "Talk",
                active: isLiveOn,
                tooltip: isLiveOn ? (state.liveDetail ?? "Live voice is on — click to stop") : "Talk while xdive watches and acts"
            ) {
                state.setLive(!isLiveOn)
            }

            DrawerCapabilityButton(
                icon: "sparkles",
                label: "Guided tour",
                active: false,
                tooltip: "Open interactive guided tour"
            ) {
                openGuide()
            }

            DrawerCapabilityButton(
                icon: paused ? "play.circle" : "pause.circle",
                label: paused ? "Resume" : "Pause",
                active: paused,
                tooltip: paused ? "Resume listening" : "Pause listening"
            ) {
                if let session = state.session {
                    session.setMicPaused(!paused)
                } else if state.current != nil {
                    state.stop()
                } else {
                    state.voiceOn.toggle()
                }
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

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(t.title)
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(elapsed(t.duration))
                        .font(T.mono.monospacedDigit())
                        .foregroundStyle(P.ink2)
                        .fixedSize()
                    Button { state.stop() } label: {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(P.cutaway)
                                .frame(width: 6.5, height: 6.5)
                            Text("Stop")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(P.cutaway)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(P.glassElevated))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).stroke(P.cutaway.opacity(0.35), lineWidth: 0.5))
                        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
                    }
                    .buttonStyle(TactilePressStyle())
                    .accessibilityLabel("Stop task")
                    .help("Stop (Esc twice)")
                }
                .padding(.bottom, t.steps.isEmpty ? 0 : 8)

                if !t.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(t.steps.enumerated()), id: \.element.id) { index, s in
                            stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate, hasNext: index < t.steps.count - 1)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
            }
            .padding(13)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
            .animation(Theme.Motion.soft, value: t.steps)
        }
    }

    func stepRow(_ s: Step, time: Double, hasNext: Bool) -> some View {
        HStack(spacing: 9) {
            StepGlyph(status: s.status, time: time)
                .overlay(alignment: .bottom) {
                    if hasNext {
                        Rectangle()
                            .fill(P.hairlineStrong)
                            .frame(width: 1, height: 8)
                            .offset(y: 8)
                    }
                }
            Text(s.text)
                .font(s.status == .active || s.status == .waiting ? T.label : T.callout)
                .foregroundStyle(s.status == .todo ? P.ink2 : P.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if s.status == .waiting {
                Text("in \(state.countdown) s")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(P.hold)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(P.hold.opacity(0.12)))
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
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    // MARK: - Quiet Human Footer (zero divider, zero jargon, 1-click progressive disclosure)

    var footer: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        let working = workingAgentCount
        let summaryLabel: String = working > 0
            ? "\(working) working"
            : (needsYouCount == 0 ? "Nothing needs you" : "Ready to listen")
        let dotPalette: [Color] = [P.sky, P.canopy, P.landed]
        let dotCount = min(max(working, liveAgentCount > 0 ? 1 : 0), 3)

        return HStack(spacing: 4) {
            Button {
                withAnimation(Theme.Motion.snappy) { controlsOpen.toggle() }
            } label: {
                HStack(spacing: 7) {
                    if dotCount > 0 {
                        HStack(spacing: -3) {
                            ForEach(0..<dotCount, id: \.self) { idx in
                                Circle()
                                    .fill(dotPalette[idx % dotPalette.count])
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(P.surface, lineWidth: 1))
                            }
                        }
                        .accessibilityHidden(true)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(P.landed)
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
                .background(shape.fill(controlsOpen ? P.glassWell : (controlsHovered ? P.glassHover : Color.clear)))
                .overlay(shape.stroke(controlsOpen ? P.glassBorder : Color.clear, lineWidth: 0.5))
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
private struct DrawerCapabilityButton: View {
    let icon: String
    let label: String
    let active: Bool
    let tooltip: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(active ? P.canopy : P.ink2)
                Text(label)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? P.ink : P.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(shape.fill(active ? P.canopySoft : (hovered ? P.glassHover : P.glassWell)))
            .overlay(shape.stroke(active ? P.canopy.opacity(0.36) : P.glassBorder, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle())
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
