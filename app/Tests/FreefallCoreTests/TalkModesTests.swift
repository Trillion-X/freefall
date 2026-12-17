import Foundation
import Testing
@testable import FreefallCore

struct TalkModesTests {
    /// The rows the app ships (app/Resources/talk-modes.json).
    static var shipped: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/talk-modes.json")
    }

    @Test func theShippedDefaultIsPressOnce() throws {
        let modes = TalkModes.load(shipped: Self.shipped, user: URL(fileURLWithPath: "/nonexistent/talk-modes.json"))
        #expect(modes.count >= 4)
        let mode = try #require(TalkModes.chosen(nil, in: modes))
        // Hands-free: the mic opens on connect, each utterance ends on a pause, no key is ever needed.
        #expect(mode.id == "always-listening")
        #expect(mode.starts == .connected && mode.keeps_listening == true && mode.end_on_silence_ms == 800)
        #expect(Set(modes.map(\.id)).count == modes.count)
    }

    @Test func pressOnceStartsOnOnePressAndStopsOnTheNext() {
        let m = TalkMode(id: "p", name: "p", starts: .keyDown, stops: [.keyDown])
        #expect(TalkModes.action(.keyDown, mode: m, listening: false) == .start)
        #expect(TalkModes.action(.keyUp, mode: m, listening: true) == .none)  // letting go keeps listening
        #expect(TalkModes.action(.keyDown, mode: m, listening: true) == .stop)
        #expect(TalkModes.action(.keyUp, mode: m, listening: false) == .none)
    }

    @Test func holdStartsOnPressAndStopsOnRelease() {
        let m = TalkMode(id: "h", name: "h", starts: .keyDown, stops: [.keyUp])
        #expect(TalkModes.action(.keyDown, mode: m, listening: false) == .start)
        #expect(TalkModes.action(.keyUp, mode: m, listening: true) == .stop)
    }

    @Test func alwaysListeningOpensOnConnect() {
        let m = TalkMode(id: "a", name: "a", starts: .connected, stops: [.keyDown], end_on_silence_ms: 800, keeps_listening: true)
        #expect(TalkModes.action(.connected, mode: m, listening: false) == .start)
        #expect(TalkModes.action(.keyDown, mode: m, listening: false) == .none)
    }

    @Test func sayingAnAgentsNameIsAShippedWakeWordMode() throws {
        let modes = TalkModes.load(shipped: Self.shipped, user: URL(fileURLWithPath: "/nonexistent/talk-modes.json"))
        let m = try #require(modes.first { $0.id == "say-an-agents-name" })
        #expect(m.addressed_only == true && m.keeps_listening == true && m.starts == .connected)
        #expect(modes.filter { $0.addressed_only == true }.map(\.id) == ["say-an-agents-name"])
    }

    @Test func aPersonsRowReplacesTheSameIdAndAddsNewOnes() {
        let shipped = [TalkMode(id: "hold", name: "Hold", starts: .keyDown, stops: [.keyUp], default: true)]
        let user = [TalkMode(id: "hold", name: "Hold it", starts: .keyDown, stops: [.keyUp]),
                    TalkMode(id: "mine", name: "Mine", starts: .keyDown, stops: [.keyDown], end_on_silence_ms: 1500)]
        let merged = TalkModes.merged(shipped: shipped, user: user)
        #expect(merged.map(\.id) == ["hold", "mine"])
        #expect(merged[0].name == "Hold it")
        #expect(TalkModes.chosen("mine", in: merged)?.end_on_silence_ms == 1500)
        #expect(TalkModes.chosen("gone", in: merged)?.id == "hold")
    }

    @Test func settingsSavedBeforeTalkModesStillLoad() throws {
        var saved = CompanionSettings()
        saved.memoryEnabled = false
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        object.removeValue(forKey: "talkMode")  // what a build before talk modes saved
        let s = try JSONDecoder().decode(CompanionSettings.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(s.talkMode == nil)
        #expect(s.memoryEnabled == false)
    }

    @Test func settingsThatStillHoldAgentVoicesLoad() throws {
        // A build before actor rows kept each agent's voice in the settings; the actor row holds it now.
        var saved = CompanionSettings()
        saved.memoryEnabled = false
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        object["agentVoices"] = ["Claude": "record:voice:clive"]
        let s = try JSONDecoder().decode(CompanionSettings.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(s.memoryEnabled == false)
    }
}
