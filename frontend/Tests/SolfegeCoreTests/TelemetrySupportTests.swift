import XCTest
import Foundation
@testable import SolfegeCore

/// docs/TELEMETRY-DESIGN.md 4.2–4.3: what the app sends must match the server's exact schemas.
@MainActor final class TelemetrySupportTests: XCTestCase {
    var examples: URL {
        URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/solfege-api/examples")
    }
    func keys(_ data: Data) throws -> Set<String> { Set(try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any]).keys) }
    func example(_ name: String) throws -> [String:Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:examples.appendingPathComponent(name+".json"))) as? [String:Any])
    }

    func testClientStatsUseTheServerKeysAndStayWithinItsBounds() throws {
        var stats = ClientStats()
        stats.countStrokes(from:0, to:5); stats.countStrokes(from:5, to:3); stats.countStrokes(from:3, to:3)
        XCTAssertEqual(stats.strokeCount, 5); XCTAssertEqual(stats.strokeRemovedCount, 2)
        let server = try XCTUnwrap(example("submit-request-with-client-stats")["client_stats"] as? [String:Any])
        XCTAssertEqual(try keys(ContractJSON.encoder().encode(stats)), Set(server.keys))
        stats.pauseCount = 5000; stats.writingActiveMs = -3; stats.strokeCount = 1_000_000
        let bounded = stats.bounded
        XCTAssertEqual([bounded.pauseCount, bounded.writingActiveMs, bounded.strokeCount], [1000, 0, 100_000])
        // Records saved before this field existed still load.
        let old = #"{"version":1,"pause_count":1,"skip_wait_count":0,"tutorial_open_count":0,"background_count":0,"writing_active_ms":10,"stroke_count":2,"stroke_removed_count":0}"#
        XCTAssertEqual(try ContractJSON.decoder().decode(ClientStats.self, from:Data(old.utf8)).writingActiveMs, 10)
    }

    func testStopwatchCountsOnlyActiveStretches() {
        var watch = ActiveStopwatch()
        XCTAssertEqual(watch.update(active:true, now:10), 0)
        XCTAssertEqual(watch.update(active:true, now:12.5), 2500)
        XCTAssertEqual(watch.update(active:false, now:13), 500)
        XCTAssertEqual(watch.update(active:false, now:100), 0, "time while inactive is not counted")
        XCTAssertEqual(watch.update(active:true, now:101), 0)
        XCTAssertEqual(watch.update(active:false, now:100.5), 0, "a clock that goes back adds nothing")
    }

    func testErrorCodesAreFixedLabelsNeverMessages() {
        let envelope = ErrorEnvelope(error:ErrorDetail(code:"EXAM_PAUSED", message:"지금은 AI 채점을 잠시 멈췄어요.", fields:[], retryAfterMs:nil), requestId:"r")
        XCTAssertEqual(TelemetryLabel.errorCode(SolfegeError.server(409, envelope, retryAfter:nil)), "EXAM_PAUSED")
        XCTAssertEqual(TelemetryLabel.errorCode(SolfegeError.server(502, nil, retryAfter:nil)), "HTTP_502")
        XCTAssertEqual(TelemetryLabel.errorCode(SolfegeError.storage("디스크가 가득 찼어요: /private/var/...")), "storage")
        XCTAssertEqual(TelemetryLabel.errorCode(URLError(.notConnectedToInternet)), "offline")
        XCTAssertEqual(TelemetryLabel.errorCode(CocoaError(.fileNoSuchFile)), "other")
        XCTAssertEqual(TelemetryLabel.ratingBucket(7.9), "7")
        XCTAssertNil(TelemetryLabel.ratingBucket(.nan))
    }

    func memoryRecord(outcome: String, actual: [Int?] = [nil, 62, 64, 66]) -> MemoryPlayRecord {
        var record = MemoryPlayRecord(setId:UUID(), setIndex:0, excerptId:"Hollis-1915_52-02:v1:1:2", sourceId:"Hollis-1915_52-02",
            sourceSha256:"a", catalogSha256:String(repeating:"e", count:64), analysisKey:"k", difficultyVersion:"d", level:.beginner,
            mode:"standard", bars:2, first:1, bpm:80, score:0.7, fingerprint:"f", priorExposures:0, priorPatternExposures:0,
            expected:[60, 62, 64, 65], givenIndices:[0], actual:actual)
        record.outcome = outcome; record.inputPolicy = "guided-first-manual-v3"; record.replayWithCountIn = 1; record.replayDirect = 0
        return record
    }

    func testMemoryRunUploadMatchesTheServerSchemaAndItsGrading() throws {
        XCTAssertNil(MemoryPlayUpload(memoryRecord(outcome:"in_progress"), source:"daily"))
        XCTAssertNil(MemoryPlayUpload(memoryRecord(outcome:"interrupted"), source:"daily"))
        let play = try XCTUnwrap(MemoryPlayUpload(memoryRecord(outcome:"submitted"), source:"daily"))
        let data = try ContractJSON.encoder().encode(play)
        XCTAssertEqual(try keys(data), Set(try example("minigame-play-memory-run").keys))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertTrue(json["retry_of"] is NSNull, "the server requires retry_of even when it is null")
        XCTAssertTrue((json["actual"] as? [Any])?.first is NSNull)
        // Two of three graded notes: 66.7% rounds to 67, as on the server.
        XCTAssertEqual(play.actualAccuracy, 67)
        XCTAssertEqual(play.telemetryOutcome, "fail")
        XCTAssertEqual(MemoryPlayUpload(memoryRecord(outcome:"submitted", actual:[nil, 62, 64, 65]), source:"stairs")?.telemetryOutcome, "clear")
        XCTAssertEqual(MemoryPlayUpload(memoryRecord(outcome:"abandoned"), source:"stairs")?.telemetryOutcome, "quit")
    }

    func testEchoDragonUploadMatchesTheServerSchemaAndOutcome() throws {
        var run = EchoIntervalRun(stage:EchoIntervalStage(3))
        let start = Date()
        var quit = EchoPlayUpload(run:run, source:"stairs", startedAt:start, activeMs:1000)
        XCTAssertEqual([quit.outcome, quit.telemetryOutcome], ["quit", "quit"])
        XCTAssertEqual(try keys(ContractJSON.encoder().encode(quit)), Set(try example("minigame-play-echo-dragon").keys))
        for _ in 0..<EchoIntervalStage.lives { run.grade([run.question.replyStart, run.question.replyStart]) }
        quit = EchoPlayUpload(run:run, source:"stairs", startedAt:start, activeMs:1000)
        XCTAssertEqual([quit.outcome, quit.telemetryOutcome], ["failed", "fail"]); XCTAssertEqual(quit.errors.first, 3)
        var clear = EchoIntervalRun(stage:EchoIntervalStage(3))
        while !clear.complete { clear.grade(clear.question.answer); clear.advance() }
        let play = EchoPlayUpload(run:clear, source:"stairs", startedAt:start, activeMs:1000)
        XCTAssertEqual(play.outcome, "complete"); XCTAssertEqual([play.stage, play.distances.count], [3, 10])
        XCTAssertTrue(play.distances.allSatisfy { $0 != 0 && abs($0) <= 24 })
    }

    func testOutboxDeduplicatesStaysBoundedAndDropsOnlyRejectedPlays() {
        var outbox = MinigameOutbox()
        let id = UUID()
        outbox.append(id:id, game:"echoDragon", body:Data("1".utf8)); outbox.append(id:id, game:"echoDragon", body:Data("2".utf8))
        XCTAssertEqual(outbox.items.map(\.body), [Data("1".utf8)])
        for _ in 0..<MinigameOutbox.limit { outbox.append(id:UUID(), game:"memoryRun", body:Data()) }
        XCTAssertEqual(outbox.items.count, MinigameOutbox.limit)
        XCTAssertFalse(outbox.items.contains { $0.id == id }, "the oldest play goes first")
        XCTAssertTrue(MinigameOutbox.isFinal(SolfegeError.server(400, nil, retryAfter:nil)))
        XCTAssertTrue(MinigameOutbox.isFinal(SolfegeError.server(409, nil, retryAfter:nil)))
        XCTAssertTrue(MinigameOutbox.isFinal(SolfegeError.server(403, nil, retryAfter:nil)), "no analytics consent: never retried")
        XCTAssertFalse(MinigameOutbox.isFinal(SolfegeError.server(503, nil, retryAfter:nil)))
        XCTAssertFalse(MinigameOutbox.isFinal(SolfegeError.server(401, nil, retryAfter:nil)))
        XCTAssertFalse(MinigameOutbox.isFinal(URLError(.timedOut)))
    }

    func testSubmissionCarriesStatsAndFallsBackWithoutThemOnTheSameKey() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = try HTTPExamAPI(base:URL(string:"https://api.sori.example/api/v1/")!, token:"test-token", session:URLSession(configuration:config))
        let queued = try Data(contentsOf:examples.appendingPathComponent("grading-queued.json"))
        let grading = try ContractJSON.decoder().decode(Grading.self, from:queued)
        let rejection = Data(#"{"error":{"code":"VALIDATION_ERROR","message":"x","fields":[],"retry_after_ms":null},"request_id":"r"}"#.utf8)
        var bodies: [[String:Any]] = [], keys: [String?] = []
        StubProtocol.handler = { request in
            var bytes = request.httpBody ?? Data()
            if bytes.isEmpty, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating:0, count:4096)
                while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength:4096); if n <= 0 { break }; bytes.append(contentsOf:buffer.prefix(n)) }
            }
            bodies.append(try XCTUnwrap(JSONSerialization.jsonObject(with:bytes) as? [String:Any]))
            keys.append(request.value(forHTTPHeaderField:"Idempotency-Key"))
            return bodies.count == 1 ? (400, "application/json", rejection) : (202, "application/json", queued)
        }
        defer { StubProtocol.handler = nil }
        var stats = ClientStats(); stats.pauseCount = 2; stats.writingActiveMs = 1234
        let key = UUID()
        let result = try await api.submit(grading.attemptId, answerId:grading.answerId, key:key, clientStats:stats)
        XCTAssertEqual(result.jobId, grading.jobId)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual((bodies[0]["client_stats"] as? [String:Any])?["writing_active_ms"] as? Int, 1234)
        XCTAssertNil(bodies[1]["client_stats"], "a rejected summary never blocks the submission")
        XCTAssertNotNil(keys[0])
        XCTAssertEqual(keys[0], keys[1])
    }
}
