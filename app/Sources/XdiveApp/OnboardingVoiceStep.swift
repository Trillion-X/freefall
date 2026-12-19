import AppKit
import XdiveClient
import XdiveCore
import SwiftUI

/// Step 4, Voice: Raycast-inspired calm interactive voice + hotkey trial stage.
/// Centered tactile 3D physical keycaps (`⌃` + `⌥`) that visibly depress & illuminate in real time,
/// a live try-it transcript preview box with our silky aurora wave underneath,
/// a clean 2-way speech choice (`On this Mac` vs `Cloud`), 1-click `Set up voice` opening
/// `VoiceSignatureEnrollmentSheet`, and one footer toggle (`Speak replies aloud`).
/// Nothing downloads until the user picks a local model, and nothing is bundled in the DMG.
extension OnboardingView {
    private var defaultSpeechModel: LocalSpeechModel {
        LocalSpeechModel.named(LocalSpeechModel.defaultID) ?? LocalSpeechModel.all[0]
    }

    private var activeLocalDownload: (model: LocalSpeechModel, progress: Double)? {
        for m in LocalSpeechModel.all {
            if case .downloading(let p) = speech.state(m.id) { return (m, p) }
        }
        return nil
    }

    private var localSpeechSelected: Bool {
        !state.speechModel.isEmpty || activeLocalDownload != nil
    }

    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .center, spacing: 14) {
            VoiceTrialStageView(state: state, overlayModel: state.overlay.model)
            voiceModeChoice
            voiceSignatureEntry
            voiceReplyToggle
        }
        .frame(maxWidth: .infinity)
        .onAppear { if !isStatic { speech.refresh() } }
        .sheet(isPresented: $showVoiceEnrollmentSheet) {
            VoiceSignatureEnrollmentSheet(controller: profileSetup)
        }
    }

    /// ONE simple 2-way consumer choice (`On this Mac` vs `Cloud`) + collapsed progressive disclosure
    /// for power users who want to pick a specific on-device speech model.
    @ViewBuilder private var voiceModeChoice: some View {
        VStack(alignment: .center, spacing: 8) {
            HStack(spacing: 12) {
                onThisMacOption
                cloudOption
            }
            .obLabel("Speech to text")

            Button {
                withAnimation(pageAnimation) { showSpeechModels.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Choose a specific speech model")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: showSpeechModels ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(P.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .obControl("Choose a specific speech model",
                       hint: "Shows all four on-device speech models so you can pick a different size or language set",
                       value: showSpeechModels ? "Expanded" : "Collapsed")

            if showSpeechModels {
                specificModelDisclosure
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var onThisMacOption: some View {
        let model = defaultSpeechModel
        let modelState = speech.state(model.id)
        let selected = localSpeechSelected
        let unavailable = !speech.available || speech.needsRuntime
        let activeModelName = LocalSpeechModel.named(state.speechModel)?.name ?? model.name

        return Button {
            selectOnThisMac()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(selected ? P.landed : P.ink)
                        .accessibilityHidden(true)
                    Text("On this Mac")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Spacer(minLength: 4)
                    if !selected && !unavailable {
                        Text("Recommended")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.ink2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                    .fill(P.glassElevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                    .strokeBorder(P.glassBorder, lineWidth: 0.6)
                            )
                    } else if selected && activeLocalDownload == nil {
                        OBStatusTag(on: true, onText: "Active")
                    }
                }

                if let dl = activeLocalDownload {
                    HStack(spacing: 8) {
                        OBProgressBar(value: dl.progress)
                        Text("\(Int(dl.progress * 100))%")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(P.ink2)
                    }
                } else if case .failed(let why) = modelState {
                    Text(why)
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if unavailable {
                    Text("Unavailable in this build")
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink2)
                } else if selected {
                    Text("Private & fast · \(activeModelName)")
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink2)
                } else {
                    Text("Private & fast")
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                ZStack {
                    shape.fill(selected ? P.glassElevated : P.glassWell)
                    shape.strokeBorder(
                        selected ? P.landed.opacity(0.55) : P.glassBorder,
                        lineWidth: selected ? 1.25 : 0.75
                    )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .opacity(unavailable ? 0.55 : 1)
        }
        .buttonStyle(TactilePressStyle())
        .disabled(unavailable || activeLocalDownload != nil)
        .accessibilityElement(children: .ignore)
        .obControl(modelState == .ready ? "On this Mac: \(activeModelName)" : "On this Mac — Download \(model.name)",
                   hint: "Private and fast on-device speech using \(model.name). Nothing leaves this Mac.",
                   value: selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var cloudOption: some View {
        let selected = !localSpeechSelected
        return Button {
            if activeLocalDownload != nil { speech.cancel() }
            state.speechModel = ""
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "cloud")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(selected ? P.landed : P.ink)
                        .accessibilityHidden(true)
                    Text("Cloud")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Spacer(minLength: 4)
                    if selected {
                        OBStatusTag(on: true, onText: "Active")
                    }
                }
                Text("Zero download")
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink2)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                ZStack {
                    shape.fill(selected ? P.glassElevated : P.glassWell)
                    shape.strokeBorder(
                        selected ? P.landed.opacity(0.55) : P.glassBorder,
                        lineWidth: selected ? 1.25 : 0.75
                    )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(TactilePressStyle())
        .accessibilityElement(children: .ignore)
        .obControl("Cloud speech to text",
                   hint: "Zero download. Sends your voice with your request to the companies you agreed to.",
                   value: selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func selectOnThisMac() {
        let model = defaultSpeechModel
        if speech.state(model.id) == .ready {
            state.speechModel = model.id
            return
        }
        if let readyFallback = LocalSpeechModel.all.first(where: { speech.state($0.id) == .ready }) {
            state.speechModel = readyFallback.id
            return
        }
        download(model)
    }

    // MARK: Progressive disclosure — specific on-device speech models

    private var specificModelDisclosure: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !speech.available {
                Text("On-device speech needs Python 3.12 or 3.13 in this brain. You can still use Cloud, or set it up later in Settings > Voice.")
                    .font(.system(size: 12.5)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text("On-device speech is not part of this brain. xdive.dmg includes it. You can still use Cloud.")
                    .font(.system(size: 12.5)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(P.hairline).frame(height: 1).padding(.leading, 16) }
                    speechRow(m)
                }
            }
            .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
            Text(speechNote)
                .font(.system(size: 12))
                .foregroundStyle(P.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    var speechNote: String {
        state.speechModel.isEmpty
            ? "Nothing downloads until you pick a model. You can continue without one and pick it later in Settings > Voice."
            : "Your voice stays on this Mac, so Live mode stays off. The text of what you say still goes to your model."
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(alignment: .center, spacing: 14) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(inUse ? P.landed : P.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(m.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
                    Text(m.isDefault ? "Recommended · \(m.size)" : m.size)
                        .font(.system(size: 12)).foregroundStyle(P.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        OBProgressBar(value: p).frame(width: 180)
                        Text("Downloading \(Int(p * 100))%").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(why).font(.system(size: 12)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.note)
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 10)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder func speechAction(_ m: LocalSpeechModel, _ s: SpeechModelState, inUse: Bool) -> some View {
        switch s {
        case .checking, .unavailable:
            if speech.available && !speech.needsRuntime && !isStatic { ProgressView().controlSize(.small) }
        case .missing, .failed:
            Button(s == .missing ? "Download" : "Try again") { download(m) }
                .buttonStyle(OBSecondaryButton())
                .disabled(speech.working != nil || speech.needsRuntime || !speech.available)
                .obControl("Download \(m.name)", hint: "Downloads \(m.size) once from Hugging Face, checks every file, then keeps your voice on this Mac")
        case .downloading:
            Button("Cancel") { speech.cancel() }
                .buttonStyle(OBSecondaryButton())
                .obControl("Cancel download", hint: "Stops the \(m.name) download. Nothing half-downloaded is kept.")
        case .ready:
            if inUse {
                OBStatusTag(on: true, onText: "In use").obLabel("\(m.name): in use")
            } else {
                Button("Use") { state.speechModel = m.id }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Use \(m.name)", hint: "Already on this Mac. Turns your speech into text here.")
            }
        }
    }

    func download(_ m: LocalSpeechModel) {
        speech.install(m.id) { [state] in state.speechModel = m.id }
    }

    // MARK: 1-click Voice Signature enrollment entry

    private var voiceSignatureEntry: some View {
        let voiceReady = profileSetup.activeProfile?.voiceSignature.completed == true
        return HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(voiceReady ? P.landed : P.ink)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(P.glassElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .strokeBorder(P.glassBorder, lineWidth: 0.6)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Voice recognition")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                Text("Works automatically on any mic.")
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink2)
            }

            Spacer(minLength: 8)

            if voiceReady {
                OBStatusTag(on: true, onText: "Ready")
            }

            Button("Set up voice") {
                showVoiceEnrollmentSheet = true
                if !isStatic {
                    Task { await profileSetup.refresh() }
                }
            }
            .buttonStyle(OBSecondaryButton())
            .obControl(
                "Set up voice",
                hint: "Opens voice setup so xdive recognizes your voice automatically on any mic."
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
    }

    // MARK: Spoken replies footer toggle

    private var voiceReplyToggle: some View {
        VStack(alignment: .leading, spacing: 10) {
            OBSwitch(
                title: "Speak replies aloud",
                detail: "Answers are always written on screen.",
                isOn: $state.voiceOn,
                hint: "Turns spoken replies on or off. Answers stay written on screen either way."
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)

            if state.voiceOn {
                HStack(spacing: 12) {
                    OBSegments(label: "Reply voice", options: [(SpeechSettings.Engine.voiceServer, "On this Mac"), (.openai, "OpenAI")],
                               selection: Binding(get: { state.voiceEngine }, set: { e in
                                   state.voiceEngine = e
                                   state.voiceName = ""
                               }))
                    Spacer(minLength: 8)
                    Button { state.playTestReply() } label: {
                        Label("Play a test reply", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Play a test reply", hint: "Speaks one sample line in the chosen voice. No microphone needed.")
                }
                Text(voiceNote)
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var voiceNote: String {
        if state.voiceEngine == .voiceServer { return "Spoken by this Mac's voice server. Nothing leaves it." }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? "Each reply's text goes to OpenAI." : "Needs an OpenAI key. Until then this Mac's voice server speaks."
    }
}

// MARK: - Raycast-inspired Interactive Voice + Hotkey Trial Stage

/// Pure keycap descriptor for the interactive hotkey trial stage (`⌃ control` + `⌥ option`, or any custom talk shortcut).
struct VoiceTrialKeycapSpec: Equatable, Identifiable, Sendable {
    let id: String
    let symbol: String?
    let label: String
    let modifier: Shortcut.Modifier?
    let keyCode: UInt16?

    var isSpacebar: Bool { keyCode == 49 }

    static func specs(for shortcut: Shortcut) -> [VoiceTrialKeycapSpec] {
        var result: [VoiceTrialKeycapSpec] = shortcut.modifiers.sorted().map { mod in
            let name: String
            switch mod {
            case .control: name = "control"
            case .option: name = "option"
            case .shift: name = "shift"
            case .cmd: name = "command"
            }
            return VoiceTrialKeycapSpec(
                id: "mod-\(mod.rawValue)",
                symbol: mod.symbol,
                label: name,
                modifier: mod,
                keyCode: nil
            )
        }
        if !shortcut.isModifierOnly {
            let name = shortcut.keyCode == 49 ? "space" : Shortcut.keyName(shortcut.keyCode)
            result.append(VoiceTrialKeycapSpec(
                id: "key-\(shortcut.keyCode)",
                symbol: nil,
                label: name,
                modifier: nil,
                keyCode: shortcut.keyCode
            ))
        }
        return result
    }

    func isPressed(
        activeModifiers: Set<Shortcut.Modifier>,
        activeKeyCodes: Set<UInt16>,
        chordActive: Bool
    ) -> Bool {
        if chordActive { return true }
        if let modifier { return activeModifiers.contains(modifier) }
        if let keyCode { return activeKeyCodes.contains(keyCode) }
        return false
    }

    static func isChordHeld(
        shortcut: Shortcut,
        activeModifiers: Set<Shortcut.Modifier>,
        activeKeyCodes: Set<UInt16>
    ) -> Bool {
        guard !shortcut.modifiers.isEmpty || !shortcut.isModifierOnly else { return false }
        let modifiersMatch = shortcut.modifiers.isSubset(of: activeModifiers)
        if shortcut.isModifierOnly {
            return modifiersMatch && activeModifiers == shortcut.modifiers
        }
        return modifiersMatch && activeKeyCodes.contains(shortcut.keyCode)
    }
}

/// Pure display state for the live try-it transcript preview box.
enum VoiceTrialDisplayState: Equatable, Sendable {
    case idle(placeholder: String)
    case listening
    case transcript(text: String, live: Bool)

    var isActive: Bool {
        switch self {
        case .idle: return false
        case .listening: return true
        case .transcript(_, let live): return live
        }
    }

    var text: String {
        switch self {
        case .idle(let placeholder): return placeholder
        case .listening: return "Listening…"
        case .transcript(let text, _): return text
        }
    }

    var accessibilityDescription: String {
        switch self {
        case .idle(let placeholder): return "Live voice trial. \(placeholder)"
        case .listening: return "Live voice trial. Listening."
        case .transcript(let text, let live):
            return live ? "Live voice trial. Hearing: \(text)" : "Live voice trial. Heard: \(text)"
        }
    }

    static func placeholder(for shortcut: Shortcut) -> String {
        "Hold \(shortcut.display) and say anything to try it out…"
    }

    static func resolve(
        shortcut: Shortcut,
        isChordHeld: Bool,
        isListening: Bool,
        overlayState: BuddyState,
        micLevel: Double,
        liveBubble: BuddyModel.Bubble?,
        retainedTranscript: String
    ) -> VoiceTrialDisplayState {
        let active = isChordHeld || isListening || overlayState == .listening || micLevel > 0.05
        if let bubble = liveBubble, bubble.style == .transcript {
            let trimmed = bubble.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return .transcript(text: trimmed, live: active)
            }
        }
        let retained = retainedTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !retained.isEmpty && !active {
            return .transcript(text: retained, live: false)
        }
        if active {
            return .listening
        }
        return .idle(placeholder: placeholder(for: shortcut))
    }
}

/// Centered single-focus Raycast-inspired interactive stage:
/// tactile 3D physical keycaps (`⌃` + `⌥`) that visibly depress & light up in real time,
/// paired with a calm live try-it transcript preview box and our silky aurora wave underneath.
struct VoiceTrialStageView: View {
    @ObservedObject var state: AppState
    @ObservedObject var overlayModel: BuddyModel

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingStatic) private var isStatic

    @ViewState private var activeModifiers: Set<Shortcut.Modifier> = []
    @ViewState private var activeKeyCodes: Set<UInt16> = []
    @ViewState private var retainedTranscript: String = ""
    @ViewState private var eventMonitor: Any?

    private var talkShortcut: Shortcut { state.companion.talk }
    private var keycaps: [VoiceTrialKeycapSpec] { VoiceTrialKeycapSpec.specs(for: talkShortcut) }

    private var isChordHeld: Bool {
        VoiceTrialKeycapSpec.isChordHeld(
            shortcut: talkShortcut,
            activeModifiers: activeModifiers,
            activeKeyCodes: activeKeyCodes
        )
    }

    private var trialState: VoiceTrialDisplayState {
        VoiceTrialDisplayState.resolve(
            shortcut: talkShortcut,
            isChordHeld: isChordHeld,
            isListening: state.listening,
            overlayState: overlayModel.state,
            micLevel: overlayModel.micLevel,
            liveBubble: overlayModel.bubble,
            retainedTranscript: retainedTranscript
        )
    }

    var body: some View {
        let active = trialState.isActive
        let isDark = colorScheme == .dark
        let paused = reduceMotion || isStatic

        VStack(alignment: .center, spacing: 14) {
            // Tactile 3D physical keycap centerpiece (⌃ + ⌥)
            HStack(spacing: 12) {
                ForEach(Array(keycaps.enumerated()), id: \.element.id) { index, spec in
                    if index > 0 {
                        Text("+")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(active ? P.ink2 : P.ink3)
                            .accessibilityHidden(true)
                    }
                    let keyDown = spec.isPressed(
                        activeModifiers: activeModifiers,
                        activeKeyCodes: activeKeyCodes,
                        chordActive: active
                    )
                    VoiceTrialKeycapView(
                        spec: spec,
                        pressed: keyDown,
                        illuminated: active,
                        reduceMotion: reduceMotion
                    )
                }
            }
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .obLabel("Hold \(talkShortcut.words) to talk, in any app. Change it in Settings > Shortcuts.")

            // Live try-it transcript preview box + silky aurora wave underneath
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if active {
                        Circle()
                            .fill(P.canopy)
                            .frame(width: 7, height: 7)
                            .shadow(color: P.canopy.opacity(0.65), radius: 4, y: 0)
                            .accessibilityHidden(true)
                    }
                    transcriptLabel
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 4)
                .frame(minHeight: 44, alignment: .topLeading)

                TimelineView(.animation(paused: paused)) { ctx in
                    let t = reduceMotion ? 0.0 : (isStatic ? 1.55 : ctx.date.timeIntervalSinceReferenceDate)
                    let rawMic = max(0.0, min(1.0, overlayModel.micLevel))
                    let floorLevel: Double = active
                        ? (reduceMotion ? 0.36 : 0.32 + 0.14 * (0.5 + 0.5 * sin(t * 2.2)))
                        : (reduceMotion ? 0.14 : 0.16 + 0.07 * (0.5 + 0.5 * sin(t * 1.35)))
                    let level = max(rawMic, floorLevel)
                    let bands: [Double] = (0..<12).map { i in
                        let harmonic = 0.62 + 0.38 * sin(t * (1.85 + Double(i) * 0.21) + Double(i) * 0.68)
                        return max(0.0, min(1.0, level * harmonic))
                    }
                    CenterWaveView(
                        signal: bands,
                        colors: LivingSignalPalette.screenLookPrism,
                        active: active,
                        compact: true,
                        time: t,
                        ribbonCount: 12,
                        reduceMotion: reduceMotion
                    )
                    .frame(height: 28)
                }
                .frame(height: 28)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: 488)
            .background {
                let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                let fill: Color = isDark
                    ? Color(white: active ? 0.105 : 0.082)
                    : Color.white
                let stroke: Color = {
                    if active { return P.canopy.opacity(isDark ? 0.58 : 0.52) }
                    return isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.11)
                }()
                ZStack {
                    shape.fill(fill)
                        .shadow(
                            color: active
                                ? P.canopy.opacity(isDark ? 0.20 : 0.10)
                                : Color.black.opacity(isDark ? 0.32 : 0.05),
                            radius: active ? 10 : 4,
                            y: active ? 2 : 2
                        )
                    shape.strokeBorder(stroke, lineWidth: active ? 1.15 : 0.85)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: active)
            .accessibilityElement(children: .ignore)
            .obLabel(trialState.accessibilityDescription)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            guard !isStatic else { return }
            installEventMonitor()
        }
        .onDisappear {
            removeEventMonitor()
        }
        .onChange(of: overlayModel.bubble) { _, bubble in
            guard let bubble, bubble.style == .transcript else { return }
            let trimmed = bubble.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                retainedTranscript = trimmed
            }
        }
        .onChange(of: state.listening) { _, listening in
            if listening {
                retainedTranscript = ""
            }
        }
    }

    @ViewBuilder private var transcriptLabel: some View {
        switch trialState {
        case .idle(let placeholder):
            Text(placeholder)
                .font(.system(size: 14.5, weight: .regular))
                .tracking(-0.1)
                .foregroundStyle(P.ink3)
                .lineLimit(2)
        case .listening:
            Text("Listening…")
                .font(.system(size: 15, weight: .medium))
                .tracking(-0.15)
                .foregroundStyle(P.ink2)
                .lineLimit(1)
        case .transcript(let text, _):
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .tracking(-0.15)
                .foregroundStyle(P.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { event in
            let mods = Shortcut.modifiers(fromFlags: UInt64(event.modifierFlags.rawValue))
            activeModifiers = mods
            if event.type == .keyDown {
                activeKeyCodes.insert(event.keyCode)
            } else if event.type == .keyUp {
                activeKeyCodes.remove(event.keyCode)
            }
            return event
        }
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitor = nil
        activeModifiers = []
        activeKeyCodes = []
    }
}

/// Tactile 3D sculpted physical keycap inspired by Raycast's hotkey trial stage,
/// built with crisp obsidian dark and pure-white light mode parity.
struct VoiceTrialKeycapView: View {
    let spec: VoiceTrialKeycapSpec
    let pressed: Bool
    let illuminated: Bool
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var capWidth: CGFloat {
        if spec.isSpacebar { return 148 }
        return spec.modifier != nil ? 78 : 64
    }

    private let capHeight: CGFloat = 56

    var body: some View {
        let isDark = colorScheme == .dark
        let outerShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let faceShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let travelY: CGFloat = pressed ? 2.5 : 0
        let skirtColor: Color = {
            if illuminated {
                return isDark ? P.canopyDeep.opacity(0.65) : P.canopy.opacity(0.32)
            }
            return isDark ? Color(white: 0.055) : Color(white: 0.84)
        }()
        let faceTop: Color = {
            if isDark {
                return pressed ? Color(white: 0.21) : Color(white: 0.165)
            }
            return pressed ? Color(white: 0.965) : Color.white
        }()
        let faceBottom: Color = {
            if isDark {
                return pressed ? Color(white: 0.165) : Color(white: 0.125)
            }
            return pressed ? Color(white: 0.945) : Color(white: 0.975)
        }()
        let tintOverlay: Color = {
            guard pressed || illuminated else { return .clear }
            return P.canopy.opacity(illuminated ? (isDark ? 0.16 : 0.075) : (isDark ? 0.08 : 0.04))
        }()
        let borderColor: Color = {
            if illuminated {
                return isDark ? P.canopyHi.opacity(0.85) : P.canopy.opacity(0.75)
            }
            if pressed {
                return isDark ? P.canopyHi.opacity(0.50) : P.canopy.opacity(0.45)
            }
            return isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.15)
        }()
        let topBevelColor: Color = {
            if isDark {
                return Color.white.opacity(pressed ? 0.14 : 0.22)
            }
            return Color.white.opacity(pressed ? 0.55 : 0.95)
        }()
        let symbolColor: Color = {
            if illuminated || pressed {
                return isDark ? P.canopyHi : P.canopyDeep
            }
            return P.ink
        }()
        let labelColor: Color = (illuminated || pressed) ? P.ink : P.ink2

        ZStack {
            // Physical 3D keycap base / skirt
            outerShape
                .fill(skirtColor)
                .frame(width: capWidth, height: capHeight)
                .offset(y: 3.5)
                .shadow(
                    color: illuminated
                        ? P.canopy.opacity(isDark ? 0.34 : 0.18)
                        : Color.black.opacity(isDark ? 0.55 : 0.12),
                    radius: illuminated ? 10 : (pressed ? 2 : 5),
                    y: pressed ? 1 : 3.5
                )

            // Sculpted keycap face
            ZStack {
                faceShape.fill(
                    LinearGradient(
                        colors: [faceTop, faceBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                faceShape.fill(tintOverlay)
                // Crisp 1pt inset top specular bevel
                faceShape
                    .inset(by: 0.5)
                    .stroke(topBevelColor, lineWidth: 1)
                    .offset(y: 1)
                    .mask(faceShape)
                faceShape.strokeBorder(borderColor, lineWidth: illuminated ? 1.25 : 0.9)

                if let symbol = spec.symbol {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(symbol)
                            .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(symbolColor)
                        Spacer(minLength: 2)
                        Text(spec.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(labelColor)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                } else {
                    Text(spec.label)
                        .font(.system(size: spec.isSpacebar ? 12 : 14, weight: .medium, design: .rounded))
                        .foregroundStyle(labelColor)
                }
            }
            .frame(width: capWidth, height: capHeight)
            .offset(y: travelY)
        }
        .frame(width: capWidth, height: capHeight + 4)
        .animation(
            reduceMotion ? .easeOut(duration: 0.1) : .spring(response: 0.16, dampingFraction: 0.72),
            value: pressed
        )
        .animation(
            reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.18),
            value: illuminated
        )
    }
}

/// A thin progress bar drawn in SwiftUI (so it also renders to PNG).
struct OBProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(P.glassBorder)
                Capsule().fill(P.canopy).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download progress")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
