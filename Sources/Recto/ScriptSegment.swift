/// One line of a script, for use with ``ScriptParser/parse(segments:title:)``.
///
/// Use segments when a script mixes spoken text with text that is only
/// shown. Speaker names, stage directions, scene headings, and surtitled
/// sound cues are examples of text that is only shown. The plain-text
/// parser, ``ScriptParser/parse(_:title:)``, treats every word as spoken.
/// Segments let you mark, line by line, which words the matcher must
/// listen for.
///
/// ## Matchable and display-only segments
///
/// The words of every segment appear in ``ParsedScript/displayWords``, so
/// the reader sees the whole script. ``isMatchable`` controls whether the
/// words also enter the match stream:
///
/// - **Matchable** (the default). Each word gets a
///   ``ParsedScript/DisplayWord/matchIndex`` and an entry in
///   ``ParsedScript/normalisedWords``. ``ScriptTracker`` waits to hear it.
/// - **Display-only** (`isMatchable: false`). Each word has a `nil`
///   ``ParsedScript/DisplayWord/matchIndex`` and no entry in
///   ``ParsedScript/normalisedWords``. The tracker never waits for it, so
///   an unspoken cue cannot stall the cursor. The cursor moves directly
///   from the last spoken word before the cue to the first spoken word
///   after it.
///
/// ## Example
///
/// ```swift
/// let script = ScriptParser.parse(segments: [
///     ScriptSegment(text: "HAMLET", isMatchable: false),
///     ScriptSegment(text: "To be, or not to be:"),
///     ScriptSegment(text: "[A distant trumpet]", isMatchable: false),
///     ScriptSegment(text: "that is the question."),
/// ], title: "Hamlet")
///
/// script.displayWords.map(\.text)
/// // ["HAMLET", "To", "be,", "or", "not", "to", "be:",
/// //  "[A", "distant", "trumpet]", "that", "is", "the", "question."]
///
/// script.displayWords.map(\.matchIndex)
/// // [nil, 0, 1, 2, 3, 4, 5, nil, nil, nil, 6, 7, 8, 9]
///
/// script.normalisedWords
/// // ["to", "be", "or", "not", "to", "be", "that", "is", "the", "question"]
///
/// // Matched word 6 ("that") is rendered at display position 10.
/// script.displayIndex(forMatchIndex: 6)  // 10
/// ```
///
/// Display-only words have no match index, so the display and match
/// arrays are not the same length. Do not assume that a position in one
/// array is valid in the other. To convert a match index to a display
/// index, use ``ParsedScript/displayIndex(forMatchIndex:)``. To convert a
/// display index to a match index, use
/// ``ParsedScript/DisplayWord/matchIndex``. When the reader taps a
/// display-only word, ``ScriptTracker/setPosition(displayIndex:snapDirection:audioTime:)``
/// moves the cursor to the nearest spoken word.
///
/// ## Line layout
///
/// Each segment starts on a new display line. The parser sets
/// ``ParsedScript/DisplayWord/trailingNewlines`` to `1` on the last word
/// of the previous segment. The parser skips segments with no words, such
/// as empty or whitespace-only text, and adds no blank line for them. A
/// segment normally holds one line. Line breaks inside ``text`` are kept,
/// in the same way as in ``ScriptParser/parse(_:title:)``.
public nonisolated struct ScriptSegment: Sendable, Equatable {
    /// The source text of the segment, normally one line.
    ///
    /// The parser splits and normalises this text in the same way as
    /// ``ScriptParser/parse(_:title:)``. Punctuation and case are kept for
    /// display and removed for matching.
    public var text: String

    /// Whether the words of this segment enter the match stream.
    ///
    /// When `true` (the default), every word is spoken and the tracker
    /// follows it. When `false`, the words are display-only. They are
    /// shown with a `nil` ``ParsedScript/DisplayWord/matchIndex`` and do
    /// not appear in ``ParsedScript/normalisedWords``.
    public var isMatchable: Bool

    /// Creates a segment.
    ///
    /// - Parameters:
    ///   - text: The source text of the segment, normally one line.
    ///   - isMatchable: Whether the words are spoken and matched against
    ///     speech. Pass `false` for speaker names, stage directions, cues,
    ///     and other text that is shown but not spoken. Defaults to
    ///     `true`.
    public init(text: String, isMatchable: Bool = true) {
        self.text = text
        self.isMatchable = isMatchable
    }
}
