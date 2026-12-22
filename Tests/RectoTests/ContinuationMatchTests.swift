import Testing
@testable import Recto

@MainActor
@Suite("ScriptTracker continuation match")
struct ContinuationMatchTests {
    private static let line = "when shall we three meet again"

    private func makeTracker(
        _ text: String = ContinuationMatchTests.line,
        at index: Int = 0,
        offset: Int = 0,
        lookAheadWindow: Int = 10
    ) -> ScriptTracker {
        let tracker = ScriptTracker(
            script: ScriptParser.parse(text),
            offset: offset,
            lookAheadWindow: lookAheadWindow,
            allowSingleWordFallback: false
        )
        tracker.setPosition(matchIndex: index)
        return tracker
    }

    /// Sends the line one word at a time and returns the cursor position
    /// after each word.
    private func positions(offset: Int) -> [Int] {
        let tracker = makeTracker(offset: offset)
        let words = Self.line.split(separator: " ")
        return (1 ... words.count).map { count in
            tracker.consume(transcript: words.prefix(count).joined(separator: " "))
            return tracker.currentMatchIndex
        }
    }

    @Test(arguments: [
        (-1, [0, 1, 2, 3, 4, 5]),
        (0, [0, 2, 3, 4, 5, 6]),
        (1, [0, 3, 4, 5, 6, 6]),
        (2, [0, 4, 5, 6, 6, 6]),
    ])
    func `the cursor moves one word for each new word`(offset: Int, expected: [Int]) {
        #expect(positions(offset: offset) == expected)
    }

    @Test func `words that are all before the cursor do not move it`() {
        let tracker = makeTracker(at: 4)
        #expect(tracker.consume(transcript: "when shall we") == .noMatch)
    }

    @Test func `the word before the new word must also match`() {
        let tracker = makeTracker(at: 2)
        #expect(tracker.consume(transcript: "wibble we") == .noMatch)
    }

    @Test func `a look-ahead window of zero still stops the tracker`() {
        let tracker = makeTracker(at: 2, lookAheadWindow: 0)
        #expect(tracker.consume(transcript: "shall we") == .cannotAdvance)
    }

    @Test func `an extreme negative offset stops the tracker safely`() {
        let tracker = makeTracker(at: 2, offset: .min)
        #expect(tracker.consume(transcript: "shall we") == .cannotAdvance)
    }

    // MARK: - Repeated transcripts

    @Test func `a repeated transcript does not count as a new word`() {
        let tracker = makeTracker("hail hail hail king")
        #expect(tracker.consume(transcript: "hail hail") == .advanced(from: 0, to: 2))
        #expect(tracker.consume(transcript: "Hail! Hail!") == .noMatch)
        #expect(tracker.consume(transcript: "hail hail hail") == .advanced(from: 2, to: 3))
    }

    @Test func `a repeated transcript does not undo a tap`() {
        let tracker = makeTracker()
        tracker.consume(transcript: "when shall we")
        tracker.setPosition(matchIndex: 2)
        #expect(tracker.consume(transcript: "When shall we?") == .noMatch)
        #expect(tracker.currentMatchIndex == 2)
    }

    @Test func `a repeat is found when new punctuation shifts a long transcript`() {
        let preamble = String(repeating: "umm er ", count: 30)
        let tracker = makeTracker()
        tracker.consume(transcript: preamble + "when shall we")
        tracker.setPosition(matchIndex: 2)
        #expect(tracker.consume(transcript: preamble + "When, shall we?!") == .noMatch)
    }

    @Test func `a repeat is found after the tracker reaches the end`() {
        let tracker = makeTracker()
        tracker.consume(transcript: "three meet again")
        #expect(tracker.consume(transcript: "meet again wibble shall we") == .cannotAdvance)
        tracker.setPosition(matchIndex: 2)
        #expect(tracker.consume(transcript: "meet again wibble shall we") == .noMatch)
    }

    @Test func `the same words count as new after an empty transcript`() {
        let tracker = makeTracker()
        tracker.consume(transcript: "when shall we")
        tracker.setPosition(matchIndex: 2)
        tracker.consume(transcript: "")
        #expect(tracker.consume(transcript: "when shall we") == .advanced(from: 2, to: 3))
    }
}
