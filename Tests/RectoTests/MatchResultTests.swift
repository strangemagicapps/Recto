import Testing
@testable import Recto

@MainActor
@Suite("ScriptTracker match results")
struct MatchResultTests {
    private func makeTracker(
        _ text: String = "the quick brown fox jumps",
        at index: Int = 0,
        offset: Int = 0,
        lookAheadWindow: Int = 10,
        fallback: Bool = true
    ) -> ScriptTracker {
        let tracker = ScriptTracker(
            script: ScriptParser.parse(text),
            offset: offset,
            lookAheadWindow: lookAheadWindow,
            allowSingleWordFallback: fallback
        )
        tracker.setPosition(matchIndex: index)
        return tracker
    }

    // MARK: - consume

    @Test func `a match reports the positions before and after the move`() {
        let tracker = makeTracker(at: 1)
        #expect(tracker.consume(transcript: "quick brown fox") == .advanced(from: 1, to: 4))
        #expect(tracker.currentMatchIndex == 4)
    }

    @Test func `the reported position includes the offset`() {
        #expect(makeTracker(offset: 1).consume(transcript: "the quick") == .advanced(from: 0, to: 3))
    }

    @Test func `words that match nothing give noMatch`() {
        #expect(makeTracker().consume(transcript: "wibble wobble") == .noMatch)
    }

    @Test func `a suppressed single-word match gives noMatch`() {
        #expect(makeTracker(fallback: false).consume(transcript: "brown") == .noMatch)
    }

    @Test(arguments: ["", "  \n", "\u{2014} ..."])
    func `a transcript without usable words gives noWords`(transcript: String) {
        #expect(makeTracker().consume(transcript: transcript) == .noWords)
    }

    @Test func `a match that a negative offset cancels gives matchedWithoutMoving`() {
        let tracker = makeTracker(offset: -2)
        #expect(tracker.consume(transcript: "the quick") == .matchedWithoutMoving)
        #expect(tracker.currentMatchIndex == 0)
    }

    @Test func `cannotAdvance takes priority over noWords and noMatch`() {
        let tracker = makeTracker()
        tracker.consume(transcript: "brown fox jumps")
        #expect(tracker.consume(transcript: "") == .cannotAdvance)
        #expect(tracker.consume(transcript: "wibble") == .cannotAdvance)
    }

    // MARK: - canAdvance and minimumMatchLength

    @Test func `the shortest match depends on the single-word fallback`() {
        #expect(makeTracker(fallback: true).minimumMatchLength == 1)
        #expect(makeTracker(fallback: false).minimumMatchLength == 2)
    }

    @Test func `with the fallback the tracker can move until no words remain`() {
        let tracker = makeTracker(at: 4, fallback: true)
        #expect(tracker.canAdvance)
        #expect(tracker.consume(transcript: "jumps") == .advanced(from: 4, to: 5))
        #expect(!tracker.canAdvance)
    }

    @Test func `without the fallback the tracker can still match the last word`() {
        let tracker = makeTracker(at: 4, fallback: false)
        #expect(tracker.canAdvance)
        #expect(tracker.consume(transcript: "jumps") == .noMatch)
        #expect(tracker.consume(transcript: "fox jumps") == .advanced(from: 4, to: 5))
        #expect(!tracker.canAdvance)
    }

    @Test func `without the fallback a one-word script cannot advance`() {
        #expect(!makeTracker("hello", fallback: false).canAdvance)
    }

    @Test func `a look-ahead window shorter than the shortest match stops the tracker`() {
        #expect(!makeTracker(lookAheadWindow: 1, fallback: false).canAdvance)
        #expect(!makeTracker(lookAheadWindow: 0).canAdvance)
        #expect(!makeTracker(lookAheadWindow: -1).canAdvance)
        #expect(makeTracker(lookAheadWindow: .max).canAdvance)
    }

    @Test func `a trailing dash is not a word that can match`() {
        #expect(makeTracker("the end \u{2014}", at: 1, fallback: false).canAdvance)
        #expect(!makeTracker("the end \u{2014}", at: 2, fallback: false).canAdvance)
        #expect(!makeTracker("the end \u{2014}", at: 2, fallback: true).canAdvance)
    }

    @Test func `a negative offset can stop the tracker before the final word`() {
        // The last match ends at 5, so the furthest position is 4.
        #expect(makeTracker(at: 3, offset: -1).canAdvance)
        #expect(!makeTracker(at: 4, offset: -1).canAdvance)
    }

    @Test func `an empty script cannot advance`() {
        let tracker = makeTracker("")
        #expect(!tracker.canAdvance)
        #expect(tracker.consume(transcript: "hello") == .cannotAdvance)
    }

    @Test @concurrent nonisolated func `results can be compared off the main actor`() async {
        #expect(ScriptTracker.MatchResult.noMatch != .noWords)
    }
}
