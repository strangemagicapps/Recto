import Foundation
import Observation

/// An observable cursor that moves through a ``ParsedScript`` as speech
/// transcripts arrive.
///
/// `ScriptTracker` is the matching engine used by Quarto and Lilt. Give it
/// each update from ``SpeechService/speechUpdates`` with ``consume(_:)``.
/// It normalises the words in the same way as ``ScriptParser``, and looks
/// for them in a look-ahead window of the script.
///
/// The tracker has two positions:
///
/// - ``speakerMatchIndex`` is where the speaker is. The tracker works it
///   out from the last settled words and the current guess. It can move
///   back when the recogniser corrects a guess.
/// - ``currentMatchIndex`` is the position to show. By default, it only
///   moves forward. See ``correctionRule``.
///
/// ``consume(transcript:)`` is the older way to drive the tracker. It
/// takes the joined text of ``SpeechService/transcripts``, and only moves
/// forward.
///
/// ``setPosition(matchIndex:audioTime:)`` and
/// ``setPosition(displayIndex:snapDirection:audioTime:)`` are for user-driven
/// movement, such as drag-to-scroll or tap-to-jump. They ignore the
/// forward-only rule and clamp the cursor to the script's valid range.
///
/// ## Taps during a phrase
///
/// Words spoken before a tap can arrive after it, as a repeated guess or
/// as settled words. With ``consume(_:)``, they do not undo the tap. The
/// tracker ignores the words that were in the guess at the time of the
/// tap, and follows new words in the same phrase without a delay.
///
/// Give the audio time of the tap too:
///
/// ```swift
/// tracker.setPosition(displayIndex: word.id, audioTime: speech.audioTime)
/// ```
///
/// A word can be spoken before the tap, but recognised after it. In a
/// guess it looks like a new word, and can move the tracker for a moment.
/// When the phrase settles, each word has a time, and the tracker goes
/// back to the correct place. Without `audioTime`, it cannot do this.
///
/// ## Concurrency
///
/// `ScriptTracker` is isolated to the main actor and is not `Sendable`.
/// SwiftUI expects `@Observable` state to change on the main actor. Read
/// properties, call ``consume(_:)``, and call `setPosition` on
/// the main actor only:
///
/// ```swift
/// Task {
///     for await update in speechService.speechUpdates {
///         await MainActor.run {
///             _ = tracker.consume(update)
///         }
///     }
/// }
/// ```
///
/// ## Driving the tracker from a host app
///
/// A SwiftUI host usually does the following:
///
/// 1. Parses the script once with ``ScriptParser``.
/// 2. Keeps the tracker as view state.
/// 3. Renders ``ParsedScript/displayWords`` and highlights the word at
///    ``currentDisplayIndex``.
/// 4. Feeds ``consume(_:)`` from ``SpeechService/speechUpdates``.
/// 5. Moves the cursor with ``setPosition(displayIndex:snapDirection:audioTime:)``
///    when the user taps a word.
///
/// ```swift
/// import Recto
/// import SwiftUI
///
/// struct AutocueView: View {
///     @State private var tracker: ScriptTracker
///     private let speech = SpeechService()
///
///     init(scriptText: String) {
///         let script = ScriptParser.parse(scriptText, title: "Act I")
///         _tracker = State(initialValue: ScriptTracker(script: script))
///     }
///
///     var body: some View {
///         ScrollView {
///             FlowLayout {  // any wrapping layout the app provides
///                 ForEach(tracker.script.displayWords) { word in
///                     Text(word.text)
///                         .fontWeight(
///                             word.id == tracker.currentDisplayIndex ? .bold : .regular
///                         )
///                         .onTapGesture {
///                             // Skip forward past speaker names and stage directions.
///                             tracker.setPosition(
///                                 displayIndex: word.id,
///                                 snapDirection: .forward,
///                                 audioTime: speech.audioTime
///                             )
///                         }
///                 }
///             }
///         }
///         .task {
///             // A SwiftUI `.task` body runs on the main actor, so the
///             // tracker can be called directly. No `MainActor.run` is needed.
///             try? await speech.prepare()
///             for await update in speech.speechUpdates {
///                 tracker.consume(update)
///             }
///         }
///     }
/// }
/// ```
///
/// The host app owns audio capture. Capture buffers and pass them to
/// ``SpeechService/consume(_:)``. If your capture API produces
/// `AVAudioPCMBuffer` values, convert them with ``AudioBufferConverter``
/// first. See ``SpeechService`` for details.
@MainActor
@Observable
public final class ScriptTracker {
    /// The script the tracker follows. Set once at initialisation.
    public let script: ParsedScript

