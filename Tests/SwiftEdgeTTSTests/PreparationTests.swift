import Foundation
import XCTest
@testable import SwiftEdgeTTS

final class PreparationTests: XCTestCase {
    private func socket() -> URLSessionWebSocketTask {
        URLSession.shared.webSocketTask(with: URL(string: "wss://example.invalid")!)
    }

    func testPreparationIsSharedAndTakenExactlyOnce() async throws {
        let pool = PreparedWebSocket()
        let socket = socket()
        let first = await pool.prepare { socket }
        _ = try await first.value
        let second = await pool.prepare { XCTFail("Must share the pending preparation"); return socket }
        let shared = try await second.value
        XCTAssertTrue(shared === socket)
        let taken = await pool.take()
        let result = try await taken?.value
        XCTAssertTrue(result === socket)
        let missing = await pool.take()
        XCTAssertNil(missing)
        socket.cancel(with: .goingAway, reason: nil)
    }

    func testDiscardClosesUnusedSocketAndAllowsNewPreparation() async throws {
        let pool = PreparedWebSocket()
        let old = socket()
        _ = try await pool.prepare { old }.value
        await pool.discard()
        let fresh = socket()
        _ = try await pool.prepare { fresh }.value
        let pending = await pool.take()
        let result = try await pending?.value
        XCTAssertTrue(result === fresh)
        // Cancellation cleanup runs asynchronously after obtaining a completed task's value.
        for _ in 0..<100 where old.state != .canceling && old.state != .completed {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(old.state == .canceling || old.state == .completed)
        fresh.cancel(with: .goingAway, reason: nil)
    }

    func testExpiredPreparationIsNotConsumed() async throws {
        let pool = PreparedWebSocket(lifetime: 0.02)
        let socket = socket()
        _ = try await pool.prepare { socket }.value
        try await Task.sleep(nanoseconds: 80_000_000)
        let pending = await pool.take()
        XCTAssertNil(pending)
    }

    func testConsumedSocketIsNotClosedByOldExpiry() async throws {
        let pool = PreparedWebSocket(lifetime: 0.02)
        let socket = socket()
        _ = try await pool.prepare { socket }.value
        let pending = await pool.take()
        _ = try await pending?.value
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(socket.state, .suspended)
        socket.cancel(with: .goingAway, reason: nil)
    }

    func testLivePreparedThenFreshStreamAndExplicitDiscard() async throws {
        guard ProcessInfo.processInfo.environment["EDGE_TTS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Opt-in live connection tests")
        }
        let service = EdgeTTSService()
        try await service.prepareConnection()
        for _ in 0..<2 {
            var bytes = 0
            try await service.stream(text: "连接测试。", voice: "zh-CN-XiaoxiaoNeural") { bytes += $0.count }
            XCTAssertGreaterThan(bytes, 0)
        }
        try await service.prepareConnection()
        await service.cancelPreparedConnection()
        var bytes = 0
        try await service.stream(text: "Fresh connection.", voice: "en-US-JennyNeural") { bytes += $0.count }
        XCTAssertGreaterThan(bytes, 0)
    }

    func testLiveClosedPreparedSocketFallsBackBeforeAudio() async throws {
        guard ProcessInfo.processInfo.environment["EDGE_TTS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Opt-in live connection tests")
        }
        let pool = PreparedWebSocket()
        let closed = socket()
        closed.cancel(with: .goingAway, reason: nil)
        _ = try await pool.prepare { closed }.value
        let service = EdgeTTSService(session: .shared, preparedConnection: pool)
        var bytes = 0
        try await service.stream(text: "Recover a closed connection.", voice: "en-US-JennyNeural") { bytes += $0.count }
        XCTAssertGreaterThan(bytes, 0)
    }

    func testLiveCancellationAfterPreparationDoesNotDeliverAudio() async throws {
        guard ProcessInfo.processInfo.environment["EDGE_TTS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Opt-in live connection tests")
        }
        let service = EdgeTTSService()
        try await service.prepareConnection()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await service.stream(text: "Cancelled.", voice: "en-US-JennyNeural") { _ in
                XCTFail("Cancelled speech must not be delivered")
            }
        }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        await service.cancelPreparedConnection()
    }

    func testLivePreparedConsumerFailureIsNotReplayed() async throws {
        guard ProcessInfo.processInfo.environment["EDGE_TTS_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Opt-in live connection tests")
        }
        enum Failure: Error { case consumer }
        let service = EdgeTTSService()
        try await service.prepareConnection()
        var calls = 0
        do {
            try await service.stream(text: "Do not replay partial speech.", voice: "en-US-JennyNeural") { _ in
                calls += 1
                throw Failure.consumer
            }
            XCTFail("Consumer failure must escape")
        } catch {}
        XCTAssertEqual(calls, 1)
    }
}
