import Testing
@testable import Recto

@Suite("SpeechService transcripts")
struct TranscriptTests {
    @Test func `volatile words appear in the text but are not counted`() {
        var accumulator = TranscriptAccumulator()
        accumulator.append("the quick", isFinal: false)
        #expect(accumulator.transcript == .init(text: "the quick", finalisedWordCount: 0))
        accumulator.append("the quick brown", isFinal: true)
        #expect(accumulator.transcript == .init(text: "the quick brown", finalisedWordCount: 3))
        accumulator.append("fox", isFinal: false)
        #expect(accumulator.transcript == .init(text: "the quick brown fox", finalisedWordCount: 3))
    }

    @Test func `final results are joined and their words are added`() {
        var accumulator = TranscriptAccumulator()
        accumulator.append("the quick", isFinal: true)
        accumulator.append("", isFinal: true)
        accumulator.append("brown fox", isFinal: true)
        #expect(accumulator.transcript == .init(text: "the quick brown fox", finalisedWordCount: 4))
    }

    @Test func `trimming does not change the count`() {
        var accumulator = TranscriptAccumulator()
        for _ in 0 ..< 1_000 {
            accumulator.append("again and again", isFinal: true)
        }
        #expect(accumulator.transcript.finalisedWordCount == 3_000)
        #expect(accumulator.transcript.text.count <= SpeechService.retainedCharacterCount)
    }

    @Test func `a token without letters or digits is not counted`() {
        var accumulator = TranscriptAccumulator()
        accumulator.append("well \u{2014} don't stop.", isFinal: true)
        #expect(accumulator.transcript.finalisedWordCount == 3)
    }

    @Test func `reset sends an empty value on both streams and finish closes them`() async {
        let service = SpeechService()
        await service.reset()
        await service.finish()

        var texts: [String] = []
        for await text in service.transcripts { texts.append(text) }
        var updates: [SpeechService.Transcript] = []
        for await update in service.transcriptUpdates { updates.append(update) }

        #expect(texts == [""])
        #expect(updates == [.init(text: "", finalisedWordCount: 0)])
    }

    @Test func `unread streams stay bounded`() async {
        let service = SpeechService()
        for _ in 0 ..< SpeechService.transcriptBufferLimit * 3 { await service.reset() }
        await service.finish()

        var textCount = 0
        for await _ in service.transcripts { textCount += 1 }
        var updateCount = 0
        for await _ in service.transcriptUpdates { updateCount += 1 }

        #expect(textCount == SpeechService.transcriptBufferLimit)
        #expect(updateCount == SpeechService.transcriptBufferLimit)
    }

    @Test @concurrent nonisolated func `transcripts can be compared off the main actor`() async {
        let transcript = SpeechService.Transcript(text: "a", finalisedWordCount: 1)
        #expect(transcript == transcript)
    }
}
