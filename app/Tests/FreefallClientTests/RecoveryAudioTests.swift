import Foundation
import Testing
@testable import FreefallClient

@Suite struct RecoveryAudioTests {
    @Test func keepsTheWholeUtteranceFromItsFirstSampleAndNothingBeforeIt() {
        let r = RecoveryAudio()
        r.append(Data([1, 2]))  // not open: nothing is kept
        #expect(r.snapshot().isEmpty)
        r.begin()
        r.append(Data([1, 2]))
        r.append(Data([3]))
        #expect(r.snapshot() == Data([1, 2, 3]))
        #expect(r.open && !r.ended)
    }

    @Test func boundsTheHistoryAtSixtySecondsOfAudio() {
        let r = RecoveryAudio()
        r.begin()
        let chunk = Data(count: 48_000)  // one second at 24 kHz PCM16
        for _ in 0..<70 { r.append(chunk) }
        #expect(r.snapshot().count == RecoveryAudio.maxBytes)
        #expect(RecoveryAudio.bytesPerMs == 48)
    }

    @Test func endWaitsForABrainAndFinishClearsEverything() {
        let r = RecoveryAudio()
        r.begin()
        r.append(Data([9]))
        r.end()
        #expect(r.ended && r.open)  // still to be sent to the next brain
        r.finish()
        #expect(!r.open && !r.ended && r.snapshot().isEmpty)
    }
}
