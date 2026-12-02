import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The per-attempt behaviour summary sent with a submission (docs/TELEMETRY-DESIGN.md 4.2).
/// Counts only: no handwriting, coordinates or text. The server rejects unknown keys.
struct ClientStats: Codable, Equatable {
    static let currentVersion = 1
    static let countLimit = 1000
    static let writingLimitMs = 6 * 60 * 60 * 1000
    static let strokeLimit = 100_000

    var version = ClientStats.currentVersion
    var pauseCount = 0
    var skipWaitCount = 0
    var tutorialOpenCount = 0
    var backgroundCount = 0
    var writingActiveMs = 0
    var strokeCount = 0
    var strokeRemovedCount = 0

    /// Strokes added or removed between two saves of the same drawing. Undo and the
    /// eraser both lower the count; a split by the pixel eraser counts as an addition.
    mutating func countStrokes(from before: Int, to after: Int) {
        if after > before { strokeCount += after - before }
        else if after < before { strokeRemovedCount += before - after }
    }

    /// What is sent: every value within the server's bounds.
    var bounded: ClientStats {
        func cap(_ value: Int, _ limit: Int) -> Int { min(max(0, value), limit) }
        var value = self
        value.version = Self.currentVersion
        value.pauseCount = cap(pauseCount, Self.countLimit)
        value.skipWaitCount = cap(skipWaitCount, Self.countLimit)
        value.tutorialOpenCount = cap(tutorialOpenCount, Self.countLimit)
        value.backgroundCount = cap(backgroundCount, Self.countLimit)
        value.writingActiveMs = cap(writingActiveMs, Self.writingLimitMs)
        value.strokeCount = cap(strokeCount, Self.strokeLimit)
        value.strokeRemovedCount = cap(strokeRemovedCount, Self.strokeLimit)
        return value
    }
}

/// Accumulates time while a condition holds, from a monotonic clock in seconds.
struct ActiveStopwatch: Equatable {
    private(set) var since: TimeInterval?
    /// Returns the milliseconds that elapsed since the last update while active.
    mutating func update(active: Bool, now: TimeInterval) -> Int {
        var elapsed = 0
        if let since { elapsed = Int((max(0, now - since) * 1000).rounded()) }
        since = active ? now : nil
        return elapsed
    }
}

/// Short fixed labels for Analytics parameters; never messages or user input.
enum TelemetryLabel {
    /// The server's error code, or a category for errors that never reached the server.
    static func errorCode(_ error: Error) -> String {
        if let error = error as? SolfegeError {
            switch error {
            case .server(let status, let envelope, _): return envelope.map { clip($0.error.code) } ?? "HTTP_\(status)"
            case .configuration: return "configuration"
            case .unsupported: return "unsupported"
            case .invalidScore: return "invalid_score"
            case .storage: return "storage"
            case .transport: return "transport"
            }
        }
        if let error = error as? URLError {
            switch error.code {
            case .timedOut: return "timeout"
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return "offline"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "unreachable"
            default: return "network"
            }
        }
        if error is DecodingError { return "decoding" }
        return "other"
    }

    /// The rating rounded down to a whole number, as a string for a user property.
    static func ratingBucket(_ rating: Double) -> String? {
        guard rating.isFinite else { return nil }
        return String(Int(rating.rounded(.down)))
    }

    /// Whole seconds between two instants, never negative.
    static func seconds(from start: Date, to end: Date = Date()) -> Int {
        max(0, Int(end.timeIntervalSince(start).rounded()))
    }

    private static func clip(_ code: String) -> String {
        let allowed = code.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return String(allowed.prefix(40)).isEmpty ? "unknown" : String(allowed.prefix(40))
    }
}

/// A uuid or JSON null; the server requires the key either way.
struct NullableUUID: Codable, Equatable {
    var value: UUID?
    init(_ value: UUID?) { self.value = value }
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = container.decodeNil() ? nil : try container.decode(UUID.self)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value.uuidString.lowercased()) } else { try container.encodeNil() }
    }
}

