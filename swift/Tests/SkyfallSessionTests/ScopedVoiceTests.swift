import Testing
@testable import SkyfallSession

/// Pure buffer and cancellation tests. No audio devices or permissions.
@Suite struct ScopedVoiceTests {
    @Test func oneHoldOneUtterance() throws {
        let audio = ScopedVoiceBuffer()
        audio.append([0.1, 0.2])
        audio.append([0.3])
        #expect(try audio.take() == [0.1, 0.2, 0.3])
        audio.append([0.4]) // A late tap cannot reopen a closed utterance.
        #expect(throws: (any Error).self) { try audio.take() }
    }

    @Test func rejectsEmptyAndOverlongCommands() throws {
        #expect(throws: (any Error).self) { try ScopedVoiceBuffer().take() }
        let limit = [Float](repeating: 0.1, count: 16_000 * 12)
        let allowed = ScopedVoiceBuffer()
        allowed.append(limit)
        #expect(try allowed.take().count == limit.count)
        let tooLong = ScopedVoiceBuffer()
        tooLong.append(limit)
        tooLong.append([0.1])
        #expect(throws: (any Error).self) { try tooLong.take() }
    }

    @Test @MainActor func releasingAfterCancellationCannotSubmit() async {
        let voice = ScopedVoice()
        voice.cancel()
        await #expect(throws: CancellationError.self) { try await voice.finish() }
    }
}