    /// The index in ``ParsedScript/normalisedWords`` of the next spoken
    /// word the tracker expects to hear. Starts at `0`.
    ///
    /// This is the position to show. ``consume(transcript:)`` moves it
    /// forward only. ``consume(_:)`` also moves it forward only, unless
    /// ``correctionRule`` is ``CorrectionRule/goBack``.
    /// ``setPosition(matchIndex:audioTime:)`` moves it in either direction. This
    /// index refers to the spoken sequence, which omits display-only
    /// words. Do not use it to index ``ParsedScript/displayWords``. Use
    /// ``currentDisplayIndex`` for the cursor's position in the displayed
    /// script.
    public private(set) var currentMatchIndex: Int = 0

    /// The index in ``ParsedScript/normalisedWords`` of the next word that
    /// the speaker is expected to say.
    ///
    /// ``consume(_:)`` works this out again for each guess, so it can move
    /// back when the recogniser corrects a guess. It does not include
    /// ``offset``. Use ``currentMatchIndex`` for the position to show.
    public private(set) var speakerMatchIndex: Int = 0

    /// The position in ``ParsedScript/displayWords`` of the word at
    /// ``speakerMatchIndex``. `nil` when the speaker has said the final
    /// word.
    public var speakerDisplayIndex: Int? {
        script.displayIndex(forMatchIndex: speakerMatchIndex)
    }

    /// What ``currentMatchIndex`` does when a corrected guess moves
    /// ``speakerMatchIndex`` back.
    public nonisolated enum CorrectionRule: Sendable {
        /// The shown position stays where it is until the speaker passes
        /// it. This prevents flicker, and follows the rule "when unsure,
        /// hold".
        case wait

        /// The shown position goes back with the speaker. It can flicker,
        /// but always shows the latest result. It never goes back past the
        /// last settled words.
        case goBack
    }

    /// What ``currentMatchIndex`` does when the recogniser corrects a
    /// guess. Defaults to ``CorrectionRule/wait``.
    ///
    /// This affects ``consume(_:)`` only. A change applies from the next
    /// update.
    public var correctionRule: CorrectionRule = .wait

    /// The index in ``ParsedScript/normalisedWords`` of the next spoken
    /// word the tracker expects to hear.
    ///
    /// - Important: Deprecated. The name suggests a position in the
    ///   displayed script, which is wrong. Use ``currentMatchIndex`` for
    ///   the matcher position, or ``currentDisplayIndex`` for the position
    ///   in ``ParsedScript/displayWords``.
    @available(*, deprecated, renamed: "currentMatchIndex", message: "Use currentMatchIndex for the matcher position, or currentDisplayIndex to index displayWords.")
    public var currentWordIndex: Int { currentMatchIndex }

    /// The position in ``ParsedScript/displayWords`` of the word at
    /// ``currentMatchIndex``. `nil` when the cursor is one past the final
    /// word.
    ///
    /// Use this property to highlight the current word in a UI.
    /// ``currentMatchIndex`` indexes the spoken sequence, which omits
    /// display-only words, so it cannot index the displayed script
    /// directly. This property converts it with
    /// ``ParsedScript/displayIndex(forMatchIndex:)`` in constant time.
    public var currentDisplayIndex: Int? {
        script.displayIndex(forMatchIndex: currentMatchIndex)
    }

    /// A signed value added to the cursor position after each successful
    /// match.
    ///
    /// With the default of `0`, the cursor lands on the word after the
    /// last matched word, which is the next word expected. A positive
    /// value moves the cursor further ahead. A negative value moves it
    /// back towards the matched words. The forward-only rule still
    /// applies: a negative offset never reduces ``currentMatchIndex``.
    public var offset: Int

    /// The number of spoken words after ``currentMatchIndex`` that the
    /// matcher searches on each ``consume(transcript:)`` call.
    ///
    /// A wider window tolerates more skipped or paraphrased text, but
    /// produces more false matches.
    public var lookAheadWindow: Int

    /// Whether the matcher may try a one-word probe when the three-word
    /// and two-word probes find no match.
    ///
    /// Set this to `false` when a wrong match is costly, for example in
    /// live surtitling. Set it to `true` for more tolerant uses, for
    /// example a handheld teleprompter.
    public let allowSingleWordFallback: Bool

