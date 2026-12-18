import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// R146: the brain's mic.state sets the app's paused state; a paused app sends no frame or audio, and
/// the pause or resume it sends goes out even while paused (it is how the app resumes).
@MainActor @Suite struct MicPauseTests {
    func session() -> ClientSession {
        var cfg = SessionConfig()
        cfg.mode = .dryRun
        cfg.inputTap = false
        cfg.captureEnabled = false
        return ClientSession(config: cfg, overlay: OverlayController())
    }

    @Test func theBrainsMicStateSetsPausedAndItsChangesReachTheApp() {
        let s = session()
        var seen: [Bool] = []
        s.onMicState = { seen.append($0) }
        #expect(!s.micPaused)
        s.handle(Envelope(type: EventType.micState, ts: 0, data: ["state": .string("paused"), "how": .string("voice")]))
        #expect(s.micPaused && !s.mayTalk)
        s.handle(Envelope(type: EventType.micState, ts: 0, data: ["state": .string("open"), "how": .string("app")]))
        #expect(!s.micPaused && s.mayTalk)
        #expect(seen == [true, false])
    }

    @Test func aPausedAppTakesNoFrameAndAudioOutOfItsMic() {
        let s = session()
        s.setMicPaused(true)
        #expect(s.micPaused && !s.mayTalk)
        s.sendAudio(Data([0, 1, 2, 3]), seq: 1)  // dropped before the connection: nothing to assert but no crash
        s.setMicPaused(false)
        #expect(!s.micPaused && s.mayTalk)
    }

    @Test func theMicStateRoundTripsItsWireShape() throws {
        let row = try JSONValue.from(MicState(state: "paused", how: "app"))
        let back = try row.decode(MicState.self)
        #expect(back == MicState(state: "paused", how: "app"))
        #expect(EventType.micSet == "mic.set" && EventType.micState == "mic.state")
    }
}
