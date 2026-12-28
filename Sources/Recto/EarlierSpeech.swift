import Foundation

/// The words that were spoken before the app moved the tracker, for
/// example with a tap. They can arrive again after the move, and must not
/// undo it.
nonisolated struct EarlierSpeech: Equatable {
    /// The words of the guess that was current at the move.
    var guess: [String]

    /// The audio time of the move, or `nil` if the app did not give one.
    var audioTime: TimeInterval?

    /// Whether there is nothing left to ignore.
    var isEmpty: Bool { guess.isEmpty && audioTime == nil }

    /// The number of words at the start of `heard` that are the earlier
    /// guess, perhaps corrected.
    ///
    /// This is the start of `heard` that changes into ``guess`` with the
    /// fewest added, removed and replaced words. If two are equal, it is
    /// the one whose length is nearest to that of ``guess``.
    func wordCount(in heard: [String]) -> Int {
        guard !guess.isEmpty else { return 0 }
        // costs[n] is the number of changes between the first n heard words
        // and the part of the guess that the loop has reached.
        var costs = Array(0 ... heard.count)
        for (row, old) in guess.enumerated() {
            var diagonal = costs[0]
            costs[0] = row + 1
            for column in heard.indices {
                let replaced = diagonal + (heard[column] == old ? 0 : 1)
                diagonal = costs[column + 1]
                costs[column + 1] = min(replaced, diagonal + 1, costs[column] + 1)
            }
        }
        return costs.indices.min {
            (costs[$0], abs($0 - guess.count)) < (costs[$1], abs($1 - guess.count))
        } ?? 0
    }
}