    /// The number of words in the shortest probe that the matcher tries:
    /// `1` when ``allowSingleWordFallback`` is `true`, otherwise `2`.
    public var minimumMatchLength: Int {
        allowSingleWordFallback ? Self.lastResortProbeLength : Self.fallbackProbeLength
    }

    /// Whether any speech can move the cursor forward from its current
    /// position.
    ///
    /// This value is `false` when no match can end after the cursor. This
    /// usually means the end of the script. When one word remains, the
    /// tracker can still move, because a match can start with the word
    /// before the cursor. A script with only one word is different: without
    /// the single-word fallback, the tracker cannot move.
    /// This value is also `false` when a negative ``offset`` cancels the
    /// movement of every possible match.
    ///
    /// ``consume(transcript:)`` returns ``MatchResult/cannotAdvance``
    /// exactly when this value is `false`.
    public var canAdvance: Bool {
        let words = script.normalisedWords
        return probeLengths.contains { length in
            let range = searchRange(probeLength: length, allowsContinuation: true)
            guard range.count >= length else { return false }

            // A token with no letters or digits normalises to an empty
            // word, which no probe matches.
            return (range.lowerBound + length ... range.upperBound).contains { end in
                cursorIndex(afterMatchEndingAt: end) > currentMatchIndex
                    && words[end - length ..< end].allSatisfy { !$0.isEmpty }
            }
        }
    }

    /// The probe lengths that ``consume(transcript:)`` tries, in order.
    private var probeLengths: [Int] {
        allowSingleWordFallback
            ? [Self.primaryProbeLength, Self.fallbackProbeLength, Self.lastResortProbeLength]
            : [Self.primaryProbeLength, Self.fallbackProbeLength]
    }

    /// The indices that ``consume(transcript:)`` searches for a probe of
    /// `probeLength` words.
    ///
    /// The range starts at the cursor. If `allowsContinuation` is `true`,
    /// it starts early enough for a probe to join words that the cursor
    /// has passed to one new word. The last match ended at the cursor
    /// minus ``offset``, so the range is measured from there. A one-word
    /// probe has no earlier words to join, so its range does not change.
    private func searchRange(probeLength: Int, allowsContinuation: Bool) -> Range<Int> {
        let cursor = currentMatchIndex
        let remaining = script.normalisedWords.count - cursor
        let end = cursor + min(max(lookAheadWindow, 0), remaining)
        guard allowsContinuation, probeLength > 1, end > cursor else { return cursor ..< end }

        // Limit the offset before using it, so that extreme values are safe.
        let limitedOffset = min(max(offset, -probeLength), cursor)
        let start = cursor - limitedOffset - (probeLength - 1)
        return min(max(start, 0), cursor) ..< end
    }

    /// Applies ``offset`` to the end of a match and clamps the result to
    /// the script.
    private func cursorIndex(afterMatchEndingAt matchEnd: Int) -> Int {
        min(max(matchEnd + offset, 0), script.normalisedWords.count)
    }

    private static let tailCharacterCount = 80
    private static let primaryProbeLength = 3
    private static let fallbackProbeLength = 2
    private static let lastResortProbeLength = 1

    /// The number of words that ``consume(transcript:)`` compares to find
    /// out if a transcript is a repeat. This is fewer than the tail holds,
    /// because new punctuation can push a word out of the tail.
    private static let repeatCheckWordCount = 8

    /// The place after the last settled words. Each guess starts here.
    @ObservationIgnored private var settledPlace = SettledPlace(index: 0)

    /// The shown position that belongs to ``settledPlace``.
    @ObservationIgnored private var settledShownIndex = 0

    /// The words of the current guess, including any earlier speech.
    @ObservationIgnored private var guessWords: [String] = []

    /// The words to ignore after the app moves the tracker.
    @ObservationIgnored private var earlierSpeech: EarlierSpeech?

    /// The last words of the previous transcript.
    @ObservationIgnored private var previousWords: [String] = []

    /// Creates a tracker for `script`.
    ///
    /// - Parameters:
    ///   - script: The parsed script to follow.
    ///   - offset: The value added to the cursor position after each
    ///     successful match. Defaults to `0`.
    ///   - lookAheadWindow: The number of words after the cursor that the
    ///     matcher searches on each ``consume(transcript:)`` call.
    ///     Defaults to `10`.
    ///   - allowSingleWordFallback: Whether the matcher may try a
    ///     one-word probe as a last resort. Defaults to `true`.
    public init(
        script: ParsedScript,
        offset: Int = 0,
        lookAheadWindow: Int = 10,
        allowSingleWordFallback: Bool = true
    ) {
        self.script = script
        self.offset = offset
        self.lookAheadWindow = lookAheadWindow
        self.allowSingleWordFallback = allowSingleWordFallback
    }

