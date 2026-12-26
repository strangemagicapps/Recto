import Foundation
import Testing
@testable import Recto

@MainActor
@Suite("ScriptTracker taps")
struct TapDuringPhraseTests {
    private func makeTracker(_ text: String = "when shall we three meet again in thunder lightning or in rain") -> ScriptTracker {
        ScriptTracker(script: ScriptParser.parse(text), allowSingleWordFallback: false)
    }

    /// Sends each update and returns the shown position after it.
    private func shown(_ tracker: ScriptTracker, _ updates: [SpeechUpdate]) -> [Int] {
        updates.map { tracker.consume($0).matchIndex }
    }

    /// A settled phrase where each word lasts one second.
    private func timed(_ text: String, from start: Double) -> SpeechUpdate {
        let words = text.split(separator: " ").enumerated().map { index, word in
            SpeechUpdate.Word(
                text: String(word),
                startTime: start + Double(index),
                endTime: start + Double(index) + 1
            )
        }
        return .settled(text: text, words: words)
    }

    @Test func `words from before a backward tap do not undo it`() {
        let tracker = makeTracker()
        tracker.consume(.guess("when shall we"))
        tracker.setPosition(matchIndex: 2)
        #expect(shown(tracker, [
            .guess("when shall we"),
            .settled("When shall we"),
            .guess("we three"),
        ]) == [2, 2, 4])
    }

    @Test func `new words in the same phrase are followed at once`() {
        let tracker = makeTracker()
        tracker.consume(.guess("when shall we"))
        tracker.setPosition(matchIndex: 0)
        #expect(shown(tracker, [
            .guess("when shall we when shall"),
            .settled("When shall we when shall we"),
        ]) == [2, 3])
    }

    @Test func `words from before a forward tap do not move the tracker`() {
        let tracker = makeTracker("hail hail to thee hail to thee thane")
        tracker.consume(.guess("hail to thee"))
        tracker.setPosition(matchIndex: 4)
        #expect(shown(tracker, [.guess("Hail to thee"), .settled("Hail to thee."), .guess("hail to")]) == [4, 4, 6])
    }

    @Test func `a tap between phrases ignores nothing`() {
        let tracker = makeTracker()
        tracker.consume(.settled("when shall we three"))
        tracker.setPosition(matchIndex: 0)
        #expect(shown(tracker, [.guess("when shall")]) == [2])
        tracker.consume(.settled("when shall"))
        tracker.setPosition(matchIndex: 6)
        #expect(shown(tracker, [.guess("in thunder")]) == [8])
    }

    @Test func `old words are still ignored after a correction`() {
        let tracker = makeTracker()
        tracker.consume(.guess("when shall we thr"))
        tracker.setPosition(matchIndex: 0)
        #expect(shown(tracker, [
            .guess("when shall we three"),
            .guess("when shall we three when shall"),
        ]) == [0, 2])
    }

    @Test func `late words move the tracker only until they settle`() {
        let tracker = makeTracker()
        tracker.consume(.guess(text: "when shall", startTime: 0))
        // The speaker has said four words, but only two are recognised.
        tracker.setPosition(matchIndex: 2, audioTime: 4)
        #expect(shown(tracker, [
            .guess(text: "when shall we three", startTime: 0),
            timed("When shall we three", from: 0),
            .guess(text: "we three", startTime: 4),
        ]) == [4, 2, 4])
    }

    @Test func `times keep the new words of a settled phrase`() {
        let tracker = makeTracker()
        tracker.consume(.guess(text: "when shall we", startTime: 0))
        tracker.setPosition(matchIndex: 0, audioTime: 3.5)
        #expect(shown(tracker, [timed("when shall we when shall we", from: 0)]) == [3])
    }

    @Test func `a whole phrase from before the tap is ignored when it settles late`() {
        let tracker = makeTracker()
        tracker.setPosition(matchIndex: 0, audioTime: 5)
        #expect(shown(tracker, [
            timed("when shall", from: 0),
            timed("we three meet", from: 2),
            .guess(text: "when shall", startTime: 5),
        ]) == [0, 0, 2])
    }

    @Test func `a new session forgets the time of the tap`() {
        let tracker = makeTracker()
        tracker.setPosition(matchIndex: 0, audioTime: 500)
        #expect(shown(tracker, [.started, timed("when shall we", from: 0)]) == [0, 3])
    }

    @Test func `cleared words do not move the tracker again`() {
        let tracker = makeTracker()
        tracker.consume(.guess("when shall"))
        tracker.reset()
        #expect(shown(tracker, [.cleared, .guess("when shall"), .guess("when shall when shall")]) == [0, 0, 2])
    }

    @Test func `words can continue from an accepted search`() {
        let tracker = makeTracker()
        tracker.consume(.guess("or in rain"))
        guard case .unique(let match) = tracker.search(transcript: "we three meet", wordsBefore: 20, wordsAfter: 20) else {
            Issue.record("no unique match")
            return
        }
        tracker.accept(match)
        #expect(shown(tracker, [.guess("or in rain"), .guess("or in rain again")]) == [5, 6])
    }

    @Test(arguments: [
        (["when", "shall"], ["when", "shall", "we"], 2),
        (["when", "hur"], ["when", "hurly", "is"], 2),
        (["hail", "hail"], ["hail", "hail", "hail"], 2),
        (["hail", "hail"], ["hail"], 1),
        (["hurlibull", "is", "done"], ["hurlibullee's", "done", "when"], 2),
        ([], ["when"], 0),
        (["when"], [], 0),
    ])
    func `earlier words are counted`(guess: [String], heard: [String], expected: Int) {
        #expect(EarlierSpeech(guess: guess, audioTime: nil).wordCount(in: heard) == expected)
    }

    @Test func `no audio has been accepted at first`() {
        #expect(SpeechService().audioTime == 0)
    }
}
