import Foundation
import Testing
@testable import Recto

/// A recording from the `Recordings` folder, with its script.
nonisolated struct RecordedSession {
    let recording: SpeechRecording
    let script: ParsedScript

    init(named name: String) throws {
        let folder = try #require(Bundle.module.url(forResource: "Recordings", withExtension: nil))
        let data = try Data(contentsOf: folder.appending(path: "\(name).json"))
        recording = try JSONDecoder().decode(SpeechRecording.self, from: data)
        script = ScriptParser.parse(
            try String(contentsOf: folder.appending(path: "\(name).txt"), encoding: .utf8)
        )
    }

    /// Replays the recording and returns the match index after each update.
    @MainActor
    func positions() -> [Int] {
        let tracker = ScriptTracker(script: script, allowSingleWordFallback: false)
        var accumulator = TranscriptAccumulator()
        return recording.entries.map { entry in
            switch entry.update {
            case .started, .cleared: accumulator = TranscriptAccumulator()
            case .guess(let text, _): accumulator.append(text, isFinal: false)
            case .settled(let text, _): accumulator.append(text, isFinal: true)
            }
            tracker.consume(transcript: accumulator.transcript.text)
            return tracker.currentMatchIndex
        }
    }

    /// The positions at the updates that settled words.
    @MainActor
    func settledPositions() -> [Int] {
        zip(recording.entries, positions()).compactMap { entry, position in
            if case .settled = entry.update { position } else { nil }
        }
    }
}

@MainActor
@Suite("Recording replay")
struct RecordingReplayTests {
    /// Where the speaker really was after each settled phrase. The fourth
    /// phrase is off script. The recogniser heard "Hail" as "Hell", and
    /// "all" as "will".
    private static let witchesTruth = [10, 13, 24, 24, 32, 38]

    @Test func `the same recording always gives the same positions`() throws {
        let session = try RecordedSession(named: "SyntheticWitches")
        #expect(session.positions() == session.positions())
    }

    @Test func `the tracker is near the speaker after each phrase`() throws {
        let session = try RecordedSession(named: "SyntheticWitches")
        let errors = zip(session.settledPositions(), Self.witchesTruth).map { $0 - $1 }
        // The misheard "Hail! Hail! Hail!" puts the tracker three words
        // behind, and the misheard "Banquo" one. See #53.
        #expect(errors == [0, -3, 0, 0, 0, -1])
    }

    @Test func `a recording keeps updates and times through encoding`() throws {
        var recording = SpeechRecording()
        recording.append(.started, after: .zero)
        recording.append(.guess(text: "hail", startTime: 0), after: .milliseconds(1_500))
        let data = try JSONEncoder().encode(recording)
        #expect(try JSONDecoder().decode(SpeechRecording.self, from: data) == recording)
        #expect(recording.entries.map(\.arrivalTime) == [0, 1.5])
    }
}
