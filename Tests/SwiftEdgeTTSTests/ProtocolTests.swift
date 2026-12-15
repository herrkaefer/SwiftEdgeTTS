import XCTest
@testable import SwiftEdgeTTS

final class ProtocolTests: XCTestCase {
    func testSignatureWindowAndFormat() {
        let token = EdgeSignature.token(timestamp: 1_700_000_100)
        XCTAssertNotNil(token.range(of: "^[0-9A-F]{16}-[0-9A-F]{64}$", options: .regularExpression))
        XCTAssertEqual(token, EdgeSignature.token(timestamp: 1_700_000_399))
        XCTAssertNotEqual(token, EdgeSignature.token(timestamp: 1_700_000_400))
    }
    func testBinaryAudioDoesNotStripCRLF() {
        let header = Data("Path:audio\r\nContent-Type:audio/mpeg\r\n".utf8)
        let audio = Data([13,10,255,243,0,1])
        let packet = Data([UInt8(header.count >> 8), UInt8(header.count & 255)]) + header + audio
        XCTAssertEqual(EdgeTTSService().extractAudioChunk(from: packet), audio)
        XCTAssertNil(EdgeTTSService().extractAudioChunk(from: Data([0,200,1])))
    }
    func testTextChunkingPreservesUnicodeAndEntities() throws {
        let text = String(repeating: "中文 & <👨‍👩‍👧‍👦> e\u{301}\n", count: 1000)
        let chunks = try EdgeTTSService.textChunks(text)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertEqual(chunks.joined(), text)
        for chunk in chunks {
            let escaped = chunk.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            XCTAssertLessThanOrEqual(escaped.utf8.count, 4096)
        }
        XCTAssertThrowsError(try EdgeTTSService.textChunks("bad\u{0}text"))
    }
    func testVoiceCatalogDecodingAndGrouping() throws {
        let json = #"[{"ShortName":"zh-CN-XiaoxiaoNeural","Gender":"Female","Locale":"zh-CN","VoiceTag":{"ContentCategories":["General"],"VoicePersonalities":["Warm"]}}]"#
        let groups = try EdgeTTSService.voiceGroups(from: Data(json.utf8))
        XCTAssertEqual(groups["zh"]?.first?.shortName, "zh-CN-XiaoxiaoNeural")
        XCTAssertEqual(groups["zh-cn"]?.first?.voicePersonalities, "Warm")
        XCTAssertNil(groups["en"])
        XCTAssertThrowsError(try EdgeTTSService.voiceGroups(from: Data("[]".utf8)))
        XCTAssertThrowsError(try EdgeTTSService.voiceGroups(from: Data("bad".utf8)))
    }
    func testStreamValidationAndCancellation() async {
        do {
            try await EdgeTTSService().stream(text: "test", voice: "invalid-voice", onAudio: { _ in XCTFail("No audio expected") })
            XCTFail("Expected invalidVoice")
        } catch EdgeTTSError.invalidVoice {} catch { XCTFail("Unexpected error: \(error)") }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await EdgeTTSService().stream(text: "test", voice: "en-US-JennyNeural", onAudio: { _ in XCTFail("No audio expected") })
        }
        task.cancel()
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
    }
}
