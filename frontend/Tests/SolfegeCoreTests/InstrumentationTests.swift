import XCTest
import Foundation
@testable import SolfegeCore

@MainActor final class InstrumentationTests: XCTestCase {
    func testMetricURLDropsQueryAndCredentialsAndMasksIdentifiers() {
        let raw = URL(string: "https://user:pw@team13.example/api/v1/attempts/33333333-3333-4333-8333-333333333333/answers/44444444-4444-4444-8444-444444444444/image/?username=student01#x")!
        XCTAssertEqual(HTTPInstrumentation.metricURL(raw)?.absoluteString,
                       "https://team13.example/api/v1/attempts/:id/answers/:id/image/")
        let asset = URL(string: "https://team13.example/api/v1/content/assets/215c1afd72d3766c43d2676f0be9e41595dd7b2c36cd35280c953c303317e1c0/")!
        XCTAssertEqual(HTTPInstrumentation.metricURL(asset)?.absoluteString, "https://team13.example/api/v1/content/assets/:id/")
        // Readable words, short numbers and versioned names stay.
        let plain = URL(string: "http://localhost:8000/api/v1/auth/username-check/?username=abc")!
        XCTAssertEqual(HTTPInstrumentation.metricURL(plain)?.absoluteString, "http://localhost:8000/api/v1/auth/username-check/")
        XCTAssertEqual(HTTPInstrumentation.metricURL(URL(string: "https://h.example/assets/sheets/staff-8bars-v1.png")!)?.absoluteString,
                       "https://h.example/assets/sheets/staff-8bars-v1.png")
        XCTAssertNil(HTTPInstrumentation.metricURL(URL(string: "file:///tmp/x")!))
    }

    func testExecuteReportsEachAttemptWithStatusAndSize() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = try HTTPExamAPI(base: URL(string: "https://api.sori.example/api/v1/")!, token: "t", session: URLSession(configuration: config))
        var reports: [(String, Int?, Int)] = []
        HTTPInstrumentation.begin = { request in { status, bytes in reports.append((request.url!.path, status, bytes)) } }
        defer { HTTPInstrumentation.begin = nil; StubProtocol.handler = nil }

        StubProtocol.handler = { _ in (200, "application/json", Data(#"{"ok":true}"#.utf8)) }
        _ = try await api.execute(try api.request(api.endpoint("me/")), limit: 1024)
        StubProtocol.handler = { _ in (404, "application/json", Data(#"{"error":{"code":"RESOURCE_NOT_FOUND","message":"x","fields":[]},"request_id":"r"}"#.utf8)) }
        do { _ = try await api.execute(try api.request(api.endpoint("missing/")), limit: 1024); XCTFail("expected 404") } catch { }

        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports[0].1, 200); XCTAssertEqual(reports[0].2, 11)
        XCTAssertEqual(reports[1].1, 404)
    }

    func testHangTrackerReportsOnlyForegroundStallsAtThreshold() {
        var tracker = HangTracker(threshold: 2)
        XCTAssertNil(tracker.ping(at: 0), "inactive until the app is in the foreground")
        tracker.setActive(true)
        let first = tracker.ping(at: 10)!
        XCTAssertNil(tracker.ping(at: 10.5), "one ping waits at a time")
        XCTAssertNil(tracker.answered(first, at: 10.4), "a quick main thread is no hang")
        let second = tracker.ping(at: 11)!
        XCTAssertEqual(tracker.answered(second, at: 14.5)!, 3.5, accuracy: 0.0001)
        XCTAssertNil(tracker.answered(second, at: 15), "a ping is answered once")
    }

    func testHangTrackerIgnoresTimeSpentInBackground() {
        var tracker = HangTracker(threshold: 2)
        tracker.setActive(true)
        let token = tracker.ping(at: 100)!
        tracker.setActive(false)
        tracker.setActive(true)
        XCTAssertNil(tracker.answered(token, at: 400), "the stale ping ran after a suspension")
        let fresh = tracker.ping(at: 400)!
        XCTAssertNil(tracker.answered(fresh, at: 400.1))
    }
}
