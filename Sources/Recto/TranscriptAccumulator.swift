/// The text and word count that ``SpeechService`` builds from recognition
/// results.
///
/// This type is separate from the actor so that tests can check the
/// accumulation rules without an analyser, a microphone, or a locale
/// model.
nonisolated struct TranscriptAccumulator {
    private var finalisedText = ""
    private var volatileText = ""
    private var finalisedWordCount = 0

    /// Adds one recognition result. A final result is appended to the
    /// finalised text and its words are counted. A volatile result
    /// replaces the volatile tail and is not counted.
    mutating func append(_ text: String, isFinal: Bool) {
        guard isFinal else {
            volatileText = text
            return
        }
        if !finalisedText.isEmpty, !text.isEmpty {
            finalisedText.append(" ")
        }
        finalisedText.append(text)
        finalisedText = SpeechService.trimmedToWindow(finalisedText)
        volatileText = ""

        // Count the new result, not the trimmed text, so that trimming
        // cannot change the total. Use the parser so that a word here is
        // the same as a word in `ScriptTracker`.
        finalisedWordCount += ScriptParser.parse(text)
            .normalisedWords
            .count { !$0.isEmpty }
    }

    /// The finalised text plus the volatile tail, with the word count.
    var transcript: SpeechService.Transcript {
        let text: String
        if volatileText.isEmpty {
            text = finalisedText
        } else if finalisedText.isEmpty {
            text = volatileText
        } else {
            text = finalisedText + " " + volatileText
        }
        return SpeechService.Transcript(text: text, finalisedWordCount: finalisedWordCount)
    }
}
