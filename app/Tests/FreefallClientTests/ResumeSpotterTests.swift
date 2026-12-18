import Foundation
import Testing
@testable import FreefallClient
import FreefallCore

/// D5: while paused the app listens on this device for the brain's resume phrases. Matching is on whole words, in order.
@Suite struct ResumeSpotterTests {
    let phrases = ["resume", "resume freefall", "continue", "unpause"]

    @Test func aPhraseHeardAsWholeWordsMatches() {
        #expect(ResumeSpotter.matches("Resume.", phrases: phrases))
        #expect(ResumeSpotter.matches("ok, resume freefall now", phrases: phrases))
        #expect(ResumeSpotter.matches("Unpause, please", phrases: phrases))
    }

    @Test func wordsInsideOtherWordsOrOutOfOrderDoNotMatch() {
        #expect(!ResumeSpotter.matches("resumed the video", phrases: phrases))
        #expect(!ResumeSpotter.matches("freefall resume", phrases: ["resume freefall"]))
        #expect(!ResumeSpotter.matches("hello there", phrases: phrases))
    }

    @Test func noPhrasesNeverMatch() {
        #expect(!ResumeSpotter.matches("resume", phrases: []))
        #expect(!ResumeSpotter.matches("resume", phrases: [""]))
    }

    @Test func aPhraseFromTheBrainDataDecodesWithTheMicState() throws {
        let row = try JSONValue.from(MicState(state: "paused", how: "app", resume_phrases: phrases))
        let back = try row.decode(MicState.self)
        #expect(back.resume_phrases == phrases)
    }
}
