# Single-use connection preparation — 2026-12-15

Added optional `EdgeTTSService.prepareConnection()` and `cancelPreparedConnection()` APIs. Preparation sends configuration only, retains one single-use socket for up to 15 seconds, and allows a stream to consume an in-progress reservation. Expiry and explicit discard close unused sockets. A closed or failed preparation falls back to a fresh connection only before delivering audio. Existing callers retain the cold synthesis path and public protocol compatibility.

Validation:

- `EDGE_TTS_LIVE_TESTS=1 swift test`: all 41 library cases and 3 CLI option cases passed; the opt-in CLI audio case skipped in that run.
- `EDGE_SPEAK_PLAYBACK_TESTS=1 swift test --filter PlaybackTests`: the actual CLI output test passed separately.
- `swift build -c release`: passed.
- Library compile for arm64 iOS 15 using the installed iPhoneOS SDK: passed.
- Added lifecycle tests for sharing, single consumption, expiry, explicit discard, and expiry detachment after consumption; live tests cover prepared then fresh synthesis, closed-socket fallback, cancellation, and no replay after consumer failure.

The sibling Whoosh consumer now prepares its output queue and this connection while input is open. In a 10-round alternating local benchmark, its online first non-silent output median was 614.7 ms with the saved original player and cold connection, versus 313.9 ms with both resources prepared. First MP3 bytes medians were 303.0 ms and 77.0 ms. These local samples exclude preparation time and acoustic hardware delay, and do not promise general service latency. The complete methodology, raw data and app regression record are in the sibling Whoosh reports/LATENCY-OPTIMIZATION-2026-12-15.md.

No server protocol, audio format, text splitting, voice catalogue, existing CLI behavior, or dependencies were changed.
