import XdiveClient
import XdiveCore
import SwiftUI

/// Step 3, Voice: canonical hollow ~20-thread `LivingOrbView` (120x120 Nuraphone-style
/// voice-signature halo) pulsing & morphing smoothly with live microphone audio level,
/// paired with the talk shortcut and on-device speech-to-text setup.
/// Nothing downloads until the user picks a model, and nothing is bundled in the DMG;
/// every file is checked against its SHA-256 by the brain before it counts.
extension OnboardingView {
    @ViewBuilder var voiceStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            voiceOrbStage
            speechModelList

            OBSwitch(title: "Also speak replies", detail: "Off by default. Answers are always written on screen; this reads them out loud too.",
                     isOn: $state.voiceOn, hint: "Turns spoken replies on or off. Answers stay written on screen either way.")
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)

            if state.voiceOn {
                HStack(spacing: 12) {
                    OBSegments(label: "Reply voice", options: [(SpeechSettings.Engine.voiceServer, "On this Mac"), (.openai, "OpenAI")],
                               selection: Binding(get: { state.voiceEngine }, set: { e in
                                   state.voiceEngine = e
                                   state.voiceName = ""
                               }))
                    Button { state.playTestReply() } label: {
                        Label("Play a test reply", systemImage: "speaker.wave.2.fill").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Play a test reply", hint: "Speaks one sample line in the chosen voice. No microphone needed.")
                }
                Text(voiceNote).font(.system(size: 12)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { if !isStatic { speech.refresh() } }
    }

    /// Liquid Glass Voice Stage showcasing the canonical hollow ~20-thread `LivingOrbView` (120x120)
    /// pulsing and morphing smoothly with microphone audio level alongside the talk shortcut.
    private var voiceOrbStage: some View {
        let paused = reduceMotion || isStatic
        return HStack(spacing: 18) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused)) { ctx in
                let t = reduceMotion ? 0.0 : (isStatic ? 1.55 : ctx.date.timeIntervalSinceReferenceDate)
                let rawMic = max(0.0, min(1.0, state.overlay.model.micLevel))
                let ambient = reduceMotion ? 0.28 : (0.28 + 0.14 * (0.5 + 0.5 * sin(t * 1.65)))
                let level = max(rawMic, ambient)
                let bands: [Double] = (0..<12).map { i in
                    let wave = 0.68 + 0.32 * sin(t * (2.1 + Double(i) * 0.17) + Double(i) * 0.6)
                    return max(0.0, min(1.0, level * wave))
                }
                LivingOrbView(
                    level: level,
                    bands: bands,
                    time: t,
                    colors: LivingSignalPalette.screenLookPrism,
                    strandCount: 20,
                    strength: 0.86,
                    reduceMotion: reduceMotion
                )
                .frame(width: 120, height: 120)
            }
            .frame(width: 120, height: 120)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Hold").font(.system(size: 15, weight: .semibold)).foregroundStyle(P.ink)
                    if state.companion.talk == .defaultTalk {
                        OBKeycap(text: "⌃ control")
                        Text("+").font(.system(size: 14, weight: .medium)).foregroundStyle(P.ink2)
                        OBKeycap(text: "space")
                    } else {
                        OBKeycap(text: state.companion.talk.display)
                    }
                    Text("to talk, in any app.").font(.system(size: 15, weight: .semibold)).foregroundStyle(P.ink)
                }
                .accessibilityElement(children: .ignore)
                .obLabel("Hold \(state.companion.talk.words) to talk, in any app. Change it in Settings > Shortcuts.")

                Text(state.overlay.model.micLevel > 0.05
                     ? "Hearing you now — your voice halo responds live as you speak."
                     : "Speak naturally from any window. Change the talk shortcut anytime in Settings.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
    }

    var voiceNote: String {
        if state.voiceEngine == .voiceServer { return "Spoken by this Mac's voice server. Nothing leaves it." }
        return state.keyIsSaved("OPENAI_API_KEY")
            ? "Each reply's text goes to OpenAI." : "Needs an OpenAI key. Until then this Mac's voice server speaks."
    }

    // MARK: Speech to text

    @ViewBuilder var speechModelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Speech to text").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.ink)
                .obLabel("Speech to text").accessibilityAddTraits(.isHeader)
            if !speech.available {
                Text("On-device speech needs Python 3.12 or 3.13 in this brain. You can still use the cloud, or set it up later in Settings > Voice.")
                    .font(.system(size: 12)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            } else if speech.needsRuntime {
                Text("On-device speech is not part of this brain. xdive.dmg includes it. You can still use the cloud.")
                    .font(.system(size: 12)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(LocalSpeechModel.all.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(P.hairline).frame(height: 1).padding(.leading, 14) }
                    speechRow(m)
                }
                Rectangle().fill(P.hairline).frame(height: 1).padding(.leading, 14)
                cloudRow
            }
            .obGlassCard(selected: false, cornerRadius: Theme.Radius.card)
            Text(speechNote).font(.system(size: 12)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    var speechNote: String {
        state.speechModel.isEmpty
            ? "Nothing downloads until you pick a model. You can continue without one and pick it later in Settings > Voice."
            : "Your voice stays on this Mac, so Live mode stays off. The text of what you say still goes to your model."
    }

    func speechRow(_ m: LocalSpeechModel) -> some View {
        let s = speech.state(m.id)
        let inUse = state.speechModel == m.id && s == .ready
        return HStack(spacing: 12) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "waveform")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(inUse ? P.landed : P.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
                    Text(m.isDefault ? "Recommended · \(m.size)" : m.size).font(.system(size: 12)).foregroundStyle(P.ink2)
                }
                if case .downloading(let p) = s {
                    HStack(spacing: 8) {
                        OBProgressBar(value: p).frame(width: 180)
                        Text("Downloading \(Int(p * 100))%").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.ink2)
                    }
                } else if case .failed(let why) = s {
                    Text(why).font(.system(size: 12)).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(m.note).font(.system(size: 12)).foregroundStyle(P.ink2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            speechAction(m, s, inUse: inUse)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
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

    var cloudRow: some View {
        let on = state.speechModel.isEmpty
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.circle.fill" : "cloud")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? P.landed : P.ink2)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloud").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.ink)
                Text("No download. Your voice goes with your request, to the companies you agreed to.")
                    .font(.system(size: 12)).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if on {
                OBStatusTag(on: true, onText: "In use").obLabel("Cloud speech to text: in use")
            } else {
                Button("Use") { state.speechModel = "" }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Use cloud speech to text", hint: "Sends your voice with your request instead of keeping it on this Mac")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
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
