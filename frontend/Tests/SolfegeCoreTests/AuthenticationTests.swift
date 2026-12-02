import XCTest
import Foundation
@testable import SolfegeCore

final class DelayedAuthProtocol: URLProtocol {
    static var started: ((DelayedAuthProtocol) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started?(self) }
    override func stopLoading() { }
    func complete(status: Int, body: Data = Data(), mime: String? = nil) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: mime.map { ["Content-Type": $0] } ?? [:])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body); client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor final class AuthenticationTests: XCTestCase {
    let base = URL(string: "https://api.sori.example/api/v1/")!
    let user = UserProfile(id: UUID(), displayName: "학습자")
    func testProfileUsernameIsOptionalForOlderServers() throws {
        let id = "11111111-1111-4111-8111-111111111111"
        let current = #"{"id":"\#(id)","username":"student01","display_name":"학습자"}"#
        let older = #"{"id":"\#(id)","display_name":"학습자","learning_goal":"other"}"#
        XCTAssertEqual(try ContractJSON.decoder().decode(UserProfile.self, from: Data(current.utf8)).username, "student01")
        XCTAssertNil(try ContractJSON.decoder().decode(UserProfile.self, from: Data(older.utf8)).username)
    }

    func client(delayed: Bool = false, token: String = "") throws -> HTTPExamAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = delayed ? [DelayedAuthProtocol.self] : [StubProtocol.self]
        return try HTTPExamAPI(base: base, token: token, session: URLSession(configuration: config))
    }
    func errorData(_ code: String, retry: Int? = nil) throws -> Data {
        try ContractJSON.encoder().encode(ErrorEnvelope(error: ErrorDetail(code: code, message: "오류", fields: [], retryAfterMs: retry), requestId: "request"))
    }
    func testLoginSendsExactCredentialsWithoutBearerOrIdempotencyKey() async throws {
        let response = LoginResponse(accessToken: "opaque-token", tokenType: "Bearer", user: user)
        let data = try ContractJSON.encoder().encode(response)
        let api = try client(token: "stale-token")
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/auth/login")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body: Data
            if let bytes = request.httpBody { body = bytes }
            else {
                let stream = try XCTUnwrap(request.httpBodyStream); stream.open(); defer { stream.close() }
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = stream.read(&bytes, maxLength: bytes.count); body = Data(bytes.prefix(max(0, count)))
            }
            let fields = try JSONSerialization.jsonObject(with: body) as? [String: String]
            XCTAssertEqual(fields, ["username": " Student01 ", "password": " password \n"])
            return (200, "application/json", data)
        }
        defer { StubProtocol.handler = nil }
        let actual = try await api.login(username: " Student01 ", password: " password \n")
        XCTAssertEqual(actual.accessToken, "opaque-token"); XCTAssertEqual(actual.user, user)
    }
    func testLoginNeverAutomaticallyRetriesRateLimitServerOrNetworkFailures() async throws {
        for status in [429, 503, 401, 0] {
            let api = try client()
            var calls = 0
            let data = try errorData(status == 429 ? "RATE_LIMITED" : "INVALID_CREDENTIALS", retry: status == 429 ? 9000 : nil)
            StubProtocol.handler = { _ in
                calls += 1
                if status == 0 { throw URLError(.timedOut) }
                return (status, "application/json", data)
            }
            do { _ = try await api.login(username: "u", password: "p"); XCTFail("Expected failure") }
            catch { XCTAssertEqual(calls, 1) }
        }
        StubProtocol.handler = nil
    }
    func requestBody(_ request: URLRequest) throws -> Data {
        if let bytes = request.httpBody { return bytes }
        let stream = try XCTUnwrap(request.httpBodyStream); stream.open(); defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = stream.read(&bytes, maxLength: bytes.count)
        return Data(bytes.prefix(max(0, count)))
    }
    func testSignupSendsExactFieldsWithoutBearerIdempotencyKeyOrConfirmation() async throws {
        let response = LoginResponse(accessToken: "opaque-token", tokenType: "Bearer", user: user)
        let data = try ContractJSON.encoder().encode(response)
        let api = try client(token: "stale-token")
        StubProtocol.handler = { [self] request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/auth/signup/")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let fields = try JSONSerialization.jsonObject(with: requestBody(request)) as? [String: Any]
            XCTAssertEqual(fields?["username"] as? String,"student01")
            XCTAssertEqual(fields?["display_name"] as? String," 청음 ")
            XCTAssertEqual(fields?["password"] as? String," password \n")
            XCTAssertEqual(fields?["age_over_14"] as? Bool,true)
            return (201, "application/json", data)
        }
        defer { StubProtocol.handler = nil }
        let actual = try await api.signup(username: "student01", displayName: " 청음 ", password: " password \n",ageConfirmed:true)
        XCTAssertEqual(actual.accessToken, "opaque-token"); XCTAssertEqual(actual.user, user)
    }
    func testSignupNeverAutomaticallyRetriesAnyFailure() async throws {
        for (status, code) in [(429, "RATE_LIMITED"), (503, "UNAVAILABLE"), (500, "INTERNAL"), (409, "USERNAME_TAKEN"), (403, "SIGNUP_DISABLED"), (400, "VALIDATION_ERROR"), (0, "")] {
            let api = try client()
            var calls = 0
            let data = try errorData(code, retry: status == 429 ? 9000 : nil)
            StubProtocol.handler = { _ in
                calls += 1
                if status == 0 { throw URLError(.networkConnectionLost) }
                return (status, "application/json", data)
            }
            do { _ = try await api.signup(username: "user", displayName: "n", password: "p"); XCTFail("Expected failure") }
            catch { XCTAssertEqual(calls, 1, "status \(status)") }
        }
        StubProtocol.handler = nil
    }
    func testSignupRejectsAnUnusableTokenResponse() async throws {
        for (type, token) in [("Basic", "token"), ("Bearer", ""), ("Bearer", "bad\ntoken")] {
            let api = try client()
            let data = try ContractJSON.encoder().encode(LoginResponse(accessToken: token, tokenType: type, user: user))
            StubProtocol.handler = { _ in (201, "application/json", data) }
            do { _ = try await api.signup(username: "user", displayName: "n", password: "p"); XCTFail("Expected rejection") }
            catch { XCTAssertTrue(error is SolfegeError) }
        }
        StubProtocol.handler = nil
    }
    func testSignupErrorsKeepFieldCodesEvenWhenAFieldRepeats() async throws {
        let api = try client()
        let codes = ["password_too_short", "password_missing_letter_or_digit"]
        let data = try ContractJSON.encoder().encode(ErrorEnvelope(error: ErrorDetail(code: "VALIDATION_ERROR", message: "확인", fields: codes.map { FieldError(field: "password", code: $0, message: $0) }, retryAfterMs: nil), requestId: "request"))
        StubProtocol.handler = { _ in (400, "application/json", data) }
        defer { StubProtocol.handler = nil }
        do { _ = try await api.signup(username: "user", displayName: "n", password: "1234"); XCTFail("Expected failure") }
        catch SolfegeError.server(400, let envelope, _) { XCTAssertEqual(envelope?.error.fields.map(\.code), codes) }
    }
    func testSignupAvailabilityIsPublicAndIgnoresUnknownFields() async throws {
        let api = try client(token: "stale-token")
        for enabled in [true, false] {
            StubProtocol.handler = { request in
                XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/auth/signup-availability/")
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.httpBody)
                return (200, "application/json", Data("{\"signup_enabled\": \(enabled), \"future\": 1}".utf8))
            }
            let value = try await api.signupAvailability()
            XCTAssertEqual(value.signupEnabled, enabled)
        }
        StubProtocol.handler = nil
    }
    func testUsernameCheckIsPublicKeepsTheUsernameOutOfTheURLAndIgnoresUnknownFields() async throws {
        let api = try client(token: "stale-token")
        for available in [true, false] {
            StubProtocol.handler = { [self] request in
                XCTAssertEqual(request.url?.absoluteString, "https://api.sori.example/api/v1/auth/username-check/")
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
                XCTAssertEqual(request.timeoutInterval, 3)
                XCTAssertEqual(try JSONSerialization.jsonObject(with: requestBody(request)) as? [String: String], ["username": "student01"])
                return (200, "application/json", Data("{\"available\": \(available), \"future\": 1}".utf8))
            }
            let value = try await api.usernameCheck("student01")
            XCTAssertEqual(value.available, available)
        }
        StubProtocol.handler = nil
    }
    func testUsernameCheckNeverAutomaticallyRetries() async throws {
        for (status, code) in [(429, "RATE_LIMITED"), (503, "UNAVAILABLE"), (404, "RESOURCE_NOT_FOUND"), (403, "SIGNUP_DISABLED"), (0, "")] {
            let api = try client()
            var calls = 0
            let data = try errorData(code, retry: status == 429 ? 9000 : nil)
            StubProtocol.handler = { _ in
                calls += 1
                if status == 0 { throw URLError(.timedOut) }
                return (status, "application/json", data)
            }
            do { _ = try await api.usernameCheck("student01"); XCTFail("Expected failure") }
            catch { XCTAssertEqual(calls, 1, "status \(status)") }
        }
        StubProtocol.handler = nil
    }
    func testOnlyATakenUsernameOrAnUnfinishedCheckHoldsTheNextFieldBack() {
        func reachable(_ status: UsernameStatus?, username: String = "student01", name: String = "", password: String = "") -> Int {
            SignupRules.reachableFields(username: username, status: status, displayName: name, password: password)
        }
        XCTAssertEqual(reachable(nil), 0)
        XCTAssertEqual(reachable(.taken), 0)
        XCTAssertEqual(reachable(.taken, name: "청음", password: "quiet-lantern-48"), 0)
        XCTAssertEqual(reachable(.available), 1)
        XCTAssertEqual(reachable(.unknown), 1)
        XCTAssertEqual(reachable(.available, username: "abc"), 0)
        XCTAssertEqual(reachable(.unknown, name: "청음"), 2)
        XCTAssertEqual(reachable(.available, name: "청음", password: "quiet-lantern-48"), 3)
    }
    func testGenerationRejectsLateSignupResponse() async throws {
        let state = AuthenticationState(), old = state.begin(base: base)
        let api = try client(delayed: true)
        api.isCurrent = { state.matches(old) }
        let started = expectation(description: "signup")
        var pending: DelayedAuthProtocol?
        DelayedAuthProtocol.started = { pending = $0; started.fulfill() }
        defer { DelayedAuthProtocol.started = nil }
        let request = Task { @MainActor in
            do { _ = try await api.signup(username: "user", displayName: "n", password: "p"); XCTFail("Stale signup was accepted") }
            catch is CancellationError { } catch { XCTFail("Unexpected error: \(error)") }
        }
        await fulfillment(of: [started], timeout: 5)
        let fresh = state.begin(base: base)
        try XCTUnwrap(pending).complete(status: 201, body: try ContractJSON.encoder().encode(LoginResponse(accessToken: "late", tokenType: "Bearer", user: user)), mime: "application/json")
        await request.value
        XCTAssertFalse(state.accept("late", for: old))
        XCTAssertTrue(state.matches(fresh)); XCTAssertNil(state.token)
    }
    func testUsernameRuleMatchesTheWholeString() {
        for valid in ["abcd", "student01", "a_b_", "a2345678901234567890".prefix(20).description] { XCTAssertTrue(SignupRules.usernameIsValid(valid), valid) }
        for invalid in ["", "abc", "Ab", "1abc", "_abc", "Student01", "student01\n", "student01 ", " student", "stu-dent", "학생학생", "a23456789012345678901", "abcd\u{301}"] {
            XCTAssertFalse(SignupRules.usernameIsValid(invalid), invalid)
        }
    }
    func testDisplayNameRuleCountsScalarsAndRejectsContractCharacters() {
        for valid in ["가", "청음 연습생", String(repeating: "🎵", count: 20), "👩\u{200D}🎓", "e\u{301}"] { XCTAssertTrue(SignupRules.displayNameIsValid(valid), valid) }
        // Twenty-one scalars can render as fewer than twenty-one characters.
        XCTAssertFalse(SignupRules.displayNameIsValid(String(repeating: "e\u{301}", count: 11)))
        XCTAssertTrue(String(repeating: "e\u{301}", count: 11).count <= 20)
        for invalid in ["", " 이름", "이름 ", "\u{3000}이름", "이름\u{00A0}", " ", "이\n름", "이\u{0}름", "이\u{85}름", "이\u{2028}름", "이\u{2029}름", String(repeating: "가", count: 21)] {
            XCTAssertFalse(SignupRules.displayNameIsValid(invalid), invalid)
        }
        for scalar in [0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069] {
            XCTAssertFalse(SignupRules.displayNameIsValid("이" + String(UnicodeScalar(scalar)!) + "름"), String(scalar, radix: 16))
        }
    }
    func testPasswordLengthCountsScalars() {
        XCTAssertFalse(SignupRules.passwordLengthIsValid(""))
        XCTAssertTrue(SignupRules.passwordLengthIsValid(String(repeating: "x", count: 1024)))
        XCTAssertFalse(SignupRules.passwordLengthIsValid(String(repeating: "x", count: 1025)))
    }
    func testPasswordPolicyGuidanceMatchesTheRulesTheServerSpellsOut() {
        XCTAssertTrue(SignupRules.passwordMeetsPolicy("quiet-lantern-48"))
        XCTAssertTrue(SignupRules.passwordMeetsPolicy("abcd1234"))
        XCTAssertFalse(SignupRules.passwordMeetsPolicy("abc1234"), "too short")
        XCTAssertTrue(SignupRules.passwordMeetsPolicy("password1"), "common passwords are allowed")
        XCTAssertFalse(SignupRules.passwordMeetsPolicy("12345678"), "no letter")
        XCTAssertFalse(SignupRules.passwordMeetsPolicy("onlyletters"), "no digit")
        XCTAssertFalse(SignupRules.passwordMeetsPolicy("한글비밀번호입니다"), "no ASCII letter or digit")
        XCTAssertFalse(SignupRules.passwordMeetsPolicy("abcd١٢٣٤"), "digits in another script do not count")
        XCTAssertFalse(SignupRules.passwordMeetsPolicy(String(repeating: "x", count: 1025)))
    }
    func testPasswordIssueNamesOneRuleWithLengthFirst() {
        let cases: [(String, SignupRules.PasswordIssue)] = [
            ("", .empty), ("a", .tooShort), ("abc1234", .tooShort), ("1234", .tooShort),
            ("abcdefgh", .missingLetterOrDigit), ("12345678", .missingLetterOrDigit),
            ("abcd1234", .none), ("quiet-lantern-48", .none), (String(repeating: "x", count: 1025), .tooLong),
        ]
        for (value, issue) in cases { XCTAssertEqual(SignupRules.passwordIssue(value), issue, value) }
    }

    func testConfirmationIsCheckedOnEveryKeystroke() {
        XCTAssertEqual(SignupRules.confirmation("", of: "lantern-48"), .pending)
        XCTAssertEqual(SignupRules.confirmation("lan", of: "lantern-48"), .differs)
        XCTAssertEqual(SignupRules.confirmation("lantern-48", of: "lantern-48"), .matches)
        XCTAssertEqual(SignupRules.confirmation("lax", of: "lantern-48"), .differs)
        XCTAssertEqual(SignupRules.confirmation("lantern-489", of: "lantern-48"), .differs)
    }
    func testUsernameIssueExplainsEachRejectedShape() {
        let cases: [(String, SignupRules.UsernameIssue)] = [
            ("", .empty), ("a", .tooShort), ("abc", .tooShort), ("abcd", .none), ("melody_01", .none),
            ("Melody", .mustStartWithLowercase), ("1abc", .mustStartWithLowercase), ("_abc", .mustStartWithLowercase), ("가나다라", .mustStartWithLowercase),
            ("abC", .invalidCharacter), ("ab-cd", .invalidCharacter), ("ab cd", .invalidCharacter), ("abcd\n", .invalidCharacter),
            (String(repeating: "a", count: 20), .none), (String(repeating: "a", count: 21), .tooLong),
        ]
        for (value, issue) in cases { XCTAssertEqual(SignupRules.usernameIssue(value), issue, value) }
        // The two checks must agree, or a "valid" hint could sit beside a closed form.
        for (value, issue) in cases { XCTAssertEqual(SignupRules.usernameIsValid(value), issue == .none, value) }
    }
    // Servers before contract v0.15.0 still send learning_goal; the app ignores it.
    func testProfileFromAnOlderServerWithALearningGoalStillDecodes() throws {
        for goal in ["null", "\"other\""] {
            let body = "{\"id\":\"11111111-1111-4111-8111-111111111111\",\"display_name\":\"x\",\"learning_goal\":\(goal)}"
            XCTAssertEqual(try ContractJSON.decoder().decode(UserProfile.self, from: Data(body.utf8)).displayName, "x", body)
        }
    }
    func testLogoutAccepts204WithoutBodyOrContentType() async throws {
        let api = try client(token: "token")
        StubProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/v1/auth/logout")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            return (204, nil, Data())
        }
        defer { StubProtocol.handler = nil }
        try await api.logout()
    }
    func testLogoutRejectsUnexpectedSuccessStatus() async throws {
        let api = try client(token: "token")
        StubProtocol.handler = { _ in (200, "application/json", Data("{}".utf8)) }
        defer { StubProtocol.handler = nil }
        do { try await api.logout(); XCTFail("Revocation requires 204") }
        catch { XCTAssertTrue(error is SolfegeError) }
    }
    func testAccountDeletionSendsNoBodyAndAccepts204WithoutContentType() async throws {
        let api = try client(token: "token")
        var calls = 0
        StubProtocol.handler = { request in
            calls += 1
            XCTAssertEqual(request.url?.path, "/api/v1/me")
            XCTAssertEqual(request.httpMethod, "DELETE")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.value(forHTTPHeaderField: "Content-Type"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
            return (204, nil, Data())
        }
        defer { StubProtocol.handler = nil }
        try await api.deleteAccount()
        XCTAssertEqual(calls, 1)
    }
    func testAccountDeletionRejectsUnexpectedSuccessStatus() async throws {
        let api = try client(token: "token")
        StubProtocol.handler = { _ in (200, "application/json", Data("{}".utf8)) }
        defer { StubProtocol.handler = nil }
        do { try await api.deleteAccount(); XCTFail("Deletion requires 204") }
        catch { XCTAssertTrue(error is SolfegeError) }
    }
    func testAccountDeletionIsNeverRetriedAutomatically() async throws {
        for (status, retry) in [(500, nil), (503, "1"), (429, "1")] as [(Int, String?)] {
            let api = try client(token: "token")
            var calls = 0
            StubProtocol.handler = { _ in calls += 1; return (status, "application/json", Data("{}".utf8)) }
            defer { StubProtocol.handler = nil }
            do { try await api.deleteAccount(); XCTFail("Expected \(status)") } catch { XCTAssertTrue(error is SolfegeError) }
            XCTAssertEqual(calls, 1, "\(status) retry=\(retry ?? "")")
        }
    }
    func testCurrent401InvalidatesOnlyTheMatchingToken() async throws {
        let state = AuthenticationState(), ticket = state.begin(base: base)
        state.accept("current", for: ticket)
        let api = try client(token: "current")
        api.isCurrent = { state.matches(ticket, token: "current") }
        api.onUnauthorized = { state.invalidate(ticket, token: "current") }
        let data = try errorData("AUTHENTICATION_REQUIRED")
        StubProtocol.handler = { _ in (401, "application/json", data) }
        defer { StubProtocol.handler = nil }
        do { _ = try await api.profile(); XCTFail("Expected 401") } catch { }
        XCTAssertNil(state.ticket); XCTAssertNil(state.token)
    }
    func testGenerationRejectsLateLoginLogoutMeAnd401EvenWithSameToken() async throws {
        for operation in ["login", "logout", "me", "401"] {
            let state = AuthenticationState(), old = state.begin(base: base)
            state.accept("same-token", for: old)
            let api = try client(delayed: true, token: "same-token")
            api.isCurrent = { state.matches(old) }
            api.onUnauthorized = { XCTFail("Stale 401 reached app"); state.invalidate(old, token: "same-token") }
            let started = expectation(description: operation)
            var pending: DelayedAuthProtocol?
            DelayedAuthProtocol.started = { pending = $0; started.fulfill() }
            let request = Task { @MainActor in
                do {
                    if operation == "login" { _ = try await api.login(username: "old", password: "pw") }
                    else if operation == "logout" { try await api.logout() }
                    else { _ = try await api.profile() }
                    XCTFail("Stale response was accepted")
                } catch is CancellationError { } catch { XCTFail("Unexpected error: \(error)") }
            }
            await fulfillment(of: [started], timeout: 5)
            let fresh = state.begin(base: base); state.accept("same-token", for: fresh)
            let data: Data
            if operation == "login" { data = try ContractJSON.encoder().encode(LoginResponse(accessToken: "old-token", tokenType: "Bearer", user: user)) }
            else if operation == "401" { data = try errorData("AUTHENTICATION_REQUIRED") }
            else { data = try ContractJSON.encoder().encode(user) }
            try XCTUnwrap(pending).complete(status: operation == "logout" ? 204 : operation == "401" ? 401 : 200, body: operation == "logout" ? Data() : data, mime: operation == "logout" ? nil : "application/json")
            await request.value
            XCTAssertTrue(state.matches(fresh, token: "same-token"))
            XCTAssertFalse(state.accept("late-token", for: old))
            XCTAssertFalse(state.invalidate(old, token: "same-token"))
        }
        DelayedAuthProtocol.started = nil
    }
    func testCancelAndServerSwitchInvalidatePendingAuthentication() {
        let state = AuthenticationState(), ticket = state.begin(base: base)
        state.cancel()
        XCTAssertFalse(state.accept("cancelled", for: ticket))
        let second = state.begin(base: base)
        let third = state.begin(base: URL(string: "https://another.example/api/v1/")!)
        XCTAssertFalse(state.accept("old-server", for: second))
        XCTAssertTrue(state.accept("new-server", for: third))
        XCTAssertEqual(Origin(URL(string: "https://API.SORI.EXAMPLE:443/api/v1/")!)?.key, Origin(base)?.key)
    }
}