/// One Memory run question, uploaded to drills/plays/ (docs/TELEMETRY-DESIGN.md 4.3).
/// The server regrades it against the catalog that `catalogSha256` names.
struct MemoryPlayUpload: Codable, Equatable {
    var clientPlayId: UUID
    var game = "memoryRun"
    var source: String
    var startedAt: Date
    var activeMs: Int
    var catalogSha256: String
    var excerptId: String
    var level: String
    var mode: String
    var first: Int
    var bars: Int
    var quarterBpm: Double
    var expected: [Int]
    var givenIndices: [Int]
    var actual: [Int?]
    var outcome: String
    var listenStarts: Int
    var listenCompleted: Int
    var interruptions: Int
    var replayWithCountIn: Int
    var replayDirect: Int
    var priorExposures: Int
    var priorPatternExposures: Int
    var inputPolicy: String
    var retryOf: NullableUUID

    static let outcomes: Set<String> = ["submitted", "abandoned", "technical_error"]

    /// Nil for a record the server would not accept: unfinished, interrupted or without a server catalog.
    init?(_ record: MemoryPlayRecord, source: String) {
        guard Self.outcomes.contains(record.outcome), record.catalogSha256.count == 64,
              record.actual.count == record.expected.count else { return nil }
        clientPlayId = record.id; self.source = source; startedAt = record.startedAt
        activeMs = min(max(0, record.inputMs), 86_400_000)
        catalogSha256 = record.catalogSha256; excerptId = record.excerptId
        level = record.level.rawValue; mode = record.mode; first = record.first; bars = record.bars
        quarterBpm = record.bpm; expected = record.expected; givenIndices = record.givenIndices; actual = record.actual
        outcome = record.outcome; listenStarts = record.listenStarts; listenCompleted = record.listenCompleted
        interruptions = record.interruptions; replayWithCountIn = record.replayWithCountIn ?? 0; replayDirect = record.replayDirect ?? 0
        priorExposures = record.priorExposures; priorPatternExposures = record.priorPatternExposures
        inputPolicy = record.inputPolicy ?? "unknown"; retryOf = NullableUUID(record.retryOf)
    }

    /// The minigame_end outcome: a submitted answer clears only when every graded note is right.
    var telemetryOutcome: String {
        switch outcome {
        case "submitted": return actualAccuracy == 100 ? "clear" : "fail"
        case "technical_error": return "technical_error"
        default: return "quit"
        }
    }

    /// Same rounding as the server: half away from zero over the notes that were not given.
    var actualAccuracy: Int {
        let given = Set(givenIndices)
        let graded = expected.indices.filter { !given.contains($0) }
        guard !graded.isEmpty else { return 0 }
        let correct = graded.filter { actual[$0] == expected[$0] }.count
        return Int((Double(correct) * 100 / Double(graded.count) + 0.5).rounded(.down))
    }
}

/// One Echo Dragon stage run. The questions come from a fixed seed on the device,
/// so the server checks only the shape and consistency of the run.
struct EchoPlayUpload: Codable, Equatable {
    var clientPlayId = UUID()
    var game = "echoDragon"
    var source: String
    var startedAt: Date
    var activeMs: Int
    var stage: Int
    var version = EchoIntervalStage.version
    var distances: [Int]
    var errors: [Int]
    var solved: [Bool]
    var outcome: String

    init(run: EchoIntervalRun, source: String, startedAt: Date, activeMs: Int) {
        self.source = source; self.startedAt = startedAt; self.activeMs = min(max(0, activeMs), 86_400_000)
        stage = run.stage.number; distances = run.questions.map(\.distance); errors = run.errors; solved = run.solved
        outcome = run.failed ? "failed" : run.complete ? "complete" : "quit"
    }

    var telemetryOutcome: String { outcome == "complete" ? "clear" : outcome == "failed" ? "fail" : "quit" }
}

/// Uploads waiting for the server, oldest first. Bounded: plays are evidence, not account data.
struct MinigameOutbox: Codable, Equatable {
    struct Item: Codable, Equatable { var id: UUID; var game: String; var body: Data }
    static let limit = 300
    private(set) var items: [Item] = []

    mutating func append(id: UUID, game: String, body: Data) {
        guard !items.contains(where: { $0.id == id }) else { return }
        items.append(Item(id: id, game: game, body: body))
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
    }
    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    /// Whether a failed upload should be dropped: the server read it and will never accept it,
    /// including 403 TELEMETRY_CONSENT_REQUIRED / TELEMETRY_BEFORE_CONSENT.
    static func isFinal(_ error: Error) -> Bool {
        guard case SolfegeError.server(let status, _, _) = error else { return false }
        return [400, 403, 409, 413, 422].contains(status)
    }
}

struct MinigamePlayReceipt: Codable { var id: UUID; var clientPlayId: UUID; var game: String }
