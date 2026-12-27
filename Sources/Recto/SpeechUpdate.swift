import CoreMedia
import Foundation
import Speech

/// One thing that ``SpeechService`` heard, marked as a guess or as
/// settled.
///
/// ``SpeechService/transcripts`` joins settled words and guesses into one
/// text. ``SpeechService/speechUpdates`` keeps them apart, so that a
/// consumer can tell which words may still change:
///
/// ```swift
/// for await update in service.speechUpdates {
///     switch update {
///     case .guess(let text, _):
///         print("may still change:", text)
///     case .settled(let text, _):
///         print("will not change:", text)
///     case .started, .cleared:
///         print("no current guess")
///     }
/// }
/// ```
///
/// Updates are `Codable`, so an app can save them and replay them later.
public nonisolated enum SpeechUpdate: Sendable, Equatable, Codable {
    /// A new session started. ``SpeechService/prepare()`` sends this value
    /// first. Audio times start again from zero.
    case started

    /// ``SpeechService/reset()`` cleared the transcript. The recogniser
    /// does not stop, so a later update can repeat words from before the
    /// reset. Audio times continue.
    case cleared

    /// Words that may still change. A guess replaces the previous guess.
    ///
    /// A guess holds all the words since the last settled phrase. It can
    /// end in half a word. The recogniser gives no score, and no time for
    /// each word.
    ///
    /// - `text`: The words, as the recogniser wrote them.
    /// - `startTime`: The audio time where the guess starts, in seconds.
    ///   `nil` if it is not known.
    case guess(text: String, startTime: TimeInterval?)

    /// Words that the recogniser has finished with. They replace the
    /// current guess and will not change.
    ///
    /// - `text`: The words, as the recogniser wrote them.
    /// - `words`: The same words, one by one, with scores and times.
    case settled(text: String, words: [Word])

    /// One settled word.
    ///
    /// Times are in seconds of audio since ``SpeechService/prepare()``.
    /// They count only the audio that the service accepted, so they are not
    /// clock times.
    public struct Word: Sendable, Equatable, Codable {
        /// The word, with its punctuation and without spaces.
        public let text: String

        /// How sure the recogniser is, from `0` to `1`. `nil` if it gave no
        /// score. If the recogniser scored parts of the word separately,
        /// this is the lowest score.
        public let confidence: Double?

        /// The audio time where the word starts. `nil` if it is not known.
        public let startTime: TimeInterval?

        /// The audio time where the word ends. `nil` if it is not known.
        public let endTime: TimeInterval?

        /// Creates a settled word, for example to test a consumer without
        /// live speech.
        public init(
            text: String,
            confidence: Double? = nil,
            startTime: TimeInterval? = nil,
            endTime: TimeInterval? = nil
        ) {
            self.text = text
            self.confidence = confidence
            self.startTime = startTime
            self.endTime = endTime
        }
    }

    /// Creates an update from the parts of a recognition result.
    init(text: AttributedString, isFinal: Bool, startTime: CMTime) {
        let plainText = String(text.characters)
        self = isFinal
            ? .settled(text: plainText, words: Self.words(in: text))
            : .guess(text: plainText, startTime: startTime.finiteSeconds)
    }

    /// Splits `text` at white space, and gives each word the scores and
    /// times of the runs that it touches.
    ///
    /// The recogniser usually sends one run for each word, but does not
    /// promise to. If a run holds several words, they share its values.
    private static func words(in text: AttributedString) -> [Word] {
        text.characters.indices
            .split { text.characters[$0].isWhitespace }
            .map { indices in
                let word = text[indices.first! ... indices.last!]
                let ranges = word.runs.compactMap(\.audioTimeRange)
                return Word(
                    text: String(word.characters),
                    confidence: word.runs.compactMap(\.transcriptionConfidence).min(),
                    startTime: ranges.compactMap(\.start.finiteSeconds).min(),
                    endTime: ranges.compactMap(\.end.finiteSeconds).max()
                )
            }
    }
}

private nonisolated extension CMTime {
    /// The time in seconds, or `nil` if it is invalid or infinite. JSON
    /// cannot hold those values.
    var finiteSeconds: Double? {
        isNumeric ? seconds : nil
    }
}
