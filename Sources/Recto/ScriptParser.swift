import Foundation

/// A stateless parser that converts script text into a ``ParsedScript``.
///
/// The parser splits text on Unicode whitespace and records line breaks
/// in ``ParsedScript/DisplayWord/trailingNewlines``. For each word it
/// produces two forms:
///
/// - A display form, with the original punctuation and case.
/// - A normalised form, lowercased, with leading and trailing
///   punctuation removed. Internal punctuation is kept, so `"don't"`
///   stays `"don't"` and `"rock'n'roll"` stays `"rock'n'roll"`. Straight
///   (`'`) and curly (`\u{2019}`) apostrophes are treated the same.
///
/// `ScriptParser` has no state. You can call it from any isolation
/// context.
///
/// > Note: ``parse(_:title:)`` treats every word as spoken. The display
/// > and match arrays have the same length, and every
/// > ``ParsedScript/DisplayWord`` has a non-`nil`
/// > ``ParsedScript/DisplayWord/matchIndex``. To mark words that are
/// > shown but not spoken, such as a surtitled sound cue, use
/// > ``parse(segments:title:)`` with ``ScriptSegment/isMatchable`` set
/// > to `false`.
public enum ScriptParser {
    /// Parses plain text into a ``ParsedScript``. Every word is treated
    /// as spoken.
    ///
    /// - Parameters:
    ///   - rawText: The script text. Any Unicode content is accepted.
    ///     Line breaks are recorded in
    ///     ``ParsedScript/DisplayWord/trailingNewlines``.
    ///   - title: The script's title. Defaults to the empty string.
    /// - Returns: A script whose display and normalised arrays have the
    ///   same length.
    public static nonisolated func parse(
        _ rawText: String,
        title: String = ""
    ) -> ParsedScript {
        var displayWords: [ParsedScript.DisplayWord] = []
        var normalisedWords: [String] = []
        // Every word in plain text is spoken, so the display and match
        // arrays have the same length.
        appendTokens(of: rawText,
                     matchable: true,
                     into: &displayWords,
                     normalisedWords: &normalisedWords)
        return ParsedScript(
            title: title,
            displayWords: displayWords,
            normalisedWords: normalisedWords
        )
    }

    /// Parses a list of ``ScriptSegment`` values into a ``ParsedScript``.
    /// Each segment becomes one display line.
    ///
    /// Words from a segment with ``ScriptSegment/isMatchable`` set to
    /// `false` are display-only. They appear in
    /// ``ParsedScript/displayWords`` with a `nil`
    /// ``ParsedScript/DisplayWord/matchIndex`` and are not added to
    /// ``ParsedScript/normalisedWords``. The matcher shows them but never
    /// waits to hear them. Matchable segments behave in the same way as
    /// ``parse(_:title:)``.
    ///
    /// A single line break separates each segment from the next. Segments
    /// with no words are skipped and add no line break.
    ///
    /// ```swift
    /// let script = ScriptParser.parse(segments: [
    ///     ScriptSegment(text: "HAMLET", isMatchable: false),
    ///     ScriptSegment(text: "To be, or not to be:"),
    /// ])
    ///
    /// script.displayWords.count    // 7: the speaker name is shown
    /// script.normalisedWords.count // 6: the speaker name is not matched
    /// ```
    ///
    /// See ``ScriptSegment`` for how display-only words affect indexing
    /// and tracking.
    ///
    /// - Parameters:
    ///   - segments: The script's segments, in document order.
    ///   - title: The script's title. Defaults to the empty string.
    /// - Returns: A script whose normalised array omits display-only
    ///   words.
    public static nonisolated func parse(
        segments: [ScriptSegment],
        title: String = ""
    ) -> ParsedScript {
        var displayWords: [ParsedScript.DisplayWord] = []
        var normalisedWords: [String] = []

        for segment in segments {
            let countBefore = displayWords.count
            appendTokens(of: segment.text,
                         matchable: segment.isMatchable,
                         into: &displayWords,
                         normalisedWords: &normalisedWords)

            // Put a line break after the previous segment's last word, but
            // only if this segment added words. Empty segments then add no
            // blank lines, and the final word has no trailing break, as in
            // `parse(_:title:)`.
            if displayWords.count > countBefore, countBefore > 0 {
                let boundary = countBefore - 1
                let previous = displayWords[boundary]
                if previous.trailingNewlines == 0 {
                    displayWords[boundary] = ParsedScript.DisplayWord(
                        id: previous.id,
                        matchIndex: previous.matchIndex,
                        text: previous.text,
                        trailingSpace: false,
                        trailingNewlines: 1
                    )
                }
            }
        }

        return ParsedScript(
            title: title,
            displayWords: displayWords,
            normalisedWords: normalisedWords
        )
    }

    /// Splits `text` on Unicode whitespace and appends each word to
    /// `displayWords`. When `matchable` is `true`, also appends the
    /// normalised form to `normalisedWords`. When `matchable` is `false`,
    /// each word gets a `nil` `matchIndex` and `normalisedWords` is
    /// unchanged.
    private static nonisolated func appendTokens(
        of text: String,
        matchable: Bool,
        into displayWords: inout [ParsedScript.DisplayWord],
        normalisedWords: inout [String]
    ) {
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        let end = scalars.endIndex

        while index < end {
            while index < end, scalars[index].properties.isWhitespace {
                index = scalars.index(after: index)
            }
            guard index < end else { break }

            let tokenStart = index
            while index < end, !scalars[index].properties.isWhitespace {
                index = scalars.index(after: index)
            }
            let tokenSlice = scalars[tokenStart..<index]

            var newlineCount = 0
            var hasSpace = false
            var previousWasCarriageReturn = false
            while index < end, scalars[index].properties.isWhitespace {
                let scalar = scalars[index]
                if CharacterSet.newlines.contains(scalar) {
                    // Count logical line breaks: a CRLF pair is one break,
                    // so don't double-count the "\n" that follows a "\r".
                    if !(scalar == "\n" && previousWasCarriageReturn) {
                        newlineCount += 1
                    }
                    previousWasCarriageReturn = scalar == "\r"
                } else {
                    hasSpace = true
                    previousWasCarriageReturn = false
                }
                index = scalars.index(after: index)
            }

            let matchIndex: Int?
            if matchable {
                matchIndex = normalisedWords.count
                normalisedWords.append(normalise(tokenSlice))
            } else {
                matchIndex = nil
            }
            displayWords.append(
                ParsedScript.DisplayWord(
                    id: displayWords.count,
                    matchIndex: matchIndex,
                    text: String(tokenSlice),
                    trailingSpace: hasSpace && newlineCount == 0,
                    trailingNewlines: newlineCount
                )
            )
        }
    }

    private static nonisolated func normalise(
        _ scalars: String.UnicodeScalarView.SubSequence
    ) -> String {
        let alphanumerics = CharacterSet.alphanumerics
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, !alphanumerics.contains(scalars[start]) {
            start = scalars.index(after: start)
        }
        while end > start {
            let prev = scalars.index(before: end)
            if alphanumerics.contains(scalars[prev]) { break }
            end = prev
        }
        guard start < end else { return "" }
        return String(scalars[start..<end]).lowercased()
    }
}