    /// What a call to ``ScriptTracker/consume(transcript:)`` did.
    public nonisolated enum MatchResult: Sendable, Equatable {
        /// The tracker moved forward. The values are
        /// ``ScriptTracker/currentMatchIndex`` before and after the move.
        case advanced(from: Int, to: Int)

        /// A probe matched, but the tracker did not move, because a
        /// negative ``ScriptTracker/offset`` cancelled the movement. The
        /// speaker is on script.
        case matchedWithoutMoving

        /// The transcript had words, but no probe matched in the
        /// look-ahead window. This is also the usual result when the same
        /// words arrive again after a match.
        case noMatch

        /// The transcript had no words that the tracker can use, for
        /// example an empty string after ``SpeechService/reset()``.
        case noWords

        /// No speech can move the tracker from its position, whatever the
        /// transcript holds. See ``ScriptTracker/canAdvance``.
        case cannotAdvance
    }

    /// Consumes the latest cumulative transcript and moves the cursor
    /// forward if a probe matches.
    ///
    /// The tracker reads only the last 80 characters of `transcript`. You
    /// can pass the full, growing transcript on every update at no extra
    /// cost. Matcher-driven movement is forward only. If the tail of the
    /// transcript matches text before the cursor, the cursor does not
    /// move.
    ///
    /// A probe can start with words that the cursor has already passed, if
    /// it ends with a new word. For example, after "when shall", the
    /// transcript "when shall we" moves the cursor one word.
    ///
    /// ``SpeechService`` can send the same words more than once. If the
    /// last eight words are the same as in the previous call, nobody has
    /// said anything new. The probe must then match only words from the
    /// cursor onwards. If the recogniser corrects one of those eight
    /// words, the tracker treats the transcript as new speech. The cursor
    /// can then move one or two words too far, if the script repeats the
    /// same words or you have just moved the cursor back.
    ///
    /// Pass each value from ``SpeechService/transcripts`` to this method
    /// unchanged.
    ///
    /// - Parameter transcript: The cumulative recognised text so far.
    /// - Returns: Whether the cursor moved, and if not, why. You can ignore
    ///   this value. In a one-line `MainActor.run` closure, write
    ///   `_ = tracker.consume(transcript: transcript)` to prevent an
    ///   unused-result warning.
    ///
    /// - Important: Use ``consume(_:)`` in new code. This method cannot
    ///   tell settled words from guesses. It will be deprecated when Quarto
    ///   and Lilt no longer use it.
    @available(macOS, introduced: 26, deprecated: 100000, message: "Use consume(_:) with SpeechService.speechUpdates.")
    @available(iOS, introduced: 26, deprecated: 100000, message: "Use consume(_:) with SpeechService.speechUpdates.")
    @available(tvOS, introduced: 26, deprecated: 100000, message: "Use consume(_:) with SpeechService.speechUpdates.")
    @available(visionOS, introduced: 26, deprecated: 100000, message: "Use consume(_:) with SpeechService.speechUpdates.")
    @discardableResult
    public func consume(transcript: String) -> MatchResult {
        let tail = String(transcript.suffix(Self.tailCharacterCount))
        let probeWords = ScriptParser.parse(tail)
            .normalisedWords
            .filter { !$0.isEmpty }

        // Record the words even if the tracker cannot move, so that a
        // repeat is still found after the host app moves the cursor.
        let lastWords = Array(probeWords.suffix(Self.repeatCheckWordCount))
        let hasNewWords = lastWords != previousWords
        previousWords = lastWords

        guard canAdvance else { return .cannotAdvance }
        guard !probeWords.isEmpty else { return .noWords }

        for length in probeLengths {
            guard probeWords.count >= length else { continue }
            let probe = probeWords.suffix(length)
            let range = searchRange(probeLength: length, allowsContinuation: hasNewWords)
            guard let match = script.normalisedWords[range].firstRange(of: probe) else { continue }

            let previous = currentMatchIndex
            let proposed = cursorIndex(afterMatchEndingAt: match.upperBound)
            guard proposed > previous else { return .matchedWithoutMoving }
            currentMatchIndex = proposed
            place(speakerAt: match.upperBound)
            return .advanced(from: previous, to: proposed)
        }
        return .noMatch
    }

