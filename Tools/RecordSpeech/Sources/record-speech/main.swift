import AVFoundation
import Foundation
import Recto

// Plays an audio file into SpeechService at normal speed, and saves the
// updates as a SpeechRecording. The output holds words, not audio.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.count == 2, let input = arguments.first, let output = arguments.last else {
    fail("Usage: record-speech <audio file> <output.json>")
}

let file = try AVAudioFile(forReading: URL(filePath: input))
let service = SpeechService(locale: Locale(identifier: "en-GB"))
let clock = ContinuousClock()

let errors = Task {
    for await error in service.errors {
        FileHandle.standardError.write(Data("Speech error: \(error)\n".utf8))
    }
}

print("Preparing the speech model...")
try await service.prepare()
let start = clock.now

let recorder = Task {
    var recording = SpeechRecording()
    for await update in service.speechUpdates {
        recording.append(update, after: clock.now - start)
        if case .settled(let text, _) = update { print(text) }
    }
    return recording
}

// Send tenths of a second, each at the time when a microphone would.
let sampleRate = file.processingFormat.sampleRate
let framesPerBuffer = AVAudioFrameCount(sampleRate / 10)
while file.framePosition < file.length {
    guard let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat,
        frameCapacity: framesPerBuffer
    ) else { fail("Cannot make an audio buffer.") }
    let position = file.framePosition
    try file.read(into: buffer, frameCount: framesPerBuffer)
    guard buffer.frameLength > 0 else { break }

    let seconds = Double(file.framePosition) / sampleRate
    try await clock.sleep(until: start + .seconds(seconds))
    let time = CMTime(value: position, timescale: CMTimeScale(sampleRate))
    await service.consume(
        try AudioBufferConverter.sampleBuffer(from: buffer, presentationTime: time)
    )
}
await service.finish()

let recording = await recorder.value
errors.cancel()

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
try encoder.encode(recording).write(to: URL(filePath: output))
print("Saved \(recording.entries.count) updates to \(output)")
