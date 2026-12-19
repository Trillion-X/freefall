import XdiveClient
import XdiveCore
import SwiftUI

/// Step 3, Voice: serene, open, 1-decision setup.
/// Centered floating 150x150 organic fluid-wave `LivingOrbView` (no cramped box around it),
/// a single calm 2-way consumer choice (`On this Mac` using Parakeet v3 automatically vs `Cloud`),
/// progressive disclosure for power users (`Choose a specific speech model`), and one clean
/// footer toggle (`Speak replies aloud`).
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
        VStack(alignment: .center, spacing: 22) {
            voiceOrbHero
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

    /// Centered floating hero: large 150x150 organic morphing fluid-wave `LivingOrbView`
    /// floating openly on the glass (zero cramped box), one calm sentence, and a clean shortcut pill.
    private var voiceOrbHero: some View {
        let paused = reduceMotion || isStatic
        return VStack(spacing: 12) {
            TimelineView(.animation(paused: paused)) { ctx in
                let t = reduceMotion ? 0.0 : (isStatic ? 1.55 : ctx.date.timeIntervalSinceReferenceDate)
                let rawMic = max(0.0, min(1.0, state.overlay.model.micLevel))
                let ambient = reduceMotion ? 0.34 : (0.34 + 0.16 * (0.5 + 0.5 * sin(t * 1.55)))
                let level = max(rawMic, ambient)
                let bands: [Double] = (0..<12).map { i in
                    let wave = 0.65 + 0.35 * sin(t * (2.0 + Double(i) * 0.19) + Double(i) * 0.72)
                    return max(0.0, min(1.0, level * wave))
                }
                LivingOrbView(
                    level: level,
                    bands: bands,
                    time: t,
                    colors: LivingSignalPalette.screenLookPrism,
                    strandCount: LivingSignalTokens.auroraCurrentCount,
                    strength: 0.92,
                    reduceMotion: reduceMotion
                )
                .frame(width: 176, height: 176)
            }
            .frame(width: 176, height: 176)
            .accessibilityHidden(true)

            Text(state.overlay.model.micLevel > 0.05
                 ? "Listening — your voice waves live."
                 : "Speak naturally from any app.")
                .font(.system(size: 16, weight: .medium))
                .tracking(-0.2)
                .foregroundStyle(P.ink)

            HStack(spacing: 7) {
                Text("Hold")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(P.ink2)
                let caps = state.companion.talk.keyCaps
                ForEach(Array(caps.enumerated()), id: \.offset) { index, cap in
                    if index > 0 {
                        Text("+")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(P.ink3)
                    }
                    OBKeycap(text: cap, small: true)
                }
                Text("to talk")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(P.ink2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassControlFace(elevated: false, cornerRadius: Theme.Radius.field)
            .accessibilityElement(children: .ignore)
            .obLabel("Hold \(state.companion.talk.words) to talk, in any app. Change it in Settings > Shortcuts.")
        }
        .frame(maxWidth: .infinity)
    }

    /// ONE simple 2-way consumer choice (`On this Mac` vs `Cloud`) + collapsed progressive disclosure
    /// for power users who want to pick a specific on-device speech model.
    @ViewBuilder private var voiceModeChoice: some View {
        VStack(alignment: .center, spacing: 12) {
            HStack(spacing: 14) {
                onThisMacOption
                cloudOption
            }
            .obLabel("Speech to text")

            Button {
                withAnimation(pageAnimation) { showSpeechModels.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Choose a specific speech model")
                        .font(.system(size: 12.5, weight: .medium))
                    Image(systemName: showSpeechModels ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(P.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? P.landed : P.ink)
                        .accessibilityHidden(true)
                    Text("On this Mac")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Spacer(minLength: 4)
                    if !selected && !unavailable {
                        Text("Recommended")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(P.ink2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(P.glassElevated)
                            )
                            .overlay(
                                Capsule().strokeBorder(P.glassBorder, lineWidth: 0.6)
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
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.ink2)
                } else if selected {
                    Text("Private & fast · \(activeModelName)")
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.ink2)
                } else {
                    Text("Private & fast")
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.ink2)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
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
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 9) {
                    Image(systemName: "cloud")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? P.landed : P.ink)
                        .accessibilityHidden(true)
                    Text("Cloud")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Spacer(minLength: 4)
                    if selected {
                        OBStatusTag(on: true, onText: "Active")
                    }
                }
                Text("Zero download")
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink2)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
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
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(P.ink)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(P.glassElevated)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Personal voice signature")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                Text("Speak one sentence so xdive recognizes your voice on this mic.")
                    .font(.system(size: 12))
                    .foregroundStyle(P.ink2)
            }

            Spacer(minLength: 8)

            Button("Enroll my voice") {
                showVoiceEnrollmentSheet = true
                if !isStatic {
                    Task { await profileSetup.refresh() }
                }
            }
            .buttonStyle(OBSecondaryButton())
            .obControl(
                "Enroll my voice",
                hint: "Opens the voice signature capture sheet so xdive learns your voice on this microphone"
            )
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
    }

    // MARK: Spoken replies footer toggle

    private var voiceReplyToggle: some View {
        VStack(alignment: .leading, spacing: 12) {
            OBSwitch(
                title: "Speak replies aloud",
                detail: "Answers are always written on screen.",
                isOn: $state.voiceOn,
                hint: "Turns spoken replies on or off. Answers stay written on screen either way."
            )
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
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
