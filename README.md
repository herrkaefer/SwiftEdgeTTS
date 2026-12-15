# SwiftEdgeTTS

A Swift library for Edge's online read-aloud service, with a macOS streaming command-line reader. No external package dependencies or Python runtime.

## Command-line reader

Build the current checkout and locate the executable:

```sh
swift build -c release
swift build -c release --show-bin-path
```

Run `edge-speak` from the printed directory. The standard release symlink also works in this checkout:

```sh
.build/release/edge-speak '你好，世界。'
printf '这段文字来自标准输入。' | .build/release/edge-speak
.build/release/edge-speak --voice en-US-JennyNeural --rate=+20% 'Hello, world.'
.build/release/edge-speak --rate=-20% '慢一点朗读。'
.build/release/edge-speak --metrics '测量播放延迟。'
```

The default voice is `zh-CN-XiaoxiaoNeural` (Mandarin), with rate `+0%`. Text arguments are joined with spaces. Without text arguments, the reader consumes UTF-8 standard input through EOF. Use `--` before text beginning with `-`. Empty input, malformed options, synthesis errors and playback failures exit with status 1. Ctrl-C terminates playback and the process.

MP3 bytes flow directly from the WebSocket to `AudioFileStream` and `AudioQueue`. Playback starts with the first available decoded packets; it does not wait for a complete file, transcode, or launch an external player. The command waits until the system audio queue finishes, using the current output device and volume. It does not save an audio file.

`--metrics` writes one JSON object to stderr after playback (or on a synthesis/playback failure, with `success: false`), with times for input readiness, the first audio bytes, parsed packets, queue start, first non-silent signal, reception completion and playback completion. The first signal is detected in a system PCM processing tap at amplitude above 0.0001, using the output host timestamp where available; the `signalMeasurement` field identifies timestamp versus render-callback measurement. This is a software output measurement, not an acoustic recording of the speaker. Hardware, Bluetooth, mute/volume settings and the output route can affect what a listener hears. Metrics instrumentation is disabled by default.

For latency measurements, launch the built Release executable. `swift run` adds SwiftPM startup and potentially compilation; those costs are not intrinsic synthesis latency. [Validation and latency results](artifacts/validation-2026-12-15/REPAIR_REPORT.md).

## Library

Swift 5.9+, macOS 12+ and iOS 15+. Public library protocol, voice model, error cases and existing file-synthesis methods remain available. Version 1.4.0 includes streaming synthesis, connection preparation, and the macOS command-line reader. Add the library with Swift Package Manager:

```swift
.package(url: "https://github.com/herrkaefer/SwiftEdgeTTS.git", from: "1.4.0")
```

### Save an MP3

```swift
import SwiftEdgeTTS

let service = EdgeTTSService()
let url = FileManager.default.temporaryDirectory.appendingPathComponent("speech.mp3")
try await service.synthesize(
    text: "你好，世界。",
    voice: "zh-CN-XiaoxiaoNeural",
    outputURL: url,
    rate: "+0%",
    volume: nil,
    pitch: nil
)
```

`rate` and `volume` accept signed integer percentages such as `+20%` and `-20%`; `pitch` accepts signed integer Hertz such as `+10Hz`. Defaults are `+0%`, `+0%`, `+0Hz`. Malformed values are rejected rather than silently edited. Short voice identifiers and canonical `Microsoft Server Speech Text to Speech Voice (...)` identifiers are accepted.

File output waits for the complete utterance and writes atomically. `synthesizeMultiple(texts:voice:outputDirectory:rate:volume:pitch:)` preserves input order and returns `[URL?]`; individual failures remain `nil` for compatibility. Cancellation propagates. For failure details use individual synthesis calls.

### Receive audio immediately

```swift
try await service.stream(text: "你好，世界。", voice: "zh-CN-XiaoxiaoNeural") { mp3Bytes in
    // Feed these bytes to an incremental MP3 decoder or another consumer.
    // The callback is awaited in order. Throwing stops the connection.
    consume(mp3Bytes)
}
```

`stream` is an additive method on `EdgeTTSService`; existing implementations of `EdgeTTSClient` do not need to change. Cancellation closes the WebSocket. Audio already played cannot be undone if the service subsequently fails; failures still propagate and the CLI exits unsuccessfully. There is no automatic replay of partially received speech.

