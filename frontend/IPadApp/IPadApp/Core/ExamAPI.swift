import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor protocol ExamAPI {
    var scope: String { get }
    func contentManifest() async throws -> ContentManifest
    func contentAsset(_ asset: ContentAsset) async throws -> Data
    func saveRhythmPlay(_ record: RhythmPlayRecord) async throws -> RhythmReceipt
    func profile() async throws -> UserProfile
    func sendSupportMessage(_ draft: SupportMessageDraft, key: UUID) async throws -> SupportMessageReceipt
    func accountActivity(month: String, page: Int) async throws -> AccountActivity
    func aiConsent() async throws -> AIConsentState
    func acceptAIConsent() async throws -> AIConsentState
    func usernameCheck(_ username: String) async throws -> UsernameCheck
    func questions(page: Int) async throws -> QuestionPage
    func classicalQuestions(page: Int) async throws -> QuestionPage
    func recommendedQuestion() async throws -> Question
    func examRecommendations() async throws -> ExamOffer
    func question(_ id: UUID) async throws -> Question
    func createAttempt(question: Question, key: UUID) async throws -> Attempt
    func createAttempt(question: Question, mode: StudyMode, key: UUID) async throws -> Attempt
    func createAttempt(question: Question, mode: StudyMode, key: UUID, levelTestStage: Int?) async throws -> Attempt
    func levelTest() async throws -> LevelTestState
    func levelTestNext() async throws -> LevelTestQuestion
    func finishLevelTest() async throws -> LevelTestState
    func skipLevelTest() async throws -> LevelTestState
    func attempt(_ id: UUID) async throws -> Attempt
    func start(_ id: UUID) async throws -> Attempt
    func upload(_ id: UUID, png: Data, clientId: UUID, layout: String, key: UUID) async throws -> Answer
    func answerImage(_ answer: Answer) async throws -> Data
    func submit(_ id: UUID, answerId: UUID, key: UUID) async throws -> Grading
    func result(_ id: UUID) async throws -> Grading
    func saveFeedbackRating(_ id: UUID, request: FeedbackRatingWrite) async throws -> FeedbackRatingState
    func retryGrading(_ id: UUID, key: UUID) async throws -> Grading
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID) async throws -> PracticeAssessment
    // With the attempt's behaviour summary (docs/TELEMETRY-DESIGN.md 4.2).
    func submit(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> Grading
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> PracticeAssessment
    func saveMinigamePlay(_ body: Data, key: UUID) async throws
    func practiceAssessment(_ id: UUID) async throws -> PracticeAssessment
    func saveSelfAssessment(_ id: UUID, request: SelfAssessmentWrite, key: UUID) async throws -> PracticeAssessment
    func asset(_ url: URL, authenticated: Bool, limit: Int) async throws -> Data
    /// `DELETE attempts/{id}/`: an explicitly abandoned, unfinished Practice. 204 even when already gone.
    func abandonPractice(_ id: UUID) async throws
    /// `POST attempts/{id}/result-viewed/`: this completed result was on screen. Only then does it join History.
    func acknowledgeExamResult(_ id: UUID, jobId: UUID) async throws -> ExamResultViewReceipt
    /// `GET exam/progress/`: an Exam being written, graded or waiting to be seen.
    func examProgress() async throws -> ExamProgress
    func accountConsents() async throws -> AccountConsents
    func saveConsents(_ choices: [String: ConsentChoice]) async throws -> AccountConsents
}

struct ExamResultViewReceipt: Codable, Equatable { var attemptId: UUID; var jobId: UUID; var viewedAt: Date }
struct ExamProgress: Codable, Equatable {
    var activeAttemptId: UUID?; var status: String?; var gradingStatus: String?
    var resultViewedAt: Date?; var requiresAttention: Bool
}

