import XdiveClient
import XdiveCore
import SwiftUI

private struct PopoverShotStaticKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True only inside `ImageRenderer` screenshot captures where AppKit-backed `TextField`
    /// renders a yellow placeholder box. Always false in the live app.
    var popoverShotStatic: Bool {
        get { self[PopoverShotStaticKey.self] }
        set { self[PopoverShotStaticKey.self] = newValue }
    }
}

/// Menu-bar popover: calm, compact Liquid Glass command surface. Width 360, height <= 420.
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
    @ViewState private var activityHeight: CGFloat = 0
    @State private var statusPulse = false
    @State private var liveHovered = false
    @FocusState var askFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.popoverShotStatic) private var shotStatic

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
        state.answer != nil || state.current != nil || state.voiceOn
    }

    private var isLiveOn: Bool { state.live || state.handsFree }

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
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)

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

            if let note = state.talkMovedNote ?? state.shortcutNote {
                shortcutNotice(note, dismissable: state.talkMovedNote != nil)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }
            if let note = state.updateNote {
                updateNotice(note)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            if !liveAgents.visible.isEmpty {
                TeammatesView(actors: state.actors, connectedNames: connectedActorNames)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            mode
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 10)

            if hasActivity {
                insetDivider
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

            insetDivider
            footer
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
        }
        .frame(width: 360)
        .frame(maxHeight: effectiveMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface.opacity(Theme.Accessibility.reduceTransparency ? 1 : 0))
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(P.hairline)
            .frame(height: 0.5)
            .padding(.horizontal, 12)
    }

    private var activity: some View {
        VStack(spacing: 8) {
            if let a = state.answer {
                answerCard(a)
            }
            if let t = state.current {
                now(t)
            }
            if state.voiceOn {
                SpeechSpeedView()
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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

    // MARK: - Header (instant visual pulse + compact Live pill)

    var header: some View {
        let status = statusText
        return HStack(spacing: 8) {
            DropMark(size: 16)
            Text("xdive")
                .font(T.headline)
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

                Text(status.word)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(P.ink2)
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(P.glassWell))
            .overlay(Capsule().stroke(P.glassBorder, lineWidth: 0.5))
            .help(state.status == .connected ? state.sendingText : (state.brainNote ?? "Not connected"))
            .onAppear { statusPulse = true }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Status: \(status.word)")

            Spacer(minLength: 4)

            livePill
        }
    }

    var livePill: some View {
        Button { state.setLive(!isLiveOn) } label: {
            HStack(spacing: 5) {
                Image(systemName: "waveform")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isLiveOn ? P.canopy : P.ink2)
                Text("Live")
                    .font(.system(size: 11.5, weight: isLiveOn ? .semibold : .medium))
                    .foregroundStyle(isLiveOn ? P.ink : P.ink2)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                Capsule().fill(isLiveOn ? P.canopySoft : (liveHovered ? P.glassHover : P.glassWell))
            )
            .overlay(
                Capsule().stroke(isLiveOn ? P.canopy.opacity(0.48) : P.glassBorder, lineWidth: isLiveOn ? 0.75 : 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(TactilePressStyle())
        .onHover { liveHovered = $0 }
        .help(isLiveOn ? (state.liveDetail ?? "Live voice is active — click to stop") : "Live mode: talk while xdive watches and acts")
        .accessibilityLabel("Live mode")
        .accessibilityValue(isLiveOn ? "On" : "Off")
        .accessibilityAddTraits(isLiveOn ? .isSelected : [])
    }

    // MARK: - Single Crisp Ask Input

    var askField: some View {
        HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening() } label: {
                ZStack {
                    Circle().fill(state.listening ? P.canopy : P.canopySoft)
                    Circle().stroke(state.listening ? Color.clear : P.canopy.opacity(0.75), lineWidth: 1)
                    Image(systemName: state.listening ? "waveform" : "mic.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(state.listening ? .white : P.canopy)
                }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
            }
            .buttonStyle(TactilePressStyle())
            .accessibilityLabel(state.listening ? "Stop listening" : "Talk")
            .help("Talk: \(state.companion.talk.display) · \(state.talkMode.name)")

            if shotStatic {
                Text(state.draft.isEmpty ? "Ask xdive…" : state.draft)
                    .font(T.body)
                    .foregroundStyle(state.draft.isEmpty ? P.ink3 : P.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Ask xdive…", text: $state.draft)
                    .textFieldStyle(.plain)
                    .font(T.body)
                    .foregroundStyle(P.ink)
                    .focused($askFocused)
                    .onSubmit { state.ask(state.draft) }
            }

            if hasDraft {
                Button { state.ask(state.draft) } label: {
                    ZStack {
                        Circle().fill(P.canopy)
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
                }
                .buttonStyle(TactilePressStyle())
                .accessibilityLabel("Send")
                .help("Send (Return)")
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            } else {
                Text(state.companion.talk.display)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(P.ink3)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous).fill(P.glassWell))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.keycap, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
                    .help("Hold \(state.companion.talk.display) to talk (\(state.talkMode.name.lowercased()))")
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(P.glassWell))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .stroke(askFocused ? P.canopy.opacity(0.75) : P.glassBorder, lineWidth: askFocused ? 1.5 : 0.75)
        )
        .animation(.easeOut(duration: 0.16), value: hasDraft)
    }

    // MARK: - Mode Switcher (zero paragraph clutter)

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
                HStack(spacing: 8) {
                    Text(t.title)
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(elapsed(t.duration))
                        .font(T.mono.monospacedDigit())
                        .foregroundStyle(P.ink2)
                    Button { state.stop() } label: {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(P.cutaway)
                                .frame(width: 6.5, height: 6.5)
                            Text("Stop")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(P.ink)
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(Capsule().fill(P.glassElevated))
                        .overlay(Capsule().stroke(P.glassBorder, lineWidth: 0.5))
                    }
                    .buttonStyle(TactilePressStyle())
                    .accessibilityLabel("Stop task")
                    .help("Stop (Esc twice)")
                }
                .padding(.bottom, t.steps.isEmpty ? 0 : 6)

                if !t.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(t.steps.enumerated()), id: \.element.id) { index, s in
                            stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate, hasNext: index < t.steps.count - 1)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(P.glassWell))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).stroke(P.glassBorder, lineWidth: 0.5))
            .animation(Theme.Motion.soft, value: t.steps)
        }
    }

    func stepRow(_ s: Step, time: Double, hasNext: Bool) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time)
                .overlay(alignment: .bottom) {
                    if hasNext {
                        Rectangle()
                            .fill(P.hairlineStrong)
                            .frame(width: 1, height: 6)
                            .offset(y: 6)
                    }
                }
            Text(s.text)
                .font(s.status == .active || s.status == .waiting ? T.label : T.callout)
                .foregroundStyle(s.status == .todo ? P.ink3 : P.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.mono.monospacedDigit()).foregroundStyle(P.hold)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
            }
        }
        .frame(height: 22)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    // MARK: - Bottom Action Bar (icon-first, zero clutter)

    var footer: some View {
        HStack(spacing: 4) {
            GlassActionButton(icon: "map", label: "Guide", tooltip: "Interactive Guide", action: openGuide)
            GlassActionButton(icon: "clock.arrow.circlepath", label: "History", tooltip: "Task History", action: openHistory)
            GlassActionButton(icon: "gearshape", label: "Settings", tooltip: "Settings (⌘,)", action: openSettings)
            Spacer(minLength: 4)
            GlassActionButton(icon: "power", tooltip: "Quit xdive (⌘Q)", destructive: true) {
                NSApp.terminate(nil)
            }
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}
