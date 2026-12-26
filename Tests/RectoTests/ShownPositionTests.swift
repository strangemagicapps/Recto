import Testing
@testable import Recto

@MainActor
@Suite("ScriptTracker shown position")
struct ShownPositionTests {
    private func makeTracker(rule: ScriptTracker.CorrectionRule, offset: Int = 0) -> ScriptTracker {
        let tracker = ScriptTracker(
            script: ScriptParser.parse(segments: [
                ScriptSegment(text: "FIRST WITCH", isMatchable: false),
                ScriptSegment(text: "when shall we three meet again", isMatchable: true),
            ]),
            offset: offset,
            allowSingleWordFallback: false
        )
        tracker.correctionRule = rule
        return tracker
    }

    private func shown(_ tracker: ScriptTracker, _ updates: [SpeechUpdate]) -> [Int] {
        updates.map { tracker.consume($0).matchIndex }
    }

    private static let correction: [SpeechUpdate] = [
        .guess("when shall we three"),
        .guess("when shall"),
        .settled("When shall"),
        .guess("we three"),
        .guess("we three meet"),
    ]

    @Test func `the default rule waits for the speaker`() {
        let tracker = ScriptTracker(script: ScriptParser.parse("hail"))
        #expect(tracker.correctionRule == .wait)
    }

    @Test func `the shown position waits after a correction`() {
        #expect(shown(makeTracker(rule: .wait), Self.correction) == [4, 4, 4, 4, 5])
    }

    @Test func `the shown position goes back after a correction`() {
        #expect(shown(makeTracker(rule: .goBack), Self.correction) == [4, 2, 2, 4, 5])
    }

    @Test(arguments: [ScriptTracker.CorrectionRule.wait, .goBack])
    func `the speaker's position goes back with either rule`(rule: ScriptTracker.CorrectionRule) {
        let tracker = makeTracker(rule: rule)
        #expect(Self.correction.map { tracker.consume($0).speakerMatchIndex } == [4, 2, 2, 4, 5])
    }

    @Test func `an app can read both positions in the displayed script`() {
        let tracker = makeTracker(rule: .wait)
        _ = shown(tracker, Array(Self.correction.prefix(2)))
        #expect(tracker.currentDisplayIndex == 6)
        #expect(tracker.speakerDisplayIndex == 4)
        tracker.consume(.settled("when shall we three meet again"))
        #expect(tracker.speakerDisplayIndex == nil)
    }

    @Test func `going back stops at a place that the app chose`() {
        let tracker = makeTracker(rule: .goBack, offset: -5)
        tracker.setPosition(matchIndex: 2)
        #expect(shown(tracker, [.guess("we three"), .guess("wibble")]) == [2, 2])
        tracker.offset = 1
        #expect(shown(tracker, [.guess("we three"), .guess("wibble")]) == [5, 2])
    }
}
