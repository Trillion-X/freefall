import CoreGraphics
import Foundation
import Testing

@testable import XdiveClient

@Suite struct LivingActorAvatarTests {
    @Test func fnv1a32MatchesPublishedTestVectorsAndUtf8Bytes() {
        #expect(LivingCharacterTraits.fnv1a32("") == 0x811C_9DC5)
        #expect(LivingCharacterTraits.fnv1a32("a") == 0xE40C_292C)
        #expect(LivingCharacterTraits.fnv1a32("foobar") == 0xBF9C_F968)
        #expect(LivingCharacterTraits.fnv1a32("é") != LivingCharacterTraits.fnv1a32("e"))
        #expect(LivingCharacterTraits.fnv1a32("Ada") == 0x9AC3_A55B)
        #expect(LivingCharacterTraits.fnv1a32("Theo") == 0x664F_3729)
        #expect(LivingCharacterTraits.fnv1a32("Mina") == 0xE969_8B22)
        #expect(LivingCharacterTraits.fnv1a32("Neon") == 0xC907_8B65)
    }

    @Test func traitsAreDeterministicAndDistinctAcrossAdaTheoMinaNeon() {
        let ada = LivingCharacterTraits.forActor("Ada")
        let adaAgain = LivingCharacterTraits.forActor("Ada")
        #expect(ada == adaAgain)
        #expect(LivingCharacterTraits.forActor("   ") == LivingCharacterTraits.forActor("xdive"))

        let theo = LivingCharacterTraits.forActor("Theo")
        let mina = LivingCharacterTraits.forActor("Mina")
        let neon = LivingCharacterTraits.forActor("Neon")

        // Exact cross-language parity with show-an-ai-as-a-living-face/read-data/agent-shapes.json
        #expect(ada.topper == .curls)
        #expect(ada.backdrop == .lavender)
        #expect(ada.eyewear == .round)

        #expect(theo.topper == .beanie)
        #expect(theo.backdrop == .sky)
        #expect(theo.eyewear == .none)

        #expect(mina.topper == .ears)
        #expect(mina.backdrop == .blush)
        #expect(mina.eyewear == .square)

        #expect(neon.topper == .bob)
        #expect(neon.backdrop == .apricot)
        #expect(neon.eyewear == .none)

        let toppers = Set([ada.topper, theo.topper, mina.topper, neon.topper])
        let backdrops = Set([ada.backdrop, theo.backdrop, mina.backdrop, neon.backdrop])
        let blinkIntervals = Set([ada.blink.intervalSec, theo.blink.intervalSec, mina.blink.intervalSec, neon.blink.intervalSec])
        #expect(toppers.count == 4)
        #expect(backdrops.count == 4)
        #expect(blinkIntervals.count == 4)
    }

    @Test func blinkCycleStaysWithinUnitBoundsAndMatchesPeriodicSchedule() {
        let ada = LivingCharacterTraits.forActor("Ada")
        let s = ada.blink
        #expect(s.intervalSec >= 2.8 && s.intervalSec <= 4.6)
        #expect(s.durationSec == 0.14)
        #expect(s.firstSec >= 0 && s.firstSec <= 2.4)

        // Open before first blink and mid-cycle
        #expect(LivingCharacterMotion.blinkWeight(at: max(0, s.firstSec - 0.1), schedule: s) == 0)
        #expect(LivingCharacterMotion.blinkWeight(at: s.firstSec + s.intervalSec * 0.5, schedule: s) == 0)

        // Peak close to 1.0 at half duration, both first and second cycles
        let peak1 = LivingCharacterMotion.blinkWeight(at: s.firstSec + s.durationSec * 0.5, schedule: s)
        let peak2 = LivingCharacterMotion.blinkWeight(at: s.firstSec + s.intervalSec + s.durationSec * 0.5, schedule: s)
        #expect(peak1 > 0.99 && peak1 <= 1.0)
        #expect(peak2 > 0.99 && peak2 <= 1.0)

        // Sweep across 10 seconds at 10ms steps: strictly within [0, 1]
        for step in 0...1000 {
            let t = Double(step) * 0.01
            let w = LivingCharacterMotion.blinkWeight(at: t, schedule: s)
            #expect(w >= 0.0 && w <= 1.0)
        }
        #expect(LivingCharacterMotion.blinkWeight(at: .nan, schedule: s) == 0)
        #expect(LivingCharacterMotion.blinkWeight(at: .infinity, schedule: s) == 0)
    }

