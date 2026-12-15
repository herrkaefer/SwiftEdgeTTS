# Changelog

## 1.4.0 — 2026-12-15

SwiftEdgeTTS 1.4.0 adds incremental speech playback and optional connection preparation while preserving the existing file-synthesis APIs.

- Restore online synthesis and live voice discovery using the current Edge read-aloud protocol.
- Add `EdgeTTSService.stream(...)` for ordered MP3 fragments without temporary files.
- Add `prepareConnection()` and `cancelPreparedConnection()`: one single-use connection reservation, expiring after 15 seconds. Preparation sends configuration only. Failed or closed reservations fall back before audio delivery; partially delivered speech is never automatically replayed.
- Add the macOS `edge-speak` command with argument/stdin input, voice and prosody controls, incremental playback, and optional latency metrics.
- Preserve Unicode while splitting long input, propagate cancellation, and validate prosody parameters.
- Correct the iOS CI test scheme and include connection lifecycle regressions in offline CI.

Requirements: Swift 5.9+, macOS 12+ or iOS 15+. The command-line audio player requires macOS.

```swift
.package(url: "https://github.com/herrkaefer/SwiftEdgeTTS.git", from: "1.4.0")
```

Licensing: original project code remains MIT. The included GEC v2 adaptation is LGPL-3.0; see [third-party notices](https://github.com/herrkaefer/SwiftEdgeTTS/blob/v1.4.0/THIRD_PARTY_NOTICES.md) for attribution and redistribution requirements.
