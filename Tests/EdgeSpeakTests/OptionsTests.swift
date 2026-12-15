import XCTest
@testable import EdgeSpeak

final class OptionsTests: XCTestCase {
    func testDefaultsAndText() throws {
        let options = try Options(["你好", "世界"])
        XCTAssertEqual(options.voice, "zh-CN-XiaoxiaoNeural")
        XCTAssertEqual(options.rate, "+0%")
        XCTAssertEqual(options.text, "你好 世界")
    }
    func testNegativeRateAndLiteralOptions() throws {
        let options = try Options(["--rate=-20%", "--voice", "en-US-JennyNeural", "--", "--hello"])
        XCTAssertEqual(options.rate, "-20%")
        XCTAssertEqual(options.voice, "en-US-JennyNeural")
        XCTAssertEqual(options.text, "--hello")
    }
    func testRejectsInvalidOptions() {
        for args in [["--rate"], ["--rate", "fast"], ["--unknown"], ["--voice"]] {
            XCTAssertThrowsError(try Options(args))
        }
    }
}