    // MARK: - Guesses and settled words

    /// What a call to ``ScriptTracker/consume(_:)`` did.
    public nonisolated struct UpdateResult: Sendable, Equatable {
        /// ``ScriptTracker/currentMatchIndex`` before the call.
        public let previousMatchIndex: Int

        /// ``ScriptTracker/currentMatchIndex`` after the call.
        public let matchIndex: Int

        /// ``ScriptTracker/speakerMatchIndex`` before the call.
        public let previousSpeakerMatchIndex: Int

        /// ``ScriptTracker/speakerMatchIndex`` after the call.
        public let speakerMatchIndex: Int

        /// Whether the newest word of the update matched the script. This
        /// is also `true` for a repeated guess that matches, although the
        /// tracker does not move. It is `false` if the update has no words.
        public let newestWordMatched: Bool
    }

    /// Follows a guess or some settled words from
    /// ``SpeechService/speechUpdates``.
    ///
    /// The tracker keeps a settled place in the script. Settled words move
    /// that place. For a guess, the tracker starts from the settled place
    /// and works out ``speakerMatchIndex`` again, so a new guess replaces
    /// the old one:
    ///
    /// - A repeated guess gives the same place.
    /// - A corrected guess gives the same place as if the correction had
    ///   arrived first.
    /// - Settled words that do not fit the script leave the settled place
    ///   where it was.
    ///
    /// The tracker compares the last three words with the script, then the
    /// last two, then the last one if ``allowSingleWordFallback`` is
    /// `true`. It does this after each word, inside ``lookAheadWindow``.
    ///
    /// The last word of a guess can be half a word. It normally matches
    /// nothing. If it is also a word of the script, such as "a" from
    /// "again", it can move the tracker only when it fits with the words
    /// before it, or is the next word. The next guess corrects
    /// ``speakerMatchIndex``.
    ///
    /// ``currentMatchIndex`` follows the speaker. ``correctionRule`` says
    /// what it does when a correction moves the speaker back.
    ///
    /// Pass every update to this method, in order. Do not also call
    /// ``consume(transcript:)`` on the same tracker.
    ///
    /// ```swift
    /// for await update in speech.speechUpdates {
    ///     tracker.consume(update)
    /// }
    /// ```
    ///
    /// - Parameter update: The next update.
    /// - Returns: The positions before and after, and whether the newest
    ///   word matched. You can ignore this value.
    @discardableResult
    public func consume(_ update: SpeechUpdate) -> UpdateResult {
        let previous = currentMatchIndex
        let previousSpeaker = speakerMatchIndex
        var newestWordMatched = false

        switch update {
        case .started:
            guessWords = []
            earlierSpeech = nil
            place(speakerAt: settledPlace.index)
        case .cleared:
            // The recogniser can send the cleared words again.
            ignoreEarlierSpeech(audioTime: earlierSpeech?.audioTime)
            settledPlace = SettledPlace(index: settledPlace.index)
            moveSpeaker(to: settledPlace.index)
        case .guess(let text, let startTime):
            let place = follow(newWords(inGuess: text, startTime: startTime), isGuess: true)
            newestWordMatched = place.newestWordMatched
            moveSpeaker(to: place.index)
        case .settled(let text, let words):
            let (heard, isCorrected) = newWords(inSettled: text, words: words)
            let place = follow(heard, isGuess: false)
            newestWordMatched = place.newestWordMatched
            settledShownIndex = shownIndex(forSpeakerAt: place.index)
            settledPlace = place
            // Earlier speech looked new until its times arrived. The app's
            // choice of place comes before the correction rule.
            if isCorrected, currentMatchIndex != settledShownIndex {
                currentMatchIndex = settledShownIndex
            }
            moveSpeaker(to: place.index)
        }

        return UpdateResult(
            previousMatchIndex: previous,
            matchIndex: currentMatchIndex,
            previousSpeakerMatchIndex: previousSpeaker,
            speakerMatchIndex: speakerMatchIndex,
            newestWordMatched: newestWordMatched
        )
    }

    /// The normalised words of `text`, without the empty ones.
    private func matchableWords(in text: String) -> [String] {
        ScriptParser.parse(text).normalisedWords.filter { !$0.isEmpty }
    }

