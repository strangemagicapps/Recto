import Testing
@testable import Recto

extension SpeechUpdate {
    nonisolated static func guess(_ text: String) -> Self { .guess(text: text, startTime: nil) }
    nonisolated static func settled(_ text: String) -> Self { .settled(text: text, words: []) }
}

@MainActor
@Suite("ScriptTracker settled place")
struct SettledPlaceTests {
    private func makeTracker(
        _ text: String = "that I may hate hail hail hail to thee thane",
        offset: Int = 0,
        lookAheadWindow: Int = 10,
        fallback: Bool = false
    ) -> ScriptTracker {
        ScriptTracker(
            script: ScriptParser.parse(text),
            offset: offset,
            lookAheadWindow: lookAheadWindow,
            allowSingleWordFallback: fallback
        )
    }

    /// Sends each update and returns the speaker's place after it.
    private func places(_ tracker: ScriptTracker, _ updates: [SpeechUpdate]) -> [Int] {
        updates.map { tracker.consume($0).speakerMatchIndex }
    }

    @Test(arguments: [false, true])
    func `three hails move one word at a time`(fallback: Bool) {
        let tracker = makeTracker(fallback: fallback)
        #expect(places(tracker, [
            .settled("That I may hate."),
            .guess("hail"),
            .guess("hail hail"),
            .guess("Hail, hail"),
            .settled("Hail, hail."),
            .guess("hail"),
            .guess("hail"),
            .settled("Hail."),
        ]) == [4, 5, 6, 6, 6, 7, 7, 7])
    }

    @Test func `a corrected guess gives the place of the correction alone`() {
        let corrected = makeTracker()
        #expect(places(corrected, [.guess("that I may hate hail"), .guess("that I may")]) == [5, 3])
        let direct = makeTracker()
        #expect(places(direct, [.guess("that I may")]) == [3])

        #expect(places(corrected, [.settled("that I may hate")]) == places(direct, [.settled("that I may hate")]))
    }

    @Test func `half a word does not move the tracker`() {
        let tracker = makeTracker()
        #expect(places(tracker, [.guess("that I may"), .guess("that I may ha"), .guess("that I may hate")]) == [3, 3, 4])
    }

    @Test func `half a word alone does not cause a jump`() {
        // "a" is the start of "again", but is also a later word.
        let tracker = makeTracker("when we meet in a wood", fallback: true)
        #expect(places(tracker, [.guess("when a"), .guess("when a man"), .guess("when we")]) == [1, 5, 2])
    }

    @Test func `settled words that do not fit leave the settled place`() {
        let tracker = makeTracker()
        #expect(places(tracker, [
            .settled("that I may hate"),
            .settled("Hell. Hell."),
            .guess("could somebody close that door"),
            .settled("Could somebody close that door?"),
            .guess("hail to thee"),
        ]) == [4, 4, 4, 4, 9])
    }

    @Test func `a match can continue across settled phrases`() {
        let tracker = makeTracker("when shall we three meet")
        #expect(places(tracker, [.settled("when shall"), .guess("we"), .settled("we"), .guess("three")]) == [2, 3, 3, 4])
    }

    @Test func `the last word of the script can match`() {
        let tracker = makeTracker("so foul and fair")
        #expect(places(tracker, [.settled("so foul and"), .guess("fair"), .settled("Fair."), .guess("fair")]) == [3, 4, 4, 4])
    }

    @Test func `the result tells if the newest word matched`() {
        let tracker = makeTracker()
        #expect(tracker.consume(.guess("that I")).newestWordMatched)
        #expect(tracker.consume(.guess("that I")).newestWordMatched)
        #expect(!tracker.consume(.guess("that I wibble")).newestWordMatched)
        #expect(!tracker.consume(.guess(" — ")).newestWordMatched)
    }

    @Test(arguments: [0, -1, .min])
    func `a window without words stops the tracker`(window: Int) {
        let tracker = makeTracker(lookAheadWindow: window)
        #expect(places(tracker, [.guess("that I may"), .settled("that I may")]) == [0, 0])
    }

    @Test func `an empty script is safe`() {
        #expect(places(makeTracker(""), [.started, .guess("hail hail"), .settled("hail hail"), .cleared]) == [0, 0, 0, 0])
    }

    @Test func `the offset applies to the shown position only`() {
        let tracker = makeTracker(offset: 2)
        let result = tracker.consume(.guess("that I may"))
        #expect(result.speakerMatchIndex == 3)
        #expect(result.matchIndex == 5)
        #expect(tracker.consume(.guess("that I may hate")).matchIndex == 6)
    }

    @Test func `a move by the app moves the settled place`() {
        let tracker = makeTracker()
        tracker.setPosition(matchIndex: 6)
        #expect(tracker.speakerMatchIndex == 6)
        #expect(places(tracker, [.settled("hail to")]) == [8])
        tracker.reset()
        #expect(places(tracker, [.guess("that I")]) == [2])
    }

    @Test func `a cleared transcript discards the guess`() {
        let tracker = makeTracker()
        #expect(places(tracker, [.settled("that I"), .guess("may hate"), .cleared]) == [2, 4, 2])
    }
}
