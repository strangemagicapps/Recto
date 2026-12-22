import Testing
@testable import Recto

@MainActor
@Suite("ScriptTracker search")
struct ScriptTrackerSearchTests {
    // "and the king" starts at 0 and 8; "went home" is at 11.
    private static let text =
        "and the king spoke to his loyal men and the king went home"

    private func makeTracker(at index: Int = 0, offset: Int = 0, text: String = text) -> ScriptTracker {
        let tracker = ScriptTracker(script: ScriptParser.parse(text), offset: offset)
        tracker.setPosition(matchIndex: index)
        return tracker
    }

    @Test func `a match after the cursor is unique and does not move the cursor`() {
        let tracker = makeTracker(at: 1)
        let result = tracker.search(transcript: "his loyal men", wordsBefore: 0, wordsAfter: 20)
        #expect(result == .unique(.init(matchedRange: 5 ..< 8, targetIndex: 8, distance: 7)))
        #expect(tracker.currentMatchIndex == 1)
    }

    @Test func `a match before the cursor has a negative distance and does not move the cursor`() {
        let tracker = makeTracker(at: 10)
        let result = tracker.search(transcript: "king spoke to", wordsBefore: 10, wordsAfter: 0)
        #expect(result == .unique(.init(matchedRange: 2 ..< 5, targetIndex: 5, distance: -5)))
        #expect(tracker.currentMatchIndex == 10)
    }

    @Test func `a match can straddle the cursor`() {
        let tracker = makeTracker(at: 6)
        let result = tracker.search(transcript: "his loyal men", wordsBefore: 1, wordsAfter: 2)
        #expect(result == .unique(.init(matchedRange: 5 ..< 8, targetIndex: 8, distance: 2)))
    }

    @Test func `a match that ends at the cursor has a distance of zero`() {
        let tracker = makeTracker(at: 8)
        let result = tracker.search(transcript: "his loyal men", wordsBefore: 5, wordsAfter: 5)
        #expect(result == .unique(.init(matchedRange: 5 ..< 8, targetIndex: 8, distance: 0)))
    }

    @Test func `a repeated phrase is ambiguous and lists every match in script order`() {
        let tracker = makeTracker(at: 5)
        let result = tracker.search(transcript: "and the king", wordsBefore: .max, wordsAfter: .max)
        #expect(result == .ambiguous([
            .init(matchedRange: 0 ..< 3, targetIndex: 3, distance: -2),
            .init(matchedRange: 8 ..< 11, targetIndex: 11, distance: 6),
        ]))
        #expect(tracker.currentMatchIndex == 5)
    }

    @Test func `overlapping matches are ambiguous`() {
        let tracker = makeTracker(text: "no no no no")
        let result = tracker.search(transcript: "no no no", wordsBefore: 0, wordsAfter: 10)
        #expect(result == .ambiguous([
            .init(matchedRange: 0 ..< 3, targetIndex: 3, distance: 3),
            .init(matchedRange: 1 ..< 4, targetIndex: 4, distance: 4),
        ]))
    }

    @Test func `a longer probe resolves an ambiguous phrase`() {
        let tracker = makeTracker(at: 5)
        let result = tracker.search(
            transcript: "loyal men and the king", wordsBefore: .max, wordsAfter: .max, probeLength: 5
        )
        #expect(result == .unique(.init(matchedRange: 6 ..< 11, targetIndex: 11, distance: 6)))
    }

    @Test func `a long probe is not cut short by the 80-character tail`() {
        let words = (0 ..< 30).map { "extraordinary\($0)" }
        let tracker = makeTracker(text: words.joined(separator: " "))
        let result = tracker.search(
            transcript: words[0 ..< 20].joined(separator: " "),
            wordsBefore: 0, wordsAfter: .max, probeLength: 12
        )
        #expect(result == .unique(.init(matchedRange: 8 ..< 20, targetIndex: 20, distance: 20)))
    }

    @Test func `matches must be fully inside the range`() {
        let tracker = makeTracker(at: 6)
        #expect(tracker.search(transcript: "his loyal men", wordsBefore: 0, wordsAfter: 10) == .noMatch)
        #expect(tracker.search(transcript: "his loyal men", wordsBefore: 1, wordsAfter: 1) == .noMatch)
        #expect(tracker.search(transcript: "his loyal men", wordsBefore: -1, wordsAfter: -1) == .noMatch)
    }

    @Test func `the search never falls back to a shorter probe`() {
        let tracker = makeTracker()
        #expect(tracker.search(transcript: "loyal men", wordsBefore: 0, wordsAfter: .max) == .noMatch)
        #expect(tracker.search(transcript: "wibble loyal men", wordsBefore: 0, wordsAfter: .max) == .noMatch)
        #expect(tracker.search(transcript: "", wordsBefore: 0, wordsAfter: .max, probeLength: 0) == .noMatch)
    }

    @Test func `an empty script gives no match`() {
        let tracker = makeTracker(text: "")
        #expect(tracker.search(transcript: "and the king", wordsBefore: .max, wordsAfter: .max) == .noMatch)
    }

    @Test(arguments: [(0, "his loyal men", 8), (12, "king spoke to", 5), (0, "king went home", 13)])
    func `accept moves the cursor in either direction and to the end`(start: Int, transcript: String, expected: Int) throws {
        let tracker = makeTracker(at: start)
        let result = tracker.search(transcript: transcript, wordsBefore: .max, wordsAfter: .max)
        guard case .unique(let match) = result else {
            Issue.record("expected a unique match, got \(result)")
            return
        }
        tracker.accept(match)
        #expect(tracker.currentMatchIndex == expected)
    }

    @Test func `the target includes the offset`() {
        let tracker = makeTracker(offset: -1)
        let result = tracker.search(transcript: "his loyal men", wordsBefore: 0, wordsAfter: .max)
        #expect(result == .unique(.init(matchedRange: 5 ..< 8, targetIndex: 7, distance: 7)))
    }

    @Test func `the target is clamped to the end of the script`() {
        let tracker = makeTracker(offset: 5)
        let result = tracker.search(transcript: "king went home", wordsBefore: 0, wordsAfter: .max)
        #expect(result == .unique(.init(matchedRange: 10 ..< 13, targetIndex: 13, distance: 13)))
    }

    @Test @concurrent nonisolated func `results can be compared off the main actor`() async {
        let match = ScriptTracker.SearchMatch(matchedRange: 0 ..< 3, targetIndex: 3, distance: 3)
        #expect(ScriptTracker.SearchResult.unique(match) != .noMatch)
    }
}