    /// The words of a guess that are not earlier speech.
    private func newWords(inGuess text: String, startTime: TimeInterval?) -> [String] {
        guessWords = matchableWords(in: text)
        guard let earlierSpeech else { return guessWords }
        if let startTime, let moved = earlierSpeech.audioTime, startTime >= moved {
            self.earlierSpeech = nil
            return guessWords
        }
        return Array(guessWords.dropFirst(earlierSpeech.wordCount(in: guessWords)))
    }

    /// The words of a settled phrase that are not earlier speech, and
    /// whether their times showed that a guess had let earlier words
    /// through.
    private func newWords(
        inSettled text: String,
        words: [SpeechUpdate.Word]
    ) -> (words: [String], isCorrected: Bool) {
        let heard = matchableWords(in: text)
        defer { guessWords = [] }
        guard let earlier = earlierSpeech else { return (heard, false) }

        // Times are better evidence than the old guess. They also find
        // words that were spoken before the move but not yet recognised.
        let ends = words.compactMap(\.endTime)
        if let moved = earlier.audioTime, let lastEnd = ends.last, ends.count == words.count {
            let new = words
                .filter { $0.endTime! > moved }
                .flatMap { matchableWords(in: $0.text) }
            // The next phrase can hold earlier speech too, if this one
            // ended before the move.
            earlierSpeech = lastEnd > moved ? nil : EarlierSpeech(guess: [], audioTime: moved)
            return (new, heard.count - new.count > earlier.wordCount(in: heard))
        }
        earlierSpeech = nil
        return (Array(heard.dropFirst(earlier.wordCount(in: heard))), false)
    }

    /// Ignores the words of the current guess if they arrive again.
    private func ignoreEarlierSpeech(audioTime: TimeInterval?) {
        let earlier = EarlierSpeech(guess: guessWords, audioTime: audioTime)
        earlierSpeech = earlier.isEmpty ? nil : earlier
    }

    private func follow(_ heard: [String], isGuess: Bool) -> SettledPlace {
        settledPlace.following(
            heard,
            in: script.normalisedWords,
            window: lookAheadWindow,
            allowsSingleWord: allowSingleWordFallback,
            lastWordMayBePartial: isGuess
        )
    }

    /// The position to show for a speaker at `index`, before the
    /// correction rule. Never before the settled shown position, so that a
    /// negative ``offset`` cannot undo a move by the app.
    private func shownIndex(forSpeakerAt index: Int) -> Int {
        guard index != settledPlace.index else { return settledShownIndex }
        return max(settledShownIndex, cursorIndex(afterMatchEndingAt: index))
    }

    /// Moves the speaker's position, and the shown position as
    /// ``correctionRule`` allows.
    private func moveSpeaker(to index: Int) {
        var shown = shownIndex(forSpeakerAt: index)
        if correctionRule == .wait { shown = max(shown, currentMatchIndex) }

        // Do not notify observers of a value that did not change.
        if index != speakerMatchIndex { speakerMatchIndex = index }
        if shown != currentMatchIndex { currentMatchIndex = shown }
    }

    /// Puts the speaker and the settled place at `index`, for a move that
    /// does not come from ``consume(_:)``.
    ///
    /// - Parameters:
    ///   - index: The index of the next word that the speaker will say.
    ///   - context: The words before it, if they were heard.
    private func place(speakerAt index: Int, context: [String] = []) {
        settledPlace = SettledPlace(index: index, context: context)
        settledShownIndex = currentMatchIndex
        speakerMatchIndex = index
    }

    /// How ``ScriptTracker/setPosition(displayIndex:snapDirection:audioTime:)``
    /// resolves a tap on a display-only word, such as a speaker name or a
    /// stage direction.
    public nonisolated enum SnapDirection: Sendable {
        /// Move to the nearest spoken word at or after the tapped word.
        /// If there is none, move to the nearest spoken word before it.
        case forward
        /// Move to the nearest spoken word at or before the tapped word.
        /// If there is none, move to the nearest spoken word after it.
        case backward
        /// Do not move the cursor.
        case reject
    }

