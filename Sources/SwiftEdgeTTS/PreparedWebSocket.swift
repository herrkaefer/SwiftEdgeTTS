import Foundation

/// A bounded, single-use connection reservation. Never shares a socket between streams.
actor PreparedWebSocket {
    private struct Slot {
        let id: UUID
        let task: Task<URLSessionWebSocketTask, Error>
        let expires: Date
    }
    private var slot: Slot?
    private var expiry: Task<Void, Never>?
    private let lifetime: TimeInterval

    init(lifetime: TimeInterval = 15) { self.lifetime = lifetime }

    func prepare(_ open: @escaping () async throws -> URLSessionWebSocketTask) -> Task<URLSessionWebSocketTask, Error> {
        if let slot, slot.expires > Date() { return slot.task }
        discard()
        let id = UUID()
        let task = Task { try await open() }
        slot = Slot(id: id, task: task, expires: Date().addingTimeInterval(lifetime))
        let lifetime = self.lifetime
        expiry = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000)) }
            catch { return }
            await self?.discard(id: id)
        }
        return task
    }

    func take() -> Task<URLSessionWebSocketTask, Error>? {
        guard let current = slot else { return nil }
        guard current.expires > Date() else { discard(); return nil }
        slot = nil
        expiry?.cancel()
        expiry = nil
        return current.task
    }

    func discard(id: UUID? = nil) {
        guard id == nil || slot?.id == id else { return }
        let old = slot
        slot = nil
        expiry?.cancel()
        expiry = nil
        if let old { Self.close(old.task) }
    }

    private nonisolated static func close(_ task: Task<URLSessionWebSocketTask, Error>) {
        task.cancel()
        Task { if let socket = try? await task.value { socket.cancel(with: .goingAway, reason: nil) } }
    }

    deinit {
        expiry?.cancel()
        if let slot { Self.close(slot.task) }
    }
}