### Prepare a connection before submission

```swift
let service = EdgeTTSService() // Retain the same instance for preparation and streaming.
try? await service.prepareConnection() // For example, when a text input opens.
// Later, after the user submits:
try await service.stream(text: submittedText, voice: "zh-CN-XiaoxiaoNeural") { bytes in
    consume(bytes)
}
```

Preparation opens one WebSocket and sends audio configuration only. It sends no draft text or synthesis request. The reservation is single-use, shared by concurrent preparation calls, and expires after 15 seconds. A stream can consume it while preparation is still in progress. Further streams open their own connections. A failed or closed prepared socket falls back to a fresh connection only before any audio has been delivered. `await service.cancelPreparedConnection()` discards unused preparation without stopping an active stream. Preparation is optional; existing callers retain the cold connection path.

### Current voices

```swift
let groups = try await service.getAvailableVoices(languageCode: "zh-cn")
for voice in groups["zh-cn"] ?? [] {
    print(voice.shortName, voice.locale, voice.gender)
}
```

`nil` returns language and locale groups; `"zh"` returns the Chinese language group, and `"zh-cn"` returns the exact locale group. Filtering is case-insensitive and uses exact group keys. A voice may occur in both its language and locale groups. The return type remains `[String: [EdgeTTSVoice]]`.

Voice discovery now fetches the live service catalog instead of a stale hardcoded snapshot, so it requires a network connection and propagates failures. VoiceTag arrays are mapped into the existing string fields. Missing optional metadata remains an empty string. Voice discovery is not performed on the CLI playback path.

## Formats and limits

The package requests and exposes **one format**: `audio-24khz-48kbitrate-mono-mp3` (24 kHz, 48 kbps, mono). There is no public output-format selector. Other formats the remote service may support have not been tested or advertised here. MP3 is incrementally received, parsed and played; its use does not require buffering the entire file.

Text is split into requests of at most **4,096 escaped UTF-8 text bytes**, excluding SSML framing. This is a conservative client request size, not a published total service limit. Characters, combining sequences and escaped XML entities are preserved. There is no separate total-character cap, but arguments/stdin and the chunk list are held in memory; file synthesis also buffers all audio. Standard input must reach EOF before synthesis starts. Leading silence can be generated by the service, and longer requests can change service startup latency. Sequential text requests can introduce pauses at boundaries. The CLI allows reception to run ahead of playback, with a 16 MiB cap on queued compressed audio payload (plus packet/buffer metadata). Only at that cap does it apply backpressure; a stalled queue fails rather than waiting indefinitely.

Each receive has a 30-second timeout; requests have a 60-second connection/request timeout. A 403 is retried once only when the server Date demonstrates substantial clock skew, using an in-process correction. System time and networking settings are never changed. Rate limits, voice outages and network restrictions are reported, not bypassed.

## Validation and maintenance

```sh
swift test
swift test --filter 'ProtocolTests|PreparationTests|OptionsTests'
EDGE_TTS_LIVE_TESTS=1 swift test --filter PreparationTests
EDGE_SPEAK_PLAYBACK_TESTS=1 swift test --filter PlaybackTests
swift build -c release
```

The full suite includes live network synthesis; the protocol/preparation/options filter is offline. The opt-in playback regression test uses a short MP3 fixture and an actual audio output; it is explicitly skipped by default for headless CI. Positive synthesis tests require success rather than accepting network errors. CI runs deterministic macOS protocol/options tests and the Release build; its iOS job selects an installed simulator and runs protocol tests on an actual iOS destination. A manual workflow run additionally runs the live voice/synthesis suite and reports service/network failures as failures.

The protocol was updated from the edge-tts 7.2.7 baseline to the current GEC v2 handshake (`2-143.0.3650.75`), following the [current upstream implementation](https://github.com/rany2/edge-tts/blob/master/src/edge_tts/drm.py). The upstream browser compatibility version is intentionally used rather than guessing the newest installed browser's version. The existing checkout action was upgraded to `v7.0.1`. No external Swift dependencies were added, and no SDK or system components were installed or changed.

## License

Original project code: [MIT](LICENSE). The adapted GEC v2 digest in `EdgeSignature.swift` is LGPL-3.0; see [third-party notices and redistribution requirements](THIRD_PARTY_NOTICES.md). No upstream Python package is installed or executed.
