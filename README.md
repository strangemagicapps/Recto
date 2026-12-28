# Recto

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstrangemagicapps%2FRecto%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/strangemagicapps/Recto) [![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstrangemagicapps%2FRecto%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/strangemagicapps/Recto)

A Swift package that provides the shared script-following engine for
**Quarto** (macOS surtitle engine) and **Lilt** (iOS autocue app).
Recto contains the script model, the matcher, and the on-device speech
recognition service. It contains no UI, no persistence, and no
platform-specific capture pipeline.

*Recto* is the right-hand page of an open book, the side a reader's eye
falls on first.

## Documentation

The full API reference, including the matcher algorithm and design
rationale, is published as DocC documentation at
**[strangemagicapps.github.io/Recto](https://strangemagicapps.github.io/Recto/documentation/recto)**.
It is rebuilt and deployed on each release.

## Requirements

- iOS 26.0+ / iPadOS 26.0+ / macOS 26.0+ / tvOS 26.0+ / visionOS 26.0+
- Swift 6.3 toolchain (Xcode 26)
- Swift 6 language mode (strict concurrency, main-actor-by-default isolation)
- System frameworks only: `Foundation`, `Speech`, `AVFoundation`

Recto uses the `SpeechAnalyzer` and `SpeechTranscriber` APIs introduced
in iOS 26, macOS 26, and the related OS releases. It does **not** use
the older `SFSpeechRecognizer` API.

## Installation

Add Recto to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/strangemagicapps/Recto.git", from: "0.1.0"),
],
targets: [
    .target(name: "MyApp", dependencies: ["Recto"]),
]
```

During co-development, an app can reference the package by local path.
Switch to a tagged version when the API is stable.

## Public API

Recto has eight public types.

| Type | Role |
| --- | --- |
| `ParsedScript` | A `Sendable` value type that holds the parsed script. |
| `ScriptParser` | A stateless parser that produces a `ParsedScript`. |
| `ScriptSegment` | One line of a script, marked as spoken or display-only. |
| `ScriptTracker` | A `@MainActor @Observable` matcher. It moves a cursor through the script as transcripts arrive. |
| `SpeechService` | An actor that wraps `SpeechAnalyzer` and `SpeechTranscriber`. It consumes `CMSampleBuffer`s and sends transcripts and errors on `AsyncStream`s. |
| `SpeechUpdate` | A guess or some settled words, from `SpeechService.speechUpdates`. Settled words have scores and times. |
| `SpeechRecording` | A record of the updates from a session, for replay in tests. It holds words, not audio. |
| `AudioBufferConverter` | A helper that converts `AVAudioPCMBuffer` to `CMSampleBuffer`. |

See the [published DocC documentation](https://strangemagicapps.github.io/Recto/documentation/recto)
for the full API reference, matcher algorithm, and design rationale.

## Usage

### iOS, `CMSampleBuffer` capture

```swift
import Recto

let speechService = SpeechService(locale: Locale(identifier: "en-GB"))
try await speechService.prepare()

let parsedScript = ScriptParser.parse(script.rawText, title: script.title)
let tracker = ScriptTracker(
    script: parsedScript,
    offset: 1,
    lookAheadWindow: 10,
    allowSingleWordFallback: true
)

Task {
    for await transcript in speechService.transcripts {
        await MainActor.run {
            _ = tracker.consume(transcript: transcript)
        }
    }
}

Task {
    for await error in speechService.errors {
        // Log the error or show it in the UI. Errors do not stop the service.
    }
}

// Feed buffers from your capture pipeline:
await speechService.consume(sampleBuffer)

// On shutdown:
await speechService.finish()
```

### macOS, `AVAudioEngine` capture

```swift
import Recto
import AVFoundation

let speechService = SpeechService(locale: Locale(identifier: "en-GB"))
try await speechService.prepare()

let audioEngine = AVAudioEngine()
audioEngine.inputNode.installTap(
    onBus: 0,
    bufferSize: 1024,
    format: audioEngine.inputNode.outputFormat(forBus: 0)
) { pcmBuffer, time in
    Task {
        let sampleBuffer = try AudioBufferConverter.sampleBuffer(
            from: pcmBuffer,
            presentationTime: time.audioBufferPresentationTime
        )
        await speechService.consume(sampleBuffer)
    }
}

let tracker = ScriptTracker(
    script: ScriptParser.parse(script.rawText, title: script.title),
    offset: -1,
    lookAheadWindow: 8,
    allowSingleWordFallback: false   // Strict matching for surtitles.
)
```

## Recordings for tests

A `SpeechRecording` holds what the recogniser sent, so that a test can
replay a session without a microphone. To make one from an audio file:

```sh
cd Tools/RecordSpeech
swift run record-speech speech.m4a speech.json
```

The tool plays the file at normal speed. The output has words, scores and
times, but no audio.

Recordings in `Tests/RectoTests/Recordings` are public. Add only:

- text that is in the public domain, for example Shakespeare
- speech from a synthetic voice, or from speakers who agreed to publish
  their words
- words that you have read first. Off-script talk is recorded too.

Keep all other recordings out of this repository.

## Concurrency

- `ParsedScript` is `Sendable`.
- `ScriptTracker` is isolated to the main actor and is **not**
  `Sendable`. Code that runs off the main actor must call it through
  `MainActor.run`, as in the example above.
- `SpeechService` is an `actor`. Its `transcripts`, `transcriptUpdates`,
  `speechUpdates` and `errors` streams are `nonisolated`. You can observe them
  independently.

## Style

- Use British English in comments and DocC.
- Public symbols use US-English spelling where it matches Apple
  convention, for example `Color` or `synchronize`.

## Releases

Releases are managed by [release-please](https://github.com/googleapis/release-please).
Each merge to `main` opens or updates a release PR. That PR maintains
`CHANGELOG.md` and bumps the version in `.release-please-manifest.json`.
When the release PR is merged, release-please creates the git tag and the
GitHub Release. PR titles become the squash-merge commit subject, so they
must follow [Conventional Commits](https://www.conventionalcommits.org/).
Examples:

- `feat: add streaming transcript filter` gives a minor bump.
- `fix: handle empty script in tracker` gives a patch bump.
- `feat!: rename SpeechService.consume` gives a major bump after 1.0.0.
  Before 1.0.0, the config treats it as a minor bump.
- `docs:`, `chore:`, `refactor:`, `test:`, `build:`, and `ci:` give no
  version bump.

## Licence

[MIT](./LICENSE)
