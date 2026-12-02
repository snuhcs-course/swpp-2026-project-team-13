import XCTest
import Foundation
@testable import SolfegeCore

/// Wire shapes agreed with the server (PR #31, docs/SERVER-FEEDBACK-2026-12-02.md).
@MainActor final class ServerFeedbackContractTests: XCTestCase {
    private let base = URL(string: "https://api.sori.example/api/v1/")!
    private func api(token: String = "test-token") throws -> HTTPExamAPI {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        return try HTTPExamAPI(base: base, token: token, session: URLSession(configuration: config))
    }
    private func json(_ request: URLRequest) throws -> [String: Any] {
        var bytes = request.httpBody ?? Data()
        if bytes.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: 4096); if n <= 0 { break }; bytes.append(contentsOf: buffer.prefix(n)) }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }
    override func tearDown() { StubProtocol.handler = nil }

    func testSignupSendsEveryConsentWithItsVersion() async throws {
        let client = try api(token: "")
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/auth/signup/")
            let body = try self.json(request)
            XCTAssertEqual(body["age_over_14"] as? Bool, true)
            let consents = try XCTUnwrap(body["consents"] as? [String: [String: Any]])
            XCTAssertEqual(consents["terms"]?["version"] as? String, "terms-v1")
            XCTAssertEqual(consents["terms"]?["accepted"] as? Bool, true)
            XCTAssertEqual(consents["telemetry"]?["accepted"] as? Bool, false)
            XCTAssertEqual(Set(consents["telemetry"]?.keys.map { $0 } ?? []), ["version", "accepted"])
            return (201, "application/json", Data(#"{"access_token":"t","token_type":"Bearer","user":{"id":"11111111-1111-4111-8111-111111111111","username":"melody_01","display_name":"멜로디"}}"#.utf8))
        }
        _ = try? await client.signup(username: "melody_01", displayName: "멜로디", password: "abcd1234", ageConfirmed: true, consents: [
            "terms": ConsentChoice(version: "terms-v1", accepted: true),
            "privacy": ConsentChoice(version: "privacy-v2", accepted: true),
            "telemetry": ConsentChoice(version: "analytics-v1", accepted: false)])
    }

    func testConsentRequirementsArePublicAndValidated() async throws {
        let client = try api(token: "")
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/auth/consent-requirements/")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return (200, "application/json", Data(#"{"items":[{"kind":"terms","version":"t1","title":"약관","required":true,"document_url":"https://x.example/t/","description":"d"},{"kind":"privacy","version":"p2","title":"개인정보","required":true,"document_url":"https://x.example/p/","description":"d"},{"kind":"telemetry","version":"a1","title":"분석","required":false,"document_url":"https://x.example/p/","description":"d"}]}"#.utf8))
        }
        let value = try await client.consentRequirements()
        XCTAssertEqual(value.items.map(\.kind), ["terms", "privacy", "telemetry"])
    }

    func testAnalyticsChoiceIsAPartialPut() async throws {
        let client = try api()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/me/consents/")
            XCTAssertEqual(request.httpMethod, "PUT")
            let body = try self.json(request) as? [String: [String: Any]]
            XCTAssertEqual(body?.keys.sorted(), ["telemetry"])
            XCTAssertEqual(body?["telemetry"]?["accepted"] as? Bool, false)
            return (200, "application/json", Data(#"{"items":[],"needs_required_consent":false,"telemetry_enabled":false}"#.utf8))
        }
        let value = try await client.saveConsents(["telemetry": ConsentChoice(version: "a1", accepted: false)])
        XCTAssertFalse(value.telemetryEnabled)
    }

    func testPracticeExitIsABodylessDeleteAnswered204() async throws {
        let client = try api(); let id = UUID()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/attempts/\(id.uuidString.lowercased())/")
            XCTAssertEqual(request.httpMethod, "DELETE"); XCTAssertNil(request.httpBody)
            return (204, nil, Data())
        }
        try await client.abandonPractice(id)
    }

    func testResultViewedNamesTheExactJob() async throws {
        let client = try api(); let id = UUID(), job = UUID()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/attempts/\(id.uuidString.lowercased())/result-viewed/")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(try self.json(request) as? [String: String], ["job_id": job.uuidString.lowercased()])
            return (200, "application/json", Data(#"{"attempt_id":"\#(id.uuidString.lowercased())","job_id":"\#(job.uuidString.lowercased())","viewed_at":"2026-12-07T01:02:03Z"}"#.utf8))
        }
        let receipt = try await client.acknowledgeExamResult(id, jobId: job)
        XCTAssertEqual(receipt.jobId, job)
    }

    func testExamProgressDecodes() async throws {
        let client = try api(); let id = UUID()
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/exam/progress/")
            return (200, "application/json", Data(#"{"active_attempt_id":"\#(id.uuidString.lowercased())","status":"submitted","grading_status":"completed","result_viewed_at":null,"requires_attention":true}"#.utf8))
        }
        let value = try await client.examProgress()
        XCTAssertEqual(value.activeAttemptId, id); XCTAssertTrue(value.requiresAttention); XCTAssertNil(value.resultViewedAt)
    }
}
