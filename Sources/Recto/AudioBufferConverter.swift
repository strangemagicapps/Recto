import AVFoundation
import CoreMedia
import Foundation

/// Converts `AVAudioPCMBuffer` values from `AVAudioEngine` taps into
/// `CMSampleBuffer` values for ``SpeechService/consume(_:)``.
///
/// The conversion is the same on iOS and macOS, so it lives in Recto
/// rather than in each app. The converter has no state. Each call
/// creates a new format description and sample buffer.
///
/// ## When you need it
///
/// ``SpeechService`` accepts audio only as `CMSampleBuffer`, Apple's
/// general container for timed media samples. Some Apple audio APIs
/// produce that type. Others produce `AVAudioPCMBuffer`, the container
/// used by the audio-engine APIs. This converter changes the second type
/// into the first. The type you get depends on the API you use to
/// capture audio. Find your capture method in the lists below.
///
/// **These APIs produce `AVAudioPCMBuffer`. Convert it.** They are the
/// `AVAudioEngine` family, the usual route for live microphone input:
///
/// - `AVAudioEngine`: `installTap(onBus:bufferSize:format:block:)` on
///   `inputNode` delivers `AVAudioPCMBuffer` values to your closure. This
///   is the most common source for a live microphone feed.
/// - `AVAudioFile`: `read(into:)` fills an `AVAudioPCMBuffer` from a
///   file on disk.
///
/// For these, pass each buffer through
/// ``sampleBuffer(from:presentationTime:)`` and give the result to
/// ``SpeechService/consume(_:)``.
///
/// **These APIs produce `CMSampleBuffer`. Skip this converter** and pass
/// the buffers directly to ``SpeechService/consume(_:)``:
///
/// - `AVCaptureSession` with `AVCaptureAudioDataOutput`, the capture
///   stack used for camera and microphone recording. Your
///   `captureOutput(_:didOutput:from:)` delegate method receives
///   `CMSampleBuffer` values.
/// - `AVAssetReader` with `AVAssetReaderTrackOutput`, used to read audio
///   from an existing movie or audio file. `copyNextSampleBuffer()`
///   returns `CMSampleBuffer` values.
/// - A ReplayKit broadcast extension, used to capture system or app
///   audio. Its `processSampleBuffer(_:with:)` callback delivers
///   `CMSampleBuffer` values.
public enum AudioBufferConverter {

    /// Errors thrown by ``sampleBuffer(from:presentationTime:)``.
    public enum ConversionError: Error, Sendable, Equatable {
        /// `CMAudioFormatDescriptionCreate` failed with the given
        /// `OSStatus`.
        case formatDescriptionCreationFailed(OSStatus)

        /// `CMSampleBufferCreate` failed with the given `OSStatus`.
        case sampleBufferCreationFailed(OSStatus)

        /// `CMSampleBufferSetDataBufferFromAudioBufferList` failed with
        /// the given `OSStatus`.
        case dataBufferAttachmentFailed(OSStatus)
    }

    /// Wraps a PCM audio buffer in a `CMSampleBuffer` with the given
    /// presentation timestamp.
    ///
    /// The returned sample buffer shares its audio data with `pcmBuffer`.
    /// Keep `pcmBuffer` alive for as long as you use the sample buffer,
    /// or copy the data out first.
    ///
    /// - Parameters:
    ///   - pcmBuffer: The PCM audio buffer to wrap. Its `frameLength`
    ///     sets the sample count of the result.
    ///   - presentationTime: The presentation timestamp for the result.
    /// - Returns: A new `CMSampleBuffer` that describes the same audio.
    /// - Throws: ``ConversionError`` if a Core Media call fails.
    public nonisolated static func sampleBuffer(
        from pcmBuffer: AVAudioPCMBuffer,
        presentationTime: CMTime
    ) throws -> CMSampleBuffer {
        var asbd = pcmBuffer.format.streamDescription.pointee

        var formatDescription: CMAudioFormatDescription?
        let formatStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard formatStatus == noErr, let formatDescription else {
            throw ConversionError.formatDescriptionCreationFailed(formatStatus)
        }

        let frameCount = CMItemCount(pcmBuffer.frameLength)
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(asbd.mSampleRate)),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard createStatus == noErr, let sampleBuffer else {
            throw ConversionError.sampleBufferCreationFailed(createStatus)
        }

        let attachStatus = CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: pcmBuffer.audioBufferList
        )
        guard attachStatus == noErr else {
            throw ConversionError.dataBufferAttachmentFailed(attachStatus)
        }

        return sampleBuffer
    }
}