    /// Moves the cursor to `matchIndex`, clamped to the script's valid
    /// range.
    ///
    /// A negative value clamps to `0`. A value at or past the end of the
    /// script clamps to the last valid index. Unlike matcher-driven
    /// movement, this method can move the cursor in either direction. The
    /// next ``consume(transcript:)`` call continues from the new position.
    ///
    /// - Parameter matchIndex: The target index in
    ///   ``ParsedScript/normalisedWords``, the spoken sequence. To move
    ///   the cursor from a tapped display word, use
    ///   ``setPosition(displayIndex:snapDirection:audioTime:)``.
    /// - Parameter audioTime: The value of ``SpeechService/audioTime`` at
    ///   the time of the tap. See ``ScriptTracker``.
    public func setPosition(matchIndex: Int, audioTime: TimeInterval? = nil) {
        let count = script.normalisedWords.count
        guard count > 0 else {
            currentMatchIndex = 0
            return
        }
        currentMatchIndex = min(max(matchIndex, 0), count - 1)
        place(speakerAt: currentMatchIndex)
        ignoreEarlierSpeech(audioTime: audioTime)
    }

    /// Moves the cursor to `index`, clamped to the script's valid range.
    ///
    /// - Parameter index: The target index in
    ///   ``ParsedScript/normalisedWords``.
    @available(*, deprecated, renamed: "setPosition(matchIndex:)", message: "The unlabelled index is a normalisedWords (match) index; use setPosition(matchIndex:), or setPosition(displayIndex:snapDirection:) to jump from a displayed word.")
    public func setPosition(_ index: Int) {
        setPosition(matchIndex: index)
    }

    /// Moves the cursor to a position in ``ParsedScript/displayWords``.
    ///
    /// Use this method for user-driven movement, such as drag-to-scroll
    /// or tap-to-jump. If the word at `displayIndex` is spoken, that is,
    /// its ``ParsedScript/DisplayWord/matchIndex`` is not `nil`, the
    /// cursor moves to that word. If the word is display-only, such as a
    /// speaker name, stage direction, or scene heading, `snapDirection`
    /// decides where the cursor goes. Like ``setPosition(matchIndex:audioTime:)``,
    /// this method ignores the forward-only rule and can move the cursor
    /// in either direction.
    ///
    /// - Parameters:
    ///   - displayIndex: The target position in
    ///     ``ParsedScript/displayWords``. Clamped to the valid range.
    ///   - snapDirection: How to resolve a tap on a display-only word.
    ///     Defaults to ``SnapDirection/forward``.
    ///   - audioTime: The value of ``SpeechService/audioTime`` at the time
    ///     of the tap. See ``ScriptTracker``.
    public func setPosition(
        displayIndex: Int,
        snapDirection: SnapDirection = .forward,
        audioTime: TimeInterval? = nil
    ) {
        let display = script.displayWords
        guard !display.isEmpty else {
            currentMatchIndex = 0
            return
        }
        let clamped = min(max(displayIndex, 0), display.count - 1)

        // A spoken word resolves directly, regardless of snap direction.
        if let matchIndex = display[clamped].matchIndex {
            setPosition(matchIndex: matchIndex, audioTime: audioTime)
            return
        }

        let ahead = display[clamped...].lazy.compactMap(\.matchIndex).first
        let behind = display[...clamped].reversed().lazy.compactMap(\.matchIndex).first

        let target: Int?
        switch snapDirection {
        case .forward: target = ahead ?? behind
        case .backward: target = behind ?? ahead
        case .reject: target = nil
        }
        if let target { setPosition(matchIndex: target, audioTime: audioTime) }
    }

    /// Resets the cursor to the beginning of the script.
    public func reset() {
        currentMatchIndex = 0
        place(speakerAt: 0)
        ignoreEarlierSpeech(audioTime: nil)
    }

    // MARK: - Reacquisition

    /// One place in the script where a
    /// ``ScriptTracker/search(transcript:wordsBefore:wordsAfter:probeLength:)``
    /// probe matched.
    public nonisolated struct SearchMatch: Sendable, Equatable {
        /// The matched words, as a range of indices into
        /// ``ParsedScript/normalisedWords``.
        public let matchedRange: Range<Int>

        /// The value that ``ScriptTracker/currentMatchIndex`` takes if you
        /// pass this match to ``ScriptTracker/accept(_:)``.
        ///
        /// This is the index after the last matched word, plus
        /// ``ScriptTracker/offset``, clamped to the script. It can be one
        /// past the final word.
        public let targetIndex: Int

        /// The number of words from the cursor to ``targetIndex``, at the
        /// time of the search. Negative when the match moves the cursor
        /// back. `0` when the cursor is already in the correct place.
        public let distance: Int
    }

