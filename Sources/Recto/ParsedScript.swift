import Foundation

/// A parsed script, ready for display and for matching against speech.
///
/// A `ParsedScript` holds the script's title, a list of display words,
/// and a list of normalised words. ``displayWords`` keeps the original
/// text and layout. ``normalisedWords`` holds only the spoken words, in
/// the form the matcher compares against transcripts.
///
/// There is no public initialiser. Create a `ParsedScript` with
/// ``ScriptParser``:
///
/// - ``ScriptParser/parse(_:title:)`` treats every word as spoken, so
///   ``displayWords`` and ``normalisedWords`` have the same length.
/// - ``ScriptParser/parse(segments:title:)`` accepts ``ScriptSegment``
///   values. A segment can be display-only, for example a speaker name
///   or a stage direction. Display-only words appear in ``displayWords``
///   with a `nil` ``DisplayWord/matchIndex`` and do not appear in
///   ``normalisedWords``. The two arrays can then differ in length. Use
///   ``displayIndex(forMatchIndex:)`` and ``DisplayWord/matchIndex`` to
///   convert between them.
///
/// ```swift
/// let script = ScriptParser.parse("Friends, Romans, countrymen,\nlend me your ears;",
///                                 title: "Julius Caesar")
///
/// script.displayWords.map(\.text)
/// // ["Friends,", "Romans,", "countrymen,", "lend", "me", "your", "ears;"]
///
/// script.normalisedWords
/// // ["friends", "romans", "countrymen", "lend", "me", "your", "ears"]
///
/// script.displayWords[2].trailingNewlines  // 1
/// ```
///
/// `ParsedScript` is `Sendable`. You can pass it between isolation
/// domains.
public nonisolated struct ParsedScript: Sendable {
    /// The script's title, as supplied by the caller. Empty by default.
    public let title: String

    /// The script's words in source order. Each word keeps its original
    /// text and records the whitespace that followed it. Use this array
    /// to render the script.
    public let displayWords: [DisplayWord]

    /// The spoken words, in the form used for matching.
    ///
    /// Each word is lowercased, with leading and trailing punctuation
    /// removed. Internal apostrophes are kept, so `"don't"` stays one
    /// word.
    ///
    /// This array holds only spoken words. Display-only words, such as
    /// speaker names and stage directions, are not included. This array
    /// can therefore be shorter than ``displayWords``. Each spoken
    /// ``DisplayWord`` stores its position in this array as its
    /// ``DisplayWord/matchIndex``.
    public let normalisedWords: [String]

    /// Maps each index in `normalisedWords` to the index in
    /// ``displayWords`` that renders it. Built once at initialisation so
    /// that ``displayIndex(forMatchIndex:)`` runs in constant time.
    private let matchToDisplay: [Int]

    /// One word from a ``ParsedScript``, as it appears in the source text.
    ///
    /// A `DisplayWord` keeps the original text, with its punctuation and
    /// case, and records the whitespace that followed it. This lets a
    /// consumer reproduce the script's layout without parsing it again.
    public struct DisplayWord: Sendable, Identifiable {
        /// The position of this word in ``ParsedScript/displayWords``.
        ///
        /// For the position in the spoken sequence, use ``matchIndex``.
        public let id: Int

        /// The position of this word in ``ParsedScript/normalisedWords``.
        ///
        /// `nil` when the word is display-only, for example a speaker
        /// name, stage direction, or scene heading. Display-only words
        /// are never matched against speech.
        public let matchIndex: Int?

        /// The original word, with punctuation and case unchanged. For
        /// example `"today,"` or `"\u{201C}Hello\u{201D}"`.
        public let text: String

        /// `true` when a space, but no line break, followed the word in
        /// the source. This is usually a space between two words on one
        /// line. When ``trailingNewlines`` is greater than `0`, this
        /// value is always `false`.
        public let trailingSpace: Bool

        /// The number of line breaks that followed the word in the
        /// source.
        ///
        /// `0` means the next word is on the same line. `1` means an
        /// ordinary line break. `2` or more means a blank line, such as a
        /// stanza or paragraph break. A CRLF pair (`"\r\n"`) counts as
        /// one line break. Use this value to reproduce line and paragraph
        /// gaps when you render the script.
        public let trailingNewlines: Int

        /// `true` when at least one line break followed the word in the
        /// source.
        ///
        /// - Warning: Deprecated. This value cannot tell a single line
        ///   break from a blank line. Use ``trailingNewlines`` instead.
        ///   Replace `word.trailingNewline` with
        ///   `word.trailingNewlines > 0`.
        @available(*, deprecated, message: "Use trailingNewlines instead: replace `trailingNewline` with `trailingNewlines > 0` to distinguish line breaks from stanza gaps.")
        public var trailingNewline: Bool { trailingNewlines > 0 }

        init(id: Int, matchIndex: Int?, text: String, trailingSpace: Bool, trailingNewlines: Int) {
            self.id = id
            self.matchIndex = matchIndex
            self.text = text
            self.trailingSpace = trailingSpace
            self.trailingNewlines = trailingNewlines
        }
    }

    init(title: String, displayWords: [DisplayWord], normalisedWords: [String]) {
        self.title = title
        self.displayWords = displayWords
        self.normalisedWords = normalisedWords

        // Map each spoken word back to its display position, so the UI
        // can locate the cursor.
        var matchToDisplay = [Int](repeating: 0, count: normalisedWords.count)
        for word in displayWords {
            if let matchIndex = word.matchIndex, matchToDisplay.indices.contains(matchIndex) {
                matchToDisplay[matchIndex] = word.id
            }
        }
        self.matchToDisplay = matchToDisplay
    }

    /// Returns the position in ``displayWords`` of the spoken word at
    /// `matchIndex`.
    ///
    /// Use this method to convert a matcher position, such as
    /// ``ScriptTracker/currentMatchIndex``, into a position in the
    /// displayed script.
    ///
    /// - Parameter matchIndex: An index into ``normalisedWords``.
    /// - Returns: The matching ``DisplayWord/id``, or `nil` when
    ///   `matchIndex` is outside `0 ..< normalisedWords.count`. For
    ///   example, the cursor sits one past the final word when the script
    ///   is complete.
    public func displayIndex(forMatchIndex matchIndex: Int) -> Int? {
        guard matchToDisplay.indices.contains(matchIndex) else { return nil }
        return matchToDisplay[matchIndex]
    }
}
