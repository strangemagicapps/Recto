import CoreMedia
import Foundation
import Speech
import Testing
@testable import Recto

@Suite("Speech updates")
struct SpeechUpdateTests {
    private func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 1_000)
    }

    private func run(_ text: String, _ start: Double, _ end: Double, _ confidence: Double) -> AttributedString {
        var run = AttributedString(text)
        run.audioTimeRange = CMTimeRange(start: time(start), end: time(end))
        run.transcriptionConfidence = confidence
        return run
    }

    private func words(in text: AttributedString) -> [SpeechUpdate.Word] {
        guard case .settled(_, let words) = SpeechUpdate(text: text, isFinal: true, startTime: .zero) else {
            return []
        }
        return words
    }

    @Test func `a guess that is repeated, corrected and settled`() async {
        let service = SpeechService()
        await service.handleResult(text: AttributedString("in lining"), isFinal: false, startTime: time(2))
        await service.handleResult(text: AttributedString("in lining"), isFinal: false, startTime: time(2))
        await service.handleResult(text: AttributedString("in lightning"), isFinal: false, startTime: time(2))
        await service.handleResult(
            text: run("In ", 2, 2.25, 0.5) + run("lightning,", 2.25, 3, 0.75),
            isFinal: true,
            startTime: time(2)
        )
        await service.finish()

        var updates: [SpeechUpdate] = []
        for await update in service.speechUpdates { updates.append(update) }
        #expect(updates == [
            .guess(text: "in lining", startTime: 2),
            .guess(text: "in lining", startTime: 2),
            .guess(text: "in lightning", startTime: 2),
            .settled(text: "In lightning,", words: [
                .init(text: "In", confidence: 0.5, startTime: 2, endTime: 2.25),
                .init(text: "lightning,", confidence: 0.75, startTime: 2.25, endTime: 3),
            ]),
        ])

        // The joined streams still send every result.
        var texts: [String] = []
        for await text in service.transcripts { texts.append(text) }
        #expect(texts == ["in lining", "in lining", "in lightning", "In lightning,"])
        var counts: [Int] = []
        for await update in service.transcriptUpdates { counts.append(update.finalisedWordCount) }
        #expect(counts == [0, 0, 0, 2])
    }

    @Test func `spaces can be at either side of a run`() {
        let text = run(" shall", 0, 1, 0.9) + run(" we ", 1, 2, 0.8) + run("three", 2, 3, 0.7)
        #expect(words(in: text).map(\.text) == ["shall", "we", "three"])
        #expect(words(in: text).map(\.startTime) == [0, 1, 2])
    }

    @Test func `a word in two runs has the lowest score and the full time`() {
        let text = run("Mac", 1, 2, 0.9) + run("beth", 2, 3, 0.4)
        #expect(words(in: text) == [.init(text: "Macbeth", confidence: 0.4, startTime: 1, endTime: 3)])
    }

    @Test func `words in one run share its values`() {
        let shared = words(in: run("so foul", 1, 2, 0.9))
        #expect(shared.map(\.text) == ["so", "foul"])
        #expect(shared.allSatisfy { $0.startTime == 1 && $0.endTime == 2 && $0.confidence == 0.9 })
    }

    @Test func `missing scores and times are nil`() {
        #expect(words(in: AttributedString("hail")) == [.init(text: "hail")])
        #expect(words(in: AttributedString(" ")).isEmpty)
        let update = SpeechUpdate(text: AttributedString("hail"), isFinal: false, startTime: .invalid)
        #expect(update == .guess(text: "hail", startTime: nil))
    }

    @Test func `a reset is sent and unread updates stay bounded`() async {
        let service = SpeechService()
        for _ in 0 ..< SpeechService.speechUpdateBufferLimit * 2 { await service.reset() }
        await service.finish()
        var updates: [SpeechUpdate] = []
        for await update in service.speechUpdates { updates.append(update) }
        #expect(updates.count == SpeechService.speechUpdateBufferLimit)
        #expect(updates.allSatisfy { $0 == .cleared })
    }

    @Test func `updates survive encoding`() throws {
        let updates: [SpeechUpdate] = [
            .started, .cleared,
            .guess(text: "hail", startTime: nil),
            .settled(text: "Hail!", words: [.init(text: "Hail!", confidence: 0.5, startTime: 1, endTime: 2)]),
        ]
        let data = try JSONEncoder().encode(updates)
        #expect(try JSONDecoder().decode([SpeechUpdate].self, from: data) == updates)
    }
}