    /// The result of
    /// ``ScriptTracker/search(transcript:wordsBefore:wordsAfter:probeLength:)``.
    public nonisolated enum SearchResult: Sendable, Equatable {
        /// The probe matched at exactly one place in the search range. It
        /// can still occur elsewhere in the script, outside the range.
        case unique(SearchMatch)

        /// The probe matched at two or more places in the search range.
        /// The matches are in script order.
        case ambiguous([SearchMatch])

        /// The probe did not match in the search range, or the transcript
        /// has fewer words than the probe needs.
        case noMatch
    }

    /// Searches the script before and after the cursor for the last words
    /// of `transcript`. Does not move the cursor.
    ///
    /// Use this method to find the speaker's place again after
    /// ``consume(transcript:)`` finds no match for some time, for example
    /// when an actor skips or repeats lines. Examine the result, then call
    /// ``accept(_:)`` if the match is safe:
    ///
    /// ```swift
    /// let result = tracker.search(
    ///     transcript: transcript,
    ///     wordsBefore: 100,
    ///     wordsAfter: 200,
    ///     probeLength: 5
    /// )
    /// if case .unique(let match) = result {
    ///     tracker.accept(match)
    /// }
    /// ```
    ///
    /// Unlike ``consume(transcript:)``, this method tries one probe length
    /// only. It never falls back to a shorter probe, because a short probe
    /// in a wide range gives many false matches. It ignores
    /// ``lookAheadWindow`` and ``allowSingleWordFallback``. It also reads
    /// the full transcript, not only the last 80 characters, so that a
    /// long probe is never cut short.
    ///
    /// - Parameters:
    ///   - transcript: The cumulative recognised text so far.
    ///   - wordsBefore: The number of spoken words before the cursor to
    ///     search. A negative value counts as `0`.
    ///   - wordsAfter: The number of spoken words to search from the cursor
    ///     onwards. A negative value counts as `0`. All words of a match
    ///     must be in the search range.
    ///   - probeLength: The number of words that must match in sequence. A
    ///     longer probe gives fewer false matches, but is more easily
    ///     broken by a misheard word. A value less than `1` counts as `1`.
    ///     Defaults to `3`.
    /// - Returns: Whether the probe matched at one place, at more than one
    ///   place, or not at all.
    public func search(
        transcript: String,
        wordsBefore: Int,
        wordsAfter: Int,
        probeLength: Int = 3
    ) -> SearchResult {
        let words = script.normalisedWords
        let length = max(probeLength, 1)

        let probe = ScriptParser.parse(transcript)
            .normalisedWords
            .filter { !$0.isEmpty }
            .suffix(length)
        guard probe.count == length else { return .noMatch }

        // Limit each distance before adding it, so that `.max` is safe.
        let lower = currentMatchIndex - min(max(wordsBefore, 0), currentMatchIndex)
        let upper = currentMatchIndex + min(max(wordsAfter, 0), words.count - currentMatchIndex)
        guard upper - lower >= length else { return .noMatch }

        // Test every start position. `ranges(of:)` skips overlapping
        // matches, which would report repeated words as unique.
        let matches = (lower ... upper - length).compactMap { start -> SearchMatch? in
            let range = start ..< start + length
            guard words[range].elementsEqual(probe) else { return nil }
            let target = min(max(range.upperBound + offset, 0), words.count)
            return SearchMatch(
                matchedRange: range,
                targetIndex: target,
                distance: target - currentMatchIndex
            )
        }

        guard let first = matches.first else { return .noMatch }
        return matches.count == 1 ? .unique(first) : .ambiguous(matches)
    }

    /// Moves the cursor to the ``SearchMatch/targetIndex`` of `match`.
    ///
    /// This method ignores the forward-only rule and can move the cursor
    /// in either direction. Unlike ``setPosition(matchIndex:audioTime:)``, it can
    /// move the cursor one past the final word, as
    /// ``consume(transcript:)`` does when it matches the end of the script.
    ///
    /// - Parameter match: A match from
    ///   ``search(transcript:wordsBefore:wordsAfter:probeLength:)`` on this
    ///   tracker.
    public func accept(_ match: SearchMatch) {
        let count = script.normalisedWords.count
        currentMatchIndex = min(max(match.targetIndex, 0), count)
        // The speaker said the matched words, so the next word can continue
        // from them.
        let range = match.matchedRange.clamped(to: 0 ..< count)
        place(speakerAt: range.upperBound, context: Array(script.normalisedWords[range]))
        ignoreEarlierSpeech(audioTime: nil)
    }
}