    @Test func gazeClampingAndScreenDeltaStayWithinUnitSquare() {
        let extreme = LivingCharacterMotion.clampedGaze(x: 999, y: -420)
        #expect(extreme.x == 1.0 && extreme.y == -1.0)

        let nanGaze = LivingCharacterMotion.clampedGaze(x: .nan, y: .infinity)
        #expect(nanGaze == .zero)

        let rightDown = LivingCharacterMotion.gazeFromScreenDelta(dx: 180, dy: 120)
        #expect(rightDown.x > 0.5 && rightDown.x <= 1.0)
        #expect(rightDown.y > 0.4 && rightDown.y <= 1.0)

        let farLeftUp = LivingCharacterMotion.gazeFromScreenDelta(dx: -5000, dy: -5000)
        #expect(farLeftUp.x >= -1.0 && farLeftUp.x < -0.99)
        #expect(farLeftUp.y >= -1.0 && farLeftUp.y < -0.99)

        // Smoother follows continuously without jumping, and centers immediately on Reduce Motion
        let smoother = LivingGazeSmoother()
        let first = smoother.sample(target: CGPoint(x: 0, y: 0), now: 1.0, reduceMotion: false)
        #expect(first == .zero)
        let mid = smoother.sample(target: CGPoint(x: 1, y: -1), now: 1.016, reduceMotion: false)
        #expect(mid.x > 0.1 && mid.x < 0.5)
        #expect(mid.y < -0.1 && mid.y > -0.5)
        let reduced = smoother.sample(target: CGPoint(x: 1, y: 1), now: 1.032, reduceMotion: true)
        #expect(reduced == .zero)
    }

    @Test func lipSyncMouthApertureIsQuietAtRestAndModulatesWhenSpeaking() {
        let seed = LivingCharacterTraits.fnv1a32("Ada")
        #expect(LivingCharacterMotion.mouthAperture(speaking: false, speechLevel: 0.9, time: 1.0, seed: seed) == 0)

        var samples: [Double] = []
        for step in 0..<40 {
            let t = Double(step) * 0.04
            let a = LivingCharacterMotion.mouthAperture(speaking: true, speechLevel: 0.75, time: t, seed: seed)
            #expect(a >= 0.0 && a <= 1.0)
            samples.append(a)
        }
        let minVal = samples.min() ?? 0
        let maxVal = samples.max() ?? 0
        #expect(maxVal - minVal > 0.25, "speaking mouth aperture should animate across syllable cadence")

        let quietSpeech = LivingCharacterMotion.mouthAperture(speaking: true, speechLevel: 0.1, time: 0.25, seed: seed, reduceMotion: true)
        let loudSpeech = LivingCharacterMotion.mouthAperture(speaking: true, speechLevel: 0.95, time: 0.25, seed: seed, reduceMotion: true)
        #expect(loudSpeech > quietSpeech)
        #expect(loudSpeech <= 1.0)
    }

    @Test func providerBrandResolvesAllOfficialProvidersAndAvatarCornerBadges() {
        #expect(ProviderBrand.resolve("OpenAI") == .openai)
        #expect(ProviderBrand.resolve("ChatGPT plan") == .openai)
        #expect(ProviderBrand.resolve("codex") == .openai)
        #expect(ProviderBrand.resolve("Anthropic") == .anthropic)
        #expect(ProviderBrand.resolve("claude-code") == .anthropic)
        #expect(ProviderBrand.resolve("Gemini") == .gemini)
        #expect(ProviderBrand.resolve("antigravity") == .antigravity)
        #expect(ProviderBrand.resolve("opencode") == .opencode)
        #expect(ProviderBrand.resolve("pi") == .pi)
        #expect(ProviderBrand.resolve("hermes") == .hermes)
        #expect(ProviderBrand.resolve("cursor") == .cursor)
        #expect(ProviderBrand.resolve("t3-code") == .t3Code)
        #expect(ProviderBrand.resolve("ollama") == .ollama)
        #expect(ProviderBrand.resolve("mlx") == .mlx)
        #expect(ProviderBrand.resolve("local") == .local)
        #expect(ProviderBrand.resolve("custom-mcp") == .custom)

        #expect(ProviderBrand.infer(actorId: "ai:claude:a", actorName: "Ada") == .anthropic)
        #expect(ProviderBrand.infer(actorId: "ai:openai:b", actorName: "Theo") == .openai)
        #expect(ProviderBrand.infer(actorId: "ai:gemini:c", actorName: "Mina") == .gemini)
        #expect(ProviderBrand.infer(actorId: "actor:opencode:1", actorName: "OpenCode in xdive") == .opencode)

        let ada = LivingActorAvatar(actorId: "Ada", size: 22, provider: "claude")
        let theo = LivingActorAvatar(actorId: "Theo", size: 22, provider: "openai")
        let mina = LivingActorAvatar(actorId: "Mina", size: 22, provider: "gemini")
        #expect(ada.resolvedBrand == .anthropic)
        #expect(theo.resolvedBrand == .openai)
        #expect(mina.resolvedBrand == .gemini)
    }
}
