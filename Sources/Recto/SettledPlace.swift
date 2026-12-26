/// A place in the script, with the last words that were heard before it.
///
/// ``ScriptTracker`` keeps one of these for the settled words, and works
/// out the speaker's place from it again for each guess. The type is a
/// value, so a guess that proves wrong leaves nothing behind.
nonisolated struct SettledPlace: Equatable {
    /// The index of the next spoken word in the script.
    private(set) var index: Int

    /// The last words that were heard, whether or not they matched. A
    /// phrase can thus continue a match from the phrase before it.
    private var context: [String]

    /// Whether the newest word that was heard matched the script.
    private(set) var newestWordMatched = false

    private static let longestProbe = 3

    init(index: Int, context: [String] = []) {
        self.index = index
        self.context = context.suffix(Self.longestProbe - 1)
    }

    /// Follows `heard` through the script, one word at a time.
    ///
    /// After each word, the last three words are compared with the script,
    /// then the last two, then the last one if `allowsSingleWord` is
    /// `true`. A match must end after the current place, but can start
    /// before it.
    ///
    /// - Parameters:
    ///   - heard: The normalised words, with no empty words.
    ///   - script: ``ParsedScript/normalisedWords``.
    ///   - window: The number of words after the place to search.
    ///   - allowsSingleWord: Whether one word alone can match.
    ///   - lastWordMayBePartial: Whether the last word of `heard` can be
    ///     half a word. Alone, it can then match only the next word of the
    ///     script. It cannot cause a jump.
    func following(
        _ heard: [String],
        in script: [String],
        window: Int,
        allowsSingleWord: Bool,
        lastWordMayBePartial: Bool
    ) -> SettledPlace {
        var place = self
        place.newestWordMatched = false
        let shortestProbe = allowsSingleWord ? 1 : 2

        for (offset, word) in heard.enumerated() {
            let recent = place.context + [word]
            let mayBePartial = lastWordMayBePartial && offset == heard.count - 1
            var match: Int?
            for length in (shortestProbe ... Self.longestProbe).reversed() where recent.count >= length {
                let limit = length == 1 && mayBePartial ? min(window, 1) : window
                match = place.end(of: recent.suffix(length), in: script, window: limit)
                if match != nil { break }
            }
            if let match { place.index = match }
            place.newestWordMatched = match != nil
            place.context = recent.suffix(Self.longestProbe - 1)
        }
        return place
    }

    /// The index after the first match of `probe` that ends after the
    /// place and inside the window.
    private func end(of probe: ArraySlice<String>, in script: [String], window: Int) -> Int? {
        let last = index + min(max(window, 0), script.count - index)
        let first = max(index + 1, probe.count)
        guard first <= last else { return nil }
        return (first ... last).first { script[$0 - probe.count ..< $0].elementsEqual(probe) }
    }
}