extension ExamAPI {
    func sendSupportMessage(_ draft: SupportMessageDraft, key: UUID) async throws -> SupportMessageReceipt {
        throw SolfegeError.unsupported("문의 접수를 지원하는 서버로 업데이트해 주세요.")
    }
    func accountActivity(month: String, page: Int) async throws -> AccountActivity { throw SolfegeError.unsupported("연습 기록을 지원하는 서버로 업데이트해 주세요.") }
    func aiConsent() async throws -> AIConsentState { throw SolfegeError.unsupported("AI 답안 전송 동의를 지원하는 서버로 업데이트해 주세요.") }
    func acceptAIConsent() async throws -> AIConsentState { throw SolfegeError.unsupported("AI 답안 전송 동의를 지원하는 서버로 업데이트해 주세요.") }
    func saveFeedbackRating(_ id: UUID, request: FeedbackRatingWrite) async throws -> FeedbackRatingState {
        throw SolfegeError.unsupported("이 연결에서는 피드백을 평가할 수 없어요.")
    }
    func contentManifest() async throws -> ContentManifest { throw SolfegeError.unsupported("문제 자료를 지원하는 서버로 업데이트해 주세요.") }
    func contentAsset(_ asset: ContentAsset) async throws -> Data { throw SolfegeError.unsupported("서버의 문제 파일을 받을 수 없습니다.") }
    // The demo and older servers have none of these; local state still applies.
    func abandonPractice(_ id: UUID) async throws {}
    func acknowledgeExamResult(_ id: UUID, jobId: UUID) async throws -> ExamResultViewReceipt { ExamResultViewReceipt(attemptId: id, jobId: jobId, viewedAt: Date()) }
    func examProgress() async throws -> ExamProgress { throw SolfegeError.unsupported("시험 진행 상태를 지원하는 서버로 업데이트해 주세요.") }
    func accountConsents() async throws -> AccountConsents { throw SolfegeError.unsupported("서비스 동의를 지원하는 서버로 업데이트해 주세요.") }
    func saveConsents(_ choices: [String: ConsentChoice]) async throws -> AccountConsents { throw SolfegeError.unsupported("서비스 동의를 지원하는 서버로 업데이트해 주세요.") }
    func examRecommendations() async throws -> ExamOffer { throw SolfegeError.unsupported("서버를 레이팅 시험 지원 버전으로 업데이트해 주세요.") }
    func saveRhythmPlay(_ record: RhythmPlayRecord) async throws -> RhythmReceipt { throw SolfegeError.unsupported("서버를 리듬 게임 지원 버전으로 업데이트해 주세요.") }
    func createAttempt(question: Question, mode: StudyMode, key: UUID) async throws -> Attempt {
        guard mode == .exam else { throw SolfegeError.unsupported("이 연결은 Practice를 지원하지 않습니다. 앱과 서버를 업데이트해 주세요.") }
        return try await createAttempt(question:question,key:key)
    }
    func createAttempt(question: Question, mode: StudyMode, key: UUID, levelTestStage: Int?) async throws -> Attempt {
        guard levelTestStage == nil else { throw SolfegeError.unsupported("이 연결은 레벨 테스트를 지원하지 않습니다.") }
        return try await createAttempt(question:question,mode:mode,key:key)
    }
    // The demo and older servers have no level test: Exam opens with its regular choices.
    func levelTest() async throws -> LevelTestState { .notApplicable }
    func levelTestNext() async throws -> LevelTestQuestion { throw SolfegeError.unsupported("이 연결은 레벨 테스트를 지원하지 않습니다.") }
    func finishLevelTest() async throws -> LevelTestState { throw SolfegeError.unsupported("이 연결은 레벨 테스트를 지원하지 않습니다.") }
    func skipLevelTest() async throws -> LevelTestState { throw SolfegeError.unsupported("이 연결은 레벨 테스트를 지원하지 않습니다.") }
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID) async throws -> PracticeAssessment { throw SolfegeError.unsupported("자기채점을 지원하지 않는 연결입니다.") }
    // Connections without telemetry support submit exactly as before.
    func submit(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> Grading { try await submit(id, answerId: answerId, key: key) }
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> PracticeAssessment { try await submitPractice(id, answerId: answerId, key: key) }
    func saveMinigamePlay(_ body: Data, key: UUID) async throws { throw SolfegeError.unsupported("이 연결은 게임 기록 업로드를 지원하지 않습니다.") }
    func practiceAssessment(_ id: UUID) async throws -> PracticeAssessment { throw SolfegeError.unsupported("자기채점을 지원하지 않는 연결입니다.") }
    func saveSelfAssessment(_ id: UUID, request: SelfAssessmentWrite, key: UUID) async throws -> PracticeAssessment { throw SolfegeError.unsupported("자기채점을 지원하지 않는 연결입니다.") }
    func classicalQuestions(page: Int) async throws -> QuestionPage {
        QuestionPage(count:0,next:nil,previous:nil,results:[])
    }
    func recommendedQuestion() async throws -> Question { throw SolfegeError.unsupported("서버를 추천 시험 지원 버전으로 업데이트해 주세요.") }
}

extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

struct Origin: Equatable {
    var scheme: String; var host: String; var port: Int
    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), url.user == nil, url.password == nil else { return nil }
        self.scheme = scheme; self.host = host; port = url.port ?? (scheme == "https" ? 443 : 80)
    }
    var key: String {
        var c = URLComponents(); c.scheme = scheme; c.host = host
        if port != (scheme == "https" ? 443 : 80) { c.port = port }
        return c.url!.absoluteString
    }
}

// Redirects are refused, including redirects of public templates. This also prevents bearer leakage.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor final class HTTPExamAPI: ExamAPI {
    let base: URL
    let token: String
    let session: URLSession
    let redirectDelegate = NoRedirectDelegate()
    var isCurrent: () -> Bool = { true }
    var onUnauthorized: () -> Void = { }
    var scope: String { Origin(base)!.key + "/api/v1/" }
    init(base: URL, token: String = "", session: URLSession? = nil) throws {
        guard let origin = Origin(base), base.query == nil, base.fragment == nil,
              URLComponents(url: base, resolvingAgainstBaseURL: false)?.path == "/api/v1/", !token.contains("\r"), !token.contains("\n") else { throw SolfegeError.configuration("서버 주소는 /api/v1/로 끝나야 합니다.") }
        #if !DEBUG
        guard origin.scheme == "https" else { throw SolfegeError.configuration("배포 앱은 HTTPS 서버가 필요합니다.") }
        #endif
        _ = origin
        self.base = base; self.token = token
        if let session { self.session = session } else {
            let c = URLSessionConfiguration.ephemeral; c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
            c.httpShouldSetCookies = false; c.timeoutIntervalForRequest = 15; c.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: c)
        }
    }
    func endpoint(_ path: String) -> URL { base.appendingPathComponent(path) }
    func request(_ url: URL, method: String = "GET", authenticated: Bool = true, accept: String = "application/json", body: Data? = nil, contentType: String? = nil, key: UUID? = nil) throws -> URLRequest {
        guard let origin = Origin(url), origin.scheme == "https" || Origin(base)?.scheme == "http" else { throw SolfegeError.configuration("올바르지 않은 자산 주소입니다.") }
        if authenticated && origin != Origin(base) { throw SolfegeError.configuration("외부 서버에 인증 정보를 보낼 수 없습니다.") }
        if authenticated && token.isEmpty { throw SolfegeError.configuration("로그인이 필요합니다.") }
        var r = URLRequest(url: url); r.httpMethod = method; r.httpBody = body; r.timeoutInterval = contentType?.hasPrefix("multipart/") == true ? 60 : 15
        r.cachePolicy = .reloadIgnoringLocalCacheData; r.setValue(accept, forHTTPHeaderField: "Accept")
        if authenticated { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let contentType { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let key { r.setValue(key.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key") }
        return r
    }
    func execute(_ request: URLRequest, limit: Int, retry retryEnabled: Bool = true, expectsNoContent: Bool = false) async throws -> Data {
        var recoveredSession: URLSession?
        defer { recoveredSession?.finishTasksAndInvalidate() }
        for trial in 0..<3 {
            do {
                guard isCurrent() else { throw CancellationError() }
                // One timing per attempt, whether it ends in a response, an error or cancellation.
                let finish = HTTPInstrumentation.begin?(request); var statusCode: Int?; var received = 0
                defer { finish?(statusCode, received) }
                let (bytes, rawResponse) = try await (recoveredSession ?? session).bytes(for: request, delegate: redirectDelegate)
                guard let response = rawResponse as? HTTPURLResponse else { throw SolfegeError.transport("잘못된 HTTP 응답입니다.") }
                statusCode = response.statusCode
                guard isCurrent() else { throw CancellationError() }
                if response.statusCode == 401, request.value(forHTTPHeaderField: "Authorization") != nil { onUnauthorized() }
                let success = (200...299).contains(response.statusCode)
                let cap = success ? limit : 256 * 1024
                guard response.expectedContentLength <= cap else { throw SolfegeError.transport("서버 파일이 허용 용량을 초과했습니다.") }
                let data = try await Self.collect(bytes, cap: cap)
                received = data.count
                guard isCurrent() else { throw CancellationError() }
                if success {
                    // A 204 has neither a JSON body nor a required MIME header.
                    if expectsNoContent {
                        guard response.statusCode == 204 else { throw SolfegeError.transport("서버 응답을 확인하지 못했습니다.") }
                        return Data()
                    }
                    let expected = request.value(forHTTPHeaderField: "Accept") ?? ""
                    let actual = response.mimeType?.lowercased() ?? ""
                    guard expected == actual else { throw SolfegeError.transport("서버의 콘텐츠 형식이 계약과 다릅니다. (\(actual))") }
                    return data
                }
                let envelope = try? ContractJSON.decoder().decode(ErrorEnvelope.self, from: data)
                let delay = Self.retryDelay(response.value(forHTTPHeaderField: "Retry-After"), now: Date())
                throw SolfegeError.server(response.statusCode, envelope, retryAfter: delay)
            } catch {
                try Task.checkCancellation()
                NetworkDiagnostics.record(error,request:request,trial:trial)
                let retry = Self.retryPolicy(error, trial: trial)
                guard retryEnabled, trial < 2, let delay = retry else { throw error }
                if let error = error as? URLError, error.code == .secureConnectionFailed {
                    // A fresh session repeats normal TLS trust
                    // validation. Preserve the exact body and Idempotency-Key.
                    guard ["GET","HEAD"].contains(request.httpMethod ?? "GET") ||
                            request.value(forHTTPHeaderField:"Idempotency-Key") != nil else { throw error }
                    recoveredSession = URLSession(configuration:session.configuration)
                }
                try await Task.sleep(for: .seconds(delay))
            }
        }
        throw SolfegeError.transport("연결을 다시 확인해 주세요.")
    }
    // Off the main actor: read there, every byte hops executors twice, so a 27 KB page took about 200 ms.
    // The cap still stops an oversized body as it arrives, not after it is all in memory.
    nonisolated private static func collect(_ bytes: URLSession.AsyncBytes, cap: Int) async throws -> Data {
        var data = Data(); data.reserveCapacity(min(cap, 64 * 1024))
        for try await byte in bytes {
            guard data.count < cap else { throw SolfegeError.transport("서버 파일이 허용 용량을 초과했습니다.") }
            data.append(byte)
        }
        return data
    }
    static func retryDelay(_ header: String?, now: Date) -> TimeInterval? {
        guard let header else { return nil }
        if let seconds = Double(header), seconds.isFinite { return max(0, seconds) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return f.date(from: header).map { max(0, $0.timeIntervalSince(now)) }
    }
    static func retryPolicy(_ error: Error, trial: Int) -> TimeInterval? {
        let backoff = pow(2, Double(trial)) + Double.random(in: 0...0.25)
        if case SolfegeError.server(let status, let e, let header) = error {
            guard status >= 500 || status == 429 || e?.error.code == "REQUEST_IN_PROGRESS" else { return nil }
            return max(backoff, max(header ?? 0, Double(e?.error.retryAfterMs ?? 0) / 1000))
        }
        if let urlError = error as? URLError, [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(urlError.code) { return backoff }
        if let urlError = error as? URLError, urlError.code == .secureConnectionFailed, trial == 0,
           !NetworkDiagnostics.containsCertificateError(error) { return 0.35 }
        return nil
    }
    func json<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil, key: UUID? = nil) async throws -> T {
        let request = try request(endpoint(path), method: method, body: body, contentType: body == nil ? nil : "application/json", key: key)
        return try ContractJSON.decoder().decode(T.self, from: await execute(request, limit: 2 * 1024 * 1024))
    }
    func profile() async throws -> UserProfile { try await json("me/") }
    func sendSupportMessage(_ draft: SupportMessageDraft, key: UUID) async throws -> SupportMessageReceipt {
        let value = try draft.validated()
        let r = try request(endpoint("support/messages/"),method:"POST",authenticated:!token.isEmpty,
                            body:ContractJSON.encoder().encode(value),contentType:"application/json",key:key)
        let receipt = try ContractJSON.decoder().decode(SupportMessageReceipt.self,from:await execute(r,limit:32_768,retry:false))
        guard receipt.id == key else { throw SolfegeError.transport("문의 접수 결과를 확인하지 못했어요.") }
        return receipt
    }
    func aiConsent() async throws -> AIConsentState { try await json("me/ai-consent/") }
    func acceptAIConsent() async throws -> AIConsentState {
        struct Consent: Encodable { let version = AIConsentState.currentVersion; let accepted = true }
        return try await json("me/ai-consent/",method:"POST",body:ContractJSON.encoder().encode(Consent()))
    }
    func accountActivity(month: String, page: Int) async throws -> AccountActivity {
        var components = URLComponents(url:endpoint("me/activity/"),resolvingAgainstBaseURL:false)!
        components.queryItems = [URLQueryItem(name:"month",value:month),URLQueryItem(name:"page",value:String(page))]
        let bytes = try await execute(request(components.url!),limit:2*1024*1024)
        let result = try ContractJSON.decoder().decode(AccountActivity.self,from:bytes)
        try result.validate(month:month)
        return result
    }
    func login(username: String, password: String) async throws -> LoginResponse {
        let body = try JSONSerialization.data(withJSONObject: ["username": username, "password": password])
        return try await credentialResponse("auth/login/", body: body)
    }
    func signupAvailability() async throws -> SignupAvailability {
        let r = try request(endpoint("auth/signup-availability/"), authenticated: false)
        return try ContractJSON.decoder().decode(SignupAvailability.self, from: await execute(r, limit: 256 * 1024, retry: false))
    }
    // POST keeps the username out of URLs and proxy logs. The short timeout keeps a stalled server from holding the form.
    func usernameCheck(_ username: String) async throws -> UsernameCheck {
        var r = try request(endpoint("auth/username-check/"), method: "POST", authenticated: false, body: JSONSerialization.data(withJSONObject: ["username": username]), contentType: "application/json")
        r.timeoutInterval = 3
        return try ContractJSON.decoder().decode(UsernameCheck.self, from: await execute(r, limit: 256 * 1024, retry: false))
    }
    func signup(username: String, displayName: String, password: String, ageConfirmed: Bool = false, consents: [String: ConsentChoice] = [:]) async throws -> LoginResponse {
        var fields: [String: Any] = ["username": username, "display_name": displayName, "password": password, "age_over_14":ageConfirmed]
        if !consents.isEmpty {
            fields["consents"] = consents.mapValues { ["version": $0.version, "accepted": $0.accepted] as [String: Any] }
        }
        return try await credentialResponse("auth/signup/", body: JSONSerialization.data(withJSONObject: fields))
    }
    /// Public: the signup form needs the current versions before an account exists.
    func consentRequirements() async throws -> ConsentRequirements {
        let r = try request(endpoint("auth/consent-requirements/"), authenticated: false)
        let value = try ContractJSON.decoder().decode(ConsentRequirements.self, from: await execute(r, limit: 256 * 1024))
        try value.validate()
        return value
    }
    func accountConsents() async throws -> AccountConsents { try await json("me/consents/") }
    func saveConsents(_ choices: [String: ConsentChoice]) async throws -> AccountConsents {
        try await json("me/consents/", method: "PUT", body: JSONSerialization.data(withJSONObject: choices.mapValues { ["version": $0.version, "accepted": $0.accepted] as [String: Any] }))
    }
    func abandonPractice(_ id: UUID) async throws {
        _ = try await execute(request(endpoint("attempts/\(id.uuidString.lowercased())/"), method: "DELETE"), limit: 256 * 1024, expectsNoContent: true)
    }
    func acknowledgeExamResult(_ id: UUID, jobId: UUID) async throws -> ExamResultViewReceipt {
        let value: ExamResultViewReceipt = try await json("attempts/\(id.uuidString.lowercased())/result-viewed/", method: "POST",
                                                   body: JSONSerialization.data(withJSONObject: ["job_id": jobId.uuidString.lowercased()]))
        guard value.attemptId == id, value.jobId == jobId else { throw SolfegeError.transport("결과 확인 응답이 시험과 다릅니다.") }
        return value
    }
    func examProgress() async throws -> ExamProgress { try await json("exam/progress/") }
    private func credentialResponse(_ path: String, body: Data) async throws -> LoginResponse {
        let r = try request(endpoint(path), method: "POST", authenticated: false, body: body, contentType: "application/json")
        let value = try ContractJSON.decoder().decode(LoginResponse.self, from: await execute(r, limit: 256 * 1024, retry: false))
        guard value.tokenType == "Bearer", !value.accessToken.isEmpty, !value.accessToken.contains("\r"), !value.accessToken.contains("\n") else { throw SolfegeError.transport("로그인 응답을 확인해 주세요.") }
        return value
    }
    func logout() async throws {
        _ = try await execute(request(endpoint("auth/logout/"), method: "POST"), limit: 256 * 1024, retry: false, expectsNoContent: true)
    }
    func deleteAccount() async throws {
        _ = try await execute(request(endpoint("me/"), method: "DELETE"), limit: 256 * 1024, retry: false, expectsNoContent: true)
    }
    // The whole Practice library is fetched page by page after sign-in, so it uses the
    // contract's largest page: 8 requests for 1,550 questions instead of 31.
    static let practicePageSize = 200
    func questions(page: Int) async throws -> QuestionPage {
        try await questionPage(page:page,size:Self.practicePageSize)
    }
    func classicalQuestions(page: Int) async throws -> QuestionPage {
        try await questionPage(page:page,size:50,collection:"classical")
    }
    private func questionPage(page: Int, size: Int, collection: String? = nil) async throws -> QuestionPage {
        var components = URLComponents(url: endpoint("questions/"), resolvingAgainstBaseURL: false)!
        var queryItems = [URLQueryItem(name: "page", value: String(page)), URLQueryItem(name: "page_size", value: String(size))]
        if let collection { queryItems.append(URLQueryItem(name: "collection", value: collection)) }
        components.queryItems = queryItems
        let data = try await execute(request(components.url!), limit: 2 * 1024 * 1024)
        return try ContractJSON.decoder().decode(QuestionPage.self, from: data)
    }
    func recommendedQuestion() async throws -> Question { try await json("questions/recommended/") }
    func examRecommendations() async throws -> ExamOffer { try await json("exam/recommendations/") }
    func question(_ id: UUID) async throws -> Question { try await json("questions/\(id.uuidString.lowercased())/") }
    func createAttempt(question: Question, key: UUID) async throws -> Attempt {
        try await json("attempts/", method: "POST", body: JSONSerialization.data(withJSONObject: ["question_id": question.id.uuidString.lowercased(), "question_version": question.version]), key: key)
    }
    func createAttempt(question: Question, mode: StudyMode, key: UUID) async throws -> Attempt {
        try await json("attempts/", method:"POST", body:JSONSerialization.data(withJSONObject:["question_id":question.id.uuidString.lowercased(),"question_version":question.version,"mode":mode.rawValue]), key:key)
    }
    func createAttempt(question: Question, mode: StudyMode, key: UUID, levelTestStage: Int?) async throws -> Attempt {
        guard let stage = levelTestStage else { return try await createAttempt(question:question,mode:mode,key:key) }
        return try await json("attempts/", method:"POST", body:JSONSerialization.data(withJSONObject:["question_id":question.id.uuidString.lowercased(),"question_version":question.version,"mode":mode.rawValue,"level_test_stage":stage]), key:key)
    }
    func levelTest() async throws -> LevelTestState { try await json("exam/level-test/") }
    func levelTestNext() async throws -> LevelTestQuestion { try await json("exam/level-test/next/", method:"POST") }
    func finishLevelTest() async throws -> LevelTestState { try await json("exam/level-test/finish/", method:"POST") }
    func skipLevelTest() async throws -> LevelTestState { try await json("exam/level-test/skip/", method:"POST") }
    func attempt(_ id: UUID) async throws -> Attempt { try await json("attempts/\(id.uuidString.lowercased())/") }
    func start(_ id: UUID) async throws -> Attempt { try await json("attempts/\(id.uuidString.lowercased())/start/", method: "POST") }
    static func multipart(png: Data, clientId: UUID, layout: String, boundary: String) throws -> Data {
        guard png.count <= 10 * 1024 * 1024, SheetLayout.supports(layout) else { throw SolfegeError.configuration("답안 이미지의 규격을 확인해 주세요.") }
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        for (name, value) in [("client_answer_id", clientId.uuidString.lowercased()), ("answer_format_version", "1"), ("sheet_layout_id", layout)] {
            append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"answer.png\"\r\nContent-Type: image/png\r\n\r\n")
        body.append(png); append("\r\n--\(boundary)--\r\n")
        guard body.count <= 11 * 1024 * 1024 else { throw SolfegeError.configuration("답안 업로드 용량을 초과했습니다.") }; return body
    }
    func upload(_ id: UUID, png: Data, clientId: UUID, layout: String, key: UUID) async throws -> Answer {
        let boundary = "solfege-" + key.uuidString
        let body = try Self.multipart(png: png, clientId: clientId, layout: layout, boundary: boundary)
        let request = try request(endpoint("attempts/\(id.uuidString.lowercased())/answers/"), method: "POST", body: body, contentType: "multipart/form-data; boundary=\(boundary)", key: key)
        return try ContractJSON.decoder().decode(Answer.self, from: await execute(request, limit: 256 * 1024))
    }
    func answerImage(_ answer: Answer) async throws -> Data { try await asset(answer.imageUrl, authenticated: true, limit: 10 * 1024 * 1024) }
    func submit(_ id: UUID, answerId: UUID, key: UUID) async throws -> Grading { try await submit(id, answerId: answerId, key: key, clientStats: nil) }
    func submit(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> Grading {
        try await submitting(id, answerId: answerId, key: key, clientStats: clientStats)
    }
    /// The summary never decides whether an answer is submitted: a server that rejects it
    /// (older version, out-of-range values) gets the same submission again without it. The
    /// server's idempotency fingerprint covers only answer_id, so the retry reuses the key.
    private func submitting<T: Decodable>(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> T {
        let path = "attempts/\(id.uuidString.lowercased())/submit/"
        var body: [String: Any] = ["answer_id": answerId.uuidString.lowercased()]
        if let clientStats {
            let stats = try JSONSerialization.jsonObject(with: ContractJSON.encoder().encode(clientStats.bounded))
            body["client_stats"] = stats
            do { return try await json(path, method: "POST", body: JSONSerialization.data(withJSONObject: body), key: key) }
            catch let error as SolfegeError where error.code == "VALIDATION_ERROR" { body["client_stats"] = nil }
        }
        return try await json(path, method: "POST", body: JSONSerialization.data(withJSONObject: body), key: key)
    }
    func result(_ id: UUID) async throws -> Grading { try await json("attempts/\(id.uuidString.lowercased())/result/") }
    func saveFeedbackRating(_ id: UUID, request: FeedbackRatingWrite) async throws -> FeedbackRatingState {
        try await json("attempts/\(id.uuidString.lowercased())/feedback-rating/", method:"PUT", body:ContractJSON.encoder().encode(request))
    }
    func retryGrading(_ id: UUID, key: UUID) async throws -> Grading { try await json("attempts/\(id.uuidString.lowercased())/grading-retries/", method: "POST", key: key) }
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID) async throws -> PracticeAssessment { try await submitPractice(id, answerId: answerId, key: key, clientStats: nil) }
    func submitPractice(_ id: UUID, answerId: UUID, key: UUID, clientStats: ClientStats?) async throws -> PracticeAssessment {
        try await submitting(id, answerId: answerId, key: key, clientStats: clientStats)
    }
    func practiceAssessment(_ id: UUID) async throws -> PracticeAssessment { try await json("attempts/\(id.uuidString.lowercased())/result/") }
    func saveSelfAssessment(_ id: UUID, request: SelfAssessmentWrite, key: UUID) async throws -> PracticeAssessment {
        try await json("attempts/\(id.uuidString.lowercased())/self-assessment/",method:"PUT",body:ContractJSON.encoder().encode(request),key:key)
    }
    func saveRhythmPlay(_ record: RhythmPlayRecord) async throws -> RhythmReceipt {
        try await json("drills/rhythm/plays/", method:"POST", body:ContractJSON.encoder().encode(record), key:record.clientPlayId)
    }
    func saveMinigamePlay(_ body: Data, key: UUID) async throws {
        let _: MinigamePlayReceipt = try await json("drills/plays/", method:"POST", body:body, key:key)
    }
    func contentManifest() async throws -> ContentManifest {
        let value: ContentManifest = try await json("content/manifest/")
        try value.validate()
        guard value.assets.values.allSatisfy({ Origin($0.url) == Origin(base) }) else {
            throw SolfegeError.configuration("문제 파일은 연결한 서버에서만 받을 수 있습니다.")
        }
        return value
    }
    func contentAsset(_ asset: ContentAsset) async throws -> Data {
        guard asset.isValid, Origin(asset.url) == Origin(base) else { throw SolfegeError.configuration("문제 파일 주소를 확인해 주세요.") }
        let data = try await execute(request(asset.url,accept:asset.contentType),limit:asset.sizeBytes)
        guard data.count == asset.sizeBytes, data.sha256 == asset.sha256 else { throw SolfegeError.invalidScore("문제 파일을 다시 받아 주세요.") }
        return data
    }
    func asset(_ url: URL, authenticated: Bool, limit: Int) async throws -> Data {
        let accept = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).hasSuffix("/scores/main") || url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).hasSuffix("/scores/scale") ? "application/vnd.recordare.musicxml" : "image/png"
        return try await execute(request(url, authenticated: authenticated, accept: accept), limit: limit)
    }
}
