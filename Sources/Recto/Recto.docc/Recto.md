# ``Recto``

A small, shared script-following engine for the Strange Magic page-format
apps.

## Overview

 [![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstrangemagicapps%2FRecto%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/strangemagicapps/Recto) [![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fstrangemagicapps%2FRecto%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/strangemagicapps/Recto)

Recto is a Swift package that provides the script model, the matcher, and
the on-device speech recognition service shared by **Quarto** (the macOS
surtitle engine, in progress) and **Lilt** (the iOS autocue app). The
package contains no UI, no persistence, and no platform-specific capture
pipeline. The consuming apps own those concerns.

*Recto* is the right-hand page of an open book, the side a reader's eye
falls on first. The package sits underneath Strange Magic's script-driven
apps as the shared text they both rest on.

### What's in the box

- ``ParsedScript``: a `Sendable` value type that holds the script in both
  display and normalised forms.
- ``ScriptParser``: a stateless parser that produces a ``ParsedScript``
  from plain text or from segments.
- ``ScriptSegment``: one line of a script, marked as spoken or
  display-only, for ``ScriptParser/parse(segments:title:)``.
- ``ScriptTracker``: a `@MainActor @Observable` cursor that moves through
  a ``ParsedScript`` as transcripts arrive.
- ``SpeechService``: an actor that wraps the iOS 26 and macOS 26
  `SpeechAnalyzer` and `SpeechTranscriber` APIs. It accepts
  `CMSampleBuffer`s and sends cumulative transcripts and non-fatal errors
  on independent `AsyncStream`s.
- ``SpeechUpdate``: a guess or some settled words, for consumers that must
  know which words may still change.
- ``SpeechRecording``: a record of the updates from a session, for replay in
  tests. It holds words, not audio.
- ``AudioBufferConverter``: a stateless helper that wraps an
  `AVAudioPCMBuffer` from an `AVAudioEngine` tap in a `CMSampleBuffer`
  for ``SpeechService``.

### What's deliberately not

- No UI. Consumers render the script themselves. ``ScriptTracker`` is
  observable, so SwiftUI views can bind to
  ``ScriptTracker/currentDisplayIndex`` directly.
- No persistence. Scripts are parsed from text supplied by the caller.
  Saving and loading are the consuming app's responsibility.
- No capture pipeline. Recto accepts captured audio buffers. It does not
  own `AVAudioEngine`, `AVCaptureSession`, or microphone permission flows.
- No fuzzy matching, ML models, or extra probe strategies. The 3, 2, and
  1-word probes and the 80-character transcript tail come from real use in
  the sibling apps. Do not change them without evidence from real usage.
  To find the speaker's place again after a run with no match, use
  ``ScriptTracker/search(transcript:wordsBefore:wordsAfter:probeLength:)``.
  It reports exact matches only. The caller decides whether to accept one.

### Pipeline

The core types compose into one audio-to-cursor pipeline:

![Recto pipeline: AVAudioPCMBuffer flows through AudioBufferConverter to CMSampleBuffer, into SpeechService, whose speechUpdates stream feeds ScriptTracker, whose currentDisplayIndex drives the UI.](pipeline.svg)

Apps that already produce `CMSampleBuffer`s, for example with
`AVCaptureSession`, can skip the converter and pass buffers directly to
``SpeechService/consume(_:)``. See ``AudioBufferConverter`` for details.

## Topics

### Script model

- ``ParsedScript``
- ``ScriptParser``
- ``ScriptSegment``

### Matching

- ``ScriptTracker``

### Speech recognition

- ``SpeechService``
- ``SpeechUpdate``
- ``SpeechRecording``
- ``AudioBufferConverter``
