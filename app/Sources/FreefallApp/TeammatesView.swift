import FreefallClient
import FreefallCore
import SwiftUI

/// Every actor row, one line each: its name, what it is working on, and a ring that moves
/// only while its voice plays. It lists what it is sent and names no one (the row owner decides who is an actor).
struct TeammatesView: View {
    let actors: [ActorSeen]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(actors) { actor in
                row(actor)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Teammates")
    }

    private func row(_ actor: ActorSeen) -> some View {
        HStack(spacing: 10) {
            SpeakingRing(speaking: actor.speaking, initial: String(actor.name.prefix(1)))
            VStack(alignment: .leading, spacing: 1) {
                Text(actor.name).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                if let work = actor.working_on {
                    Text(work).font(T.caption).foregroundStyle(actor.speaking ? P.canopy : P.ink2).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: 38)
        .accessibilityElement(children: .combine)
        .accessibilityValue(actor.speaking ? "speaking" : "")
    }
}

/// The initial in a circle; a ring pulses around it while the actor speaks.
struct SpeakingRing: View {
    let speaking: Bool
    let initial: String
    @ViewState private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(P.surfaceSunken)
            Text(initial).font(T.label).foregroundStyle(P.ink)
            Circle().stroke(speaking ? P.canopy : P.hairline, lineWidth: speaking ? 2 : 0.5)
                .scaleEffect(speaking && pulse && !reduceMotion ? 1.12 : 1)
                .opacity(speaking && pulse && !reduceMotion ? 0.55 : 1)
        }
        .frame(width: 28, height: 28)
        .animation(speaking ? .easeInOut(duration: 0.7).repeatForever(autoreverses: true) : .default, value: pulse)
        .onAppear { pulse = true }
        .accessibilityHidden(true)
    }
}
