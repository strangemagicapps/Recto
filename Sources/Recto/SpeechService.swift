@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Speech
import Synchronization

/// On-device speech-to-text service for the Strange Magic page-format
/// apps.
///
/// `SpeechService` wraps the iOS 26 and macOS 26 `SpeechAnalyzer` and
/// `SpeechTranscriber` APIs in one actor. You pass it audio as
/// `CMSampleBuffer` values and read recognised text from the
/// ``transcripts`` stream. The service does the rest. It downloads the
/// on-device language model, selects an audio format the analyser
/// accepts, and resamples each incoming buffer to that format.
///
/// The service has these properties:
///
/// - **On-device only.** Recognition never contacts a server. There is
///   no cloud fallback.
/// - **Cumulative transcripts.** Each value on ``transcripts`` is the
///   recognised text so far: the finalised text plus the latest volatile
///   tail. A consumer such as ``ScriptTracker`` can act on the newest
///   value and ignore earlier ones. The finalised text is capped at a
///   trailing window, as described in ``transcripts``. Sessions can run
///   for hours, and no consumer reads more than the last few dozen
///   characters.
/// - **Exact word counts.** ``transcriptUpdates`` sends the same text as
///   ``transcripts``, together with the number of finalised words. Use it
///   when you must know how many new words the speaker said.
/// - **Guesses and settled words kept apart.** ``speechUpdates`` marks
///   each update as a guess or as settled. Settled words have scores and
///   times.
/// - **Independent error stream.** Non-fatal problems, such as a dropped
///   buffer, arrive on ``errors`` and do not interrupt the transcript
///   streams. Fatal setup failures throw from ``prepare()``.
/// - **Automatic format conversion.** ``consume(_:)`` accepts PCM buffers
///   in any format and resamples them. You do not have to match the
///   analyser's format yourself.
///
/// The host app owns audio capture. `SpeechService` only consumes
/// buffers. If your capture API produces `AVAudioPCMBuffer` values, as
/// `AVAudioEngine` does, convert each one with ``AudioBufferConverter``
/// first. If it produces `CMSampleBuffer` values, as `AVCaptureSession`
/// does, pass them in directly.
///
/// ## Lifecycle
///
/// Use one service per session, in this order:
///
/// 1. ``init(locale:)``
/// 2. ``prepare()``
/// 3. ``consume(_:)``, once per buffer
/// 4. ``reset()``, if you need to clear the transcript
/// 5. ``finish()`` when done. `deinit` also closes the streams.
///
/// After ``finish()``, all streams are closed. Discard the service. Do
/// not call ``prepare()`` again.
///
/// ## Example
///
/// This example captures the microphone with `AVAudioEngine`, passes
/// each buffer to the service, and observes transcripts and non-fatal
/// errors. Start the stream consumers before you call ``prepare()``, so
/// that no early output is lost:
///
/// ```swift
/// import AVFoundation
/// import Recto
///
/// let service = SpeechService(locale: Locale(identifier: "en-GB"))
///
/// // Recognised text. Each value is the full transcript so far.
/// Task {
///     for await transcript in service.transcripts {
///         print("heard:", transcript)
///     }
/// }
///
/// // Non-fatal problems; recognition keeps running.
/// Task {
///     for await error in service.errors {
///         print("speech error:", error)
///     }
/// }
///
/// // Download the model if needed, then start the analyser.
/// try await service.prepare()
///
/// // Feed live microphone audio. The engine delivers `AVAudioPCMBuffer`s,
/// // so convert each one to a `CMSampleBuffer` before `consume(_:)`.
/// let engine = AVAudioEngine()
/// engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, when in
///     let time = CMTime(value: when.sampleTime, timescale: CMTimeScale(when.sampleRate))
///     guard let sampleBuffer = try? AudioBufferConverter.sampleBuffer(
///         from: buffer,
///         presentationTime: time
///     ) else { return }
///     Task { await service.consume(sampleBuffer) }
/// }
/// try engine.start()
///
/// // Later, when the session ends:
/// engine.stop()
/// engine.inputNode.removeTap(onBus: 0)
/// await service.finish()
/// ```
///
/// On first run, the language model may need to download. This can take
/// some time. Read ``modelState`` to drive your UI. It reports
/// ``ModelState/downloading(progress:)``, with a fraction from `0.0` to
/// `1.0`, while the model installs, and ``ModelState/ready`` when
/// recognition can start.
public actor SpeechService {

    /// The lifecycle state of the on-device recognition model.
    public nonisolated enum ModelState: Sendable, Equatable {
        /// The model is not prepared. Either ``prepare()`` has not been
        /// called, or a previous session has ended.
        case notReady

        /// The on-device model is downloading. `progress` is a fraction
        /// from `0.0` to `1.0`.
        case downloading(progress: Double)

        /// The model is installed and the analyser accepts audio buffers.
        case ready

        /// The model or analyser failed. The service does not accept
        /// buffers until ``prepare()`` is called again.
        case failed
    }

    /// Errors raised by ``SpeechService``.
    ///
    /// Non-fatal errors, such as ``audioConversionFailed``, are sent on
    /// the ``errors`` stream. Fatal setup errors are thrown from
    /// ``prepare()``.
    public nonisolated enum SpeechServiceError: Error, Sendable, Equatable {
        /// `SpeechTranscriber` does not support the requested locale on
        /// this device.
        case unsupportedLocale(Locale)

        /// The on-device model download failed. The string describes the
        /// underlying error.
        case modelDownloadFailed(underlying: String)

        /// An audio buffer could not be converted to the analyser's
        /// format. The buffer was dropped. The service continues to
        /// accept buffers.
        case audioConversionFailed

        /// The analyser failed during a session. The string describes
        /// the underlying error. The service no longer accepts buffers.
        /// Call ``prepare()`` to restart.
        case analyserFailed(underlying: String)

        /// A method that needs a prepared analyser, usually
        /// ``consume(_:)``, was called before ``prepare()`` succeeded.
        case notPrepared
    }

    /// The recognised text at one moment, with the number of finalised
    /// words.
    public nonisolated struct Transcript: Sendable, Equatable {
        /// The finalised text plus the volatile tail, exactly as
        /// ``SpeechService/transcripts`` sends it.
        public let text: String

        /// The number of finalised words since the last
        /// ``SpeechService/prepare()`` or ``SpeechService/reset()``.
        ///
        /// This number never decreases between those calls. Trimming
        /// ``text`` does not change it. Volatile words count only when
        /// they become final. Words are counted as ``ScriptTracker``
        /// counts them: a token with no letters or digits, such as a
        /// dash, is not a word.
        public let finalisedWordCount: Int

        /// Creates a transcript value, for example to test a consumer
        /// without live speech.
        ///
        /// - Parameters:
        ///   - text: The recognised text.
        ///   - finalisedWordCount: The number of finalised words.
        public init(text: String, finalisedWordCount: Int) {
            self.text = text
            self.finalisedWordCount = finalisedWordCount
        }
    }

    /// The current lifecycle state of the recognition model.
    public private(set) var modelState: ModelState = .notReady

    /// The cumulative recognised text, sent on every transcription
    /// update.
    ///
    /// Each value is cumulative within a bounded window, not from the
    /// start of the session. The finalised text is trimmed to about its
    /// last 1,000 characters, always at a word boundary. A performance
    /// that lasts hours therefore does not build a string that is copied
    /// on every update. Each value is a suffix of what was said. Only the
    /// oldest text is dropped. Consumers in this package read at most the
    /// last 80 characters, so the window is wide enough for them. Do not
    /// treat a value as a complete record of the session.
    ///
    /// The stream stays open across analyser sessions. Only ``finish()``,
    /// or deallocation, closes it. You can iterate the stream on any
    /// actor.
    ///
    /// If values arrive faster than you read them, the stream keeps the
    /// newest 64 and drops older ones. Because values are cumulative, the
    /// newest value still holds the latest text.
    public nonisolated let transcripts: AsyncStream<String>

    /// The cumulative recognised text with a count of finalised words,
    /// sent on every transcription update.
    ///
    /// This stream sends a value whenever ``transcripts`` does, with the
    /// same text and the same limits. You can read either stream and
    /// ignore the other. To find the number of new words, subtract the
    /// ``Transcript/finalisedWordCount`` of an earlier value from that of
    /// a later one. ``prepare()`` and ``reset()`` set the count to zero.
    public nonisolated let transcriptUpdates: AsyncStream<Transcript>

    /// Guesses and settled words, sent separately.
    ///
    /// Unlike ``transcripts``, these values are not cumulative. A
    /// ``SpeechUpdate/guess(text:startTime:)`` replaces the previous guess.
    /// A ``SpeechUpdate/settled(text:words:)`` holds only the words that
    /// have just settled. Read every value, in order.
    ///
    /// The stream stays open across analyser sessions, and
    /// ``SpeechUpdate/started`` marks the start of each one. If values
    /// arrive faster than you read them, the stream keeps the newest 1,024
    /// and drops older ones. This is several minutes of speech.
    public nonisolated let speechUpdates: AsyncStream<SpeechUpdate>

    /// The number of seconds of audio that the service has accepted since
    /// ``prepare()``.
    ///
    /// This is on the same scale as the times in ``speechUpdates``. Read it
    /// when the user taps a word, and pass it to
    /// ``ScriptTracker/setPosition(matchIndex:audioTime:)``. You can read
    /// it on any actor.
    public nonisolated var audioTime: TimeInterval {
        acceptedAudio.withLock { $0 }
    }

    private nonisolated let acceptedAudio = Mutex<TimeInterval>(0)

    /// Non-fatal errors raised during recognition.
    ///
    /// This stream is independent of the transcript streams. A value here does not close them.
    public nonisolated let errors: AsyncStream<SpeechServiceError>

    private nonisolated let transcriptsContinuation: AsyncStream<String>.Continuation
    private nonisolated let transcriptUpdatesContinuation: AsyncStream<Transcript>.Continuation
    private nonisolated let speechUpdatesContinuation: AsyncStream<SpeechUpdate>.Continuation
    private nonisolated let errorsContinuation: AsyncStream<SpeechServiceError>.Continuation

    private let locale: Locale

    private var transcriber: SpeechTranscriber?
    private var analyzer: SpeechAnalyzer?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?

    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    private var accumulator = TranscriptAccumulator()
    private var isFinished: Bool = false

    /// The number of finalised characters to keep behind the newest
    /// words.
    ///
    /// This is about ten times more than any consumer reads.
    /// ``ScriptTracker`` reads the last 80 characters. Trimming therefore
    /// never removes text a matcher is about to use, and the string stays
    /// bounded during a long, unattended show.
    static let retainedCharacterCount = 1_000

    /// The number of unread values that each transcript stream keeps.
    ///
    /// Most consumers read only one of the two transcript streams. Without
    /// a limit, the unread stream would grow for the full length of a show.
    static let transcriptBufferLimit = 64

    /// The number of unread values that ``speechUpdates`` keeps.
    ///
    /// This is larger than ``transcriptBufferLimit``, because a dropped
    /// value loses words. It is limited, because most apps read only one
    /// stream.
    static let speechUpdateBufferLimit = 1_024

    /// Creates a service for the given locale.
    ///
    /// ``prepare()`` validates the locale. Initialisation never fails.
    ///
    /// - Parameter locale: The locale to recognise. Defaults to `en-GB`.
    public init(locale: Locale = Locale(identifier: "en-GB")) {
        self.locale = locale

        var transcriptsContinuation: AsyncStream<String>.Continuation!
        self.transcripts = AsyncStream(
            bufferingPolicy: .bufferingNewest(Self.transcriptBufferLimit)
        ) { transcriptsContinuation = $0 }
        self.transcriptsContinuation = transcriptsContinuation

        var transcriptUpdatesContinuation: AsyncStream<Transcript>.Continuation!
        self.transcriptUpdates = AsyncStream(
            bufferingPolicy: .bufferingNewest(Self.transcriptBufferLimit)
        ) { transcriptUpdatesContinuation = $0 }
        self.transcriptUpdatesContinuation = transcriptUpdatesContinuation

        var speechUpdatesContinuation: AsyncStream<SpeechUpdate>.Continuation!
        self.speechUpdates = AsyncStream(
            bufferingPolicy: .bufferingNewest(Self.speechUpdateBufferLimit)
        ) { speechUpdatesContinuation = $0 }
        self.speechUpdatesContinuation = speechUpdatesContinuation

        var errorsContinuation: AsyncStream<SpeechServiceError>.Continuation!
        self.errors = AsyncStream { errorsContinuation = $0 }
        self.errorsContinuation = errorsContinuation
    }

    deinit {
        transcriptsContinuation.finish()
        transcriptUpdatesContinuation.finish()
        speechUpdatesContinuation.finish()
        errorsContinuation.finish()
    }

    /// Validates the locale, downloads the on-device model if needed,
    /// and starts the analyser.
    ///
    /// If the service is already prepared, this method ends the previous
    /// session before it starts a new one.
    ///
    /// - Throws: ``SpeechServiceError/unsupportedLocale(_:)`` if the
    ///   locale is not supported.
    ///   ``SpeechServiceError/modelDownloadFailed(underlying:)`` if the
    ///   model download fails.
    ///   ``SpeechServiceError/analyserFailed(underlying:)`` if the
    ///   analyser does not start.
    public func prepare() async throws {
        guard !isFinished else {
            throw SpeechServiceError.notPrepared
        }

        tearDownAnalyser()
        modelState = .notReady

        let supportedLocales = await SpeechTranscriber.supportedLocales
        let normalisedRequested = locale.identifier(.bcp47).lowercased()
        let isSupported = supportedLocales.contains { candidate in
            candidate.identifier(.bcp47).lowercased() == normalisedRequested
        }
        guard isSupported else {
            throw SpeechServiceError.unsupportedLocale(locale)
        }

        // Scores and times do not change the text or the order of results.
        // Do not add `.alternativeTranscriptions` without care: one guess
        // then settles in several pieces, not all at once.
        let preset = SpeechTranscriber.Preset.progressiveTranscription
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: preset.transcriptionOptions,
            reportingOptions: preset.reportingOptions,
            attributeOptions: preset.attributeOptions
                .union([.audioTimeRange, .transcriptionConfidence])
        )

        _ = try? await AssetInventory.reserve(locale: locale)

        if let request = try? await AssetInventory.assetInstallationRequest(
            supporting: [transcriber]
        ) {
            modelState = .downloading(progress: request.progress.fractionCompleted)
            progressTask = Task { [weak self] in
                while !Task.isCancelled {
                    let fraction = request.progress.fractionCompleted
                    await self?.updateDownloadProgress(fraction)
                    if request.progress.isFinished || request.progress.isCancelled {
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }

            do {
                try await request.downloadAndInstall()
            } catch {
                progressTask?.cancel()
                progressTask = nil
                modelState = .failed
                let description = String(describing: error)
                errorsContinuation.yield(.modelDownloadFailed(underlying: description))
                throw SpeechServiceError.modelDownloadFailed(underlying: description)
            }

            progressTask?.cancel()
            progressTask = nil
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber],
            considering: nil
        ) else {
            modelState = .failed
            let description = "no compatible audio format available"
            errorsContinuation.yield(.analyserFailed(underlying: description))
            throw SpeechServiceError.analyserFailed(underlying: description)
        }

        let (inputSequence, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        self.transcriber = transcriber
        self.analyzer = analyzer
        self.inputBuilder = inputBuilder
        self.analyzerFormat = format
        self.converter = nil
        self.converterInputFormat = nil
        self.accumulator = TranscriptAccumulator()
        acceptedAudio.withLock { $0 = 0 }
        speechUpdatesContinuation.yield(.started)

        self.resultsTask = Task { [weak self] in
            await self?.consumeResults(from: transcriber)
        }

        do {
            try await analyzer.start(inputSequence: inputSequence)
        } catch {
            tearDownAnalyser()
            modelState = .failed
            let description = String(describing: error)
            errorsContinuation.yield(.analyserFailed(underlying: description))
            throw SpeechServiceError.analyserFailed(underlying: description)
        }

        modelState = .ready
    }

    /// Submits an audio buffer to the analyser.
    ///
    /// If the buffer cannot be converted to the analyser's format, the
    /// service sends ``SpeechServiceError/audioConversionFailed`` on
    /// ``errors`` and drops the buffer. The service stays usable. Buffers
    /// submitted before ``prepare()`` succeeds, or after a fatal failure,
    /// are ignored without an error.
    ///
    /// If your audio comes from `AVAudioEngine`, convert each
    /// `AVAudioPCMBuffer` with
    /// ``AudioBufferConverter/sampleBuffer(from:presentationTime:)``
    /// first.
    ///
    /// - Parameter buffer: A `CMSampleBuffer` of PCM audio.
    public func consume(_ buffer: CMSampleBuffer) async {
        guard !isFinished, modelState == .ready,
              let inputBuilder, let analyzerFormat else {
            return
        }

        guard let pcmBuffer = makePCMBuffer(from: buffer, targetFormat: analyzerFormat) else {
            errorsContinuation.yield(.audioConversionFailed)
            return
        }

        let input = AnalyzerInput(buffer: pcmBuffer)
        inputBuilder.yield(input)
        let duration = Double(pcmBuffer.frameLength) / pcmBuffer.format.sampleRate
        acceptedAudio.withLock { $0 += duration }
    }

    /// Clears the accumulated transcript without stopping the analyser.
    /// The service sends an empty string on ``transcripts``, and an empty
    /// ``Transcript`` with a word count of zero on ``transcriptUpdates``.
    /// Later values start from empty. ``speechUpdates`` sends
    /// ``SpeechUpdate/cleared``.
    public func reset() async {
        accumulator = TranscriptAccumulator()
        speechUpdatesContinuation.yield(.cleared)
        yieldTranscript()
    }

    /// Stops the analyser, closes all streams, and releases resources.
    /// Calling this method more than once has no further effect.
    public func finish() async {
        guard !isFinished else { return }
        isFinished = true

        if let inputBuilder {
            inputBuilder.finish()
        }
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }

        tearDownAnalyser()

        transcriptsContinuation.finish()
        transcriptUpdatesContinuation.finish()
        speechUpdatesContinuation.finish()
        errorsContinuation.finish()
    }

    private func updateDownloadProgress(_ fraction: Double) {
        guard case .downloading(let previous) = modelState, previous != fraction else { return }
        modelState = .downloading(progress: fraction)
    }

    private func consumeResults(from transcriber: SpeechTranscriber) async {
        do {
            for try await result in transcriber.results {
                handleResult(result)
            }
        } catch {
            handleAnalyserFailure(error)
        }
    }

    private func handleResult(_ result: SpeechTranscriber.Result) {
        handleResult(text: result.text, isFinal: result.isFinal, startTime: result.range.start)
    }

    /// Sends one recognition result on every stream. Tests call this method
    /// directly, because they cannot create a `SpeechTranscriber.Result`.
    func handleResult(text: AttributedString, isFinal: Bool, startTime: CMTime) {
        accumulator.append(String(text.characters), isFinal: isFinal)
        speechUpdatesContinuation.yield(
            SpeechUpdate(text: text, isFinal: isFinal, startTime: startTime)
        )
        yieldTranscript()
    }

    private func yieldTranscript() {
        let transcript = accumulator.transcript
        transcriptsContinuation.yield(transcript.text)
        transcriptUpdatesContinuation.yield(transcript)
    }

    /// Returns the last ``retainedCharacterCount`` characters of `text`,
    /// cut at a word boundary. The result never starts with a partial
    /// word. A partial word would otherwise become a false probe for the
    /// matcher.
    ///
    /// This method is pure and `static`, so tests can check the windowing
    /// rule without an analyser, a microphone, or a locale model.
    static func trimmedToWindow(_ text: String) -> String {
        guard text.count > retainedCharacterCount else { return text }

        let tail = text.suffix(retainedCharacterCount)
        guard let firstSpace = tail.firstIndex(of: " ") else { return String(tail) }
        return String(tail[tail.index(after: firstSpace)...])
    }

    private func handleAnalyserFailure(_ error: any Error) {
        guard !isFinished else { return }
        modelState = .failed
        errorsContinuation.yield(.analyserFailed(underlying: String(describing: error)))
        if let inputBuilder {
            inputBuilder.finish()
        }
        self.inputBuilder = nil
    }

    private func tearDownAnalyser() {
        progressTask?.cancel()
        progressTask = nil
        resultsTask?.cancel()
        resultsTask = nil

        inputBuilder?.finish()
        inputBuilder = nil
        analyzer = nil
        transcriber = nil
        analyzerFormat = nil
        converter = nil
        converterInputFormat = nil
    }

    private func makePCMBuffer(
        from sampleBuffer: CMSampleBuffer,
        targetFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return nil
        }
        let inputFormat = AVAudioFormat(cmAudioFormatDescription: formatDescription)

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let inputBuffer = AVAudioPCMBuffer(
                pcmFormat: inputFormat,
                frameCapacity: frameCount
              ) else {
            return nil
        }
        inputBuffer.frameLength = frameCount

        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: inputBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else { return nil }

        if inputFormat.isEqual(targetFormat) {
            return inputBuffer
        }

        if converter == nil || converterInputFormat?.isEqual(inputFormat) != true {
            converter = AVAudioConverter(from: inputFormat, to: targetFormat)
            converterInputFormat = inputFormat
        }
        guard let converter else { return nil }

        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(frameCount) * ratio + 1024)
        guard let outputBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outputCapacity
        ) else {
            return nil
        }

        // Use the callback-based convert API. It supports sample-rate
        // conversion and reports failures as Swift errors. The single-buffer
        // `convert(to:from:)` overload throws an Objective-C exception, which
        // Swift cannot catch, when the source and destination sample rates
        // differ.
        final class InputState: @unchecked Sendable { var supplied = false }
        let state = InputState()
        var convertError: NSError?
        let status = converter.convert(to: outputBuffer, error: &convertError) { _, outStatus in
            if state.supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            state.supplied = true
            outStatus.pointee = .haveData
            return inputBuffer
        }
        guard status != .error, convertError == nil, outputBuffer.frameLength > 0 else {
            return nil
        }
        return outputBuffer
    }
}
