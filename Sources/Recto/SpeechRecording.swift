import Foundation

/// A record of what ``SpeechService`` sent during a session, for replay
/// without a microphone.
///
/// A recording holds words, scores and times. It holds no audio. It does
/// hold what people said, so ask the speakers before you share one.
///
/// Recto does not save files. Add each update as it arrives, then encode
/// the recording:
///
/// ```swift
/// var recording = SpeechRecording()
/// let start = ContinuousClock.now
/// for await update in service.speechUpdates {
///     recording.append(update, after: ContinuousClock.now - start)
/// }
/// let data = try JSONEncoder().encode(recording)
/// ```
///
/// To replay it, decode the recording and pass each
/// ``Entry/update`` to your consumer, in order.
public nonisolated struct SpeechRecording: Sendable, Equatable, Codable {
    /// One update, with the time when it arrived.
    public struct Entry: Sendable, Equatable, Codable {
        /// The number of seconds from the start of the recording to the
        /// arrival of the update. This is clock time, not audio time. The
        /// recogniser sends words some time after they are spoken.
        public let arrivalTime: TimeInterval

        /// The update, unchanged.
        public let update: SpeechUpdate
    }

    /// The updates, in the order in which they arrived.
    public private(set) var entries: [Entry] = []

    /// Creates an empty recording.
    public init() {}

    /// Adds an update to the end of the recording.
    ///
    /// - Parameters:
    ///   - update: The update from ``SpeechService/speechUpdates``.
    ///   - elapsed: The time since the recording started.
    public mutating func append(_ update: SpeechUpdate, after elapsed: Duration) {
        entries.append(Entry(arrivalTime: elapsed / .seconds(1), update: update))
    }
}
