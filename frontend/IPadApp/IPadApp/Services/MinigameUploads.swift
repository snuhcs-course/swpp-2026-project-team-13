import Foundation

/// Sends Memory run and Echo Dragon plays to drills/plays/ (docs/TELEMETRY-DESIGN.md 4.3).
/// Plays wait in a small per-account outbox beside the game records and go out in order;
/// a play the server rejects for good is dropped, any other failure waits for the next flush.
/// These plays are analytics data: nothing is queued or sent unless the account accepted analytics
/// (`Telemetry.allowed`), and declining it drops what is still waiting. The demo connection uploads nothing.
@MainActor final class MinigameUploads {
    static let shared = MinigameUploads()
    static let fileName = "minigame-outbox-v1.json"
    private var flushing: Set<String> = []

    func enqueue<T: Encodable>(_ play: T, id: UUID, game: String, connection: RhythmConnection?) {
        guard Telemetry.allowed, let connection, !connection.demo, let body = try? ContractJSON.encoder().encode(play) else { return }
        do {
            var outbox = try load(connection)
            outbox.append(id: id, game: game, body: body)
            try save(outbox, connection)
        } catch { return }
        flush(connection)
    }

    func flush(_ connection: RhythmConnection) {
        let scope = connection.scope
        guard Telemetry.allowed, !connection.demo, !flushing.contains(scope) else { return }
        flushing.insert(scope)
        Task {
            defer { flushing.remove(scope) }
            guard let pending = try? load(connection) else { return }
            for item in pending.items {
                guard Telemetry.allowed else { return }
                do { try await connection.api.saveMinigamePlay(item.body, key: item.id) }
                catch where MinigameOutbox.isFinal(error) { }
                catch { return }
                // Reload: a play may have been added while this one was sending.
                guard var outbox = try? load(connection) else { return }
                outbox.remove(item.id)
                try? save(outbox, connection)
            }
        }
    }

    /// The account declined analytics: plays still waiting are never sent.
    func discard(_ connection: RhythmConnection) {
        if let file = try? url(connection) { try? FileManager.default.removeItem(at: file) }
    }

    private func url(_ connection: RhythmConnection) throws -> URL {
        try LocalStore(scope: connection.scope).root.appendingPathComponent(Self.fileName)
    }
    private func load(_ connection: RhythmConnection) throws -> MinigameOutbox {
        let file = try url(connection)
        guard FileManager.default.fileExists(atPath: file.path) else { return MinigameOutbox() }
        return try JSONDecoder().decode(MinigameOutbox.self, from: Data(contentsOf: file))
    }
    private func save(_ outbox: MinigameOutbox, _ connection: RhythmConnection) throws {
        try JSONEncoder().encode(outbox).write(to: url(connection), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
