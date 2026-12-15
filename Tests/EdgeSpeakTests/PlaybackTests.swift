#if os(macOS)
import XCTest
@testable import EdgeSpeak

final class PlaybackTests: XCTestCase {
    func testFastFragmentedInputWaitsForRealPlayback() throws {
        guard ProcessInfo.processInfo.environment["EDGE_SPEAK_PLAYBACK_TESTS"] == "1" else {
            throw XCTSkip("Requires an available audio output; set EDGE_SPEAK_PLAYBACK_TESTS=1")
        }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "short", withExtension: "mp3", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        let player = try MP3Player(measure: true)
        let start = MP3Player.now
        // Deliberately split MP3 headers and packets, and supply everything before playback ends.
        for offset in stride(from: 0, to: data.count, by: 17) {
            try player.append(data.subdata(in: offset..<min(offset+17, data.count)))
        }
        try player.finish()
        XCTAssertNotNil(player.firstSignalAt, "The output tap must observe decoded non-silent speech")
        XCTAssertGreaterThan(player.audioSeconds, 0.9)
        XCTAssertGreaterThan(MP3Player.now-start, 0.8, "Returning before audio playback is a failure")
    }
}
#endif
