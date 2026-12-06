import SwiftUI
import PencilKit

@MainActor final class AppModel: ObservableObject {
    enum Screen: String { case main, home, practiceLevels, practiceQuestions, recommendingExam, examSelection, levelTest, question, exam, result, history, profile, settings, minigames, classical, dailyTraining }
    @Published var screen: Screen = .main { didSet { if oldValue != screen { Telemetry.screen(screen.rawValue); screenChanged(from: oldValue) } } }
    @Published var profile: UserProfile?
    @Published var questions: [QuestionSummary] = [] { didSet { practiceNames = PracticeDisplayName.names(for: questions) } }
    @Published private(set) var practiceNames: [UUID: String] = [:]
    /// Classical keeps its piece title; general Practice shows "Level N-M".
    func displayTitle(questionId: UUID, collection: String?, title: String) -> String {
        collection == "classical" ? title : practiceNames[questionId] ?? title
    }
    func displayTitle(_ question: Question) -> String { displayTitle(questionId: question.id, collection: question.collection, title: question.title) }
    func displayTitle(_ question: QuestionSummary) -> String { displayTitle(questionId: question.id, collection: question.collection, title: question.title) }
    // Each level has its own keys and meters, so a filter never carries over to another level.
    @Published var selectedPracticeLevel: PracticeLevel? { didSet { if oldValue != selectedPracticeLevel { practiceFilter = QuestionFilter.practiceDefault; Telemetry.setPracticeLevel(selectedPracticeLevel.flatMap { Int($0.rawValue) }) } } }
    @Published var practiceFilter = QuestionFilter.practiceDefault
    @Published var classicalFilter = QuestionFilter.classicalDefault
    var completedPracticeQuestionIDs: Set<UUID> {
        Set((questions+classicalQuestions).filter { $0.practiceCompleted == true }.map(\.id)).union(history.filter {
            $0.attempt.studyMode == .practice && $0.attempt.status == "submitted" && $0.selfAssessment?.isCompleted == true
        }.map { $0.attempt.question.id })
    }
    // Held until the attempt exists, so backing out cannot re-roll the question.
    private var recommendedExam: Question?
    @Published var examOffer: ExamOffer? { didSet { if let offer = examOffer { Telemetry.setRating(offer.rating.value) } } }
    // First-Exam level test; nil until checked for this account.
    @Published var levelTest: LevelTestState? { didSet { if let rating = levelTest?.rating { Telemetry.setRating(rating) } } }
    // Set while a level-test stage's full result (ExamResultView) is open.
    @Published var levelTestDetail = false
    @Published var classicalQuestions: [QuestionSummary] = []
    @Published var classicalLoaded = false
    @Published var classicalHasNextPage = false
    private var classicalPage = 0
    @Published var selectedComposer: String? { didSet { if oldValue != selectedComposer { classicalFilter=QuestionFilter.classicalDefault } } }
    @Published var selectedQuestion: Question?
    @Published var selectedMode: StudyMode = .practice
    @Published var session: SessionRecord?
    @Published var history: [SessionRecord] = []
    @Published private(set) var resultFromHistory = false
    var resultIsReadOnly: Bool {
        resultFromHistory && (session?.attempt.studyMode == .practice ? session?.selfAssessment?.isCompleted == true : true)
    }
    @Published var accountActivity: AccountActivity?
    // History keeps the month and filter while a record's result is open; an account change resets them.
    @Published var historyMonth = Date()
    @Published var historyFilter = "전체"
    @Published var activityLoading = false
    @Published var activityError: String?
    @Published var showingAIConsent = false
    @Published var acceptingAIConsent = false
    @Published var checkingAIConsent = false
    @Published var aiConsentError: String?
    private var consentState: AIConsentState?
    private enum ConsentContinuation { case exam, levelTest, submit, retry }
    private var consentContinuation: ConsentContinuation?
    private var activityRequest = UUID()
    @Published private(set) var practiceResumeId: UUID?
    @Published var daily = DailyTrainingState()
    @Published var busy = false
    @Published var busyText = "준비 중"
    @Published var error: String?
    @Published var template: UIImage?
    @Published var submittedImage: UIImage?
    @Published var correctScoreImage: UIImage?
    @Published var correctScoreError: String?
    @Published var mainScore: MusicScore?
    @Published var prepared = false
    @Published var foreground = true
    @Published private(set) var writingTutorialOpen = false
    private var tutorialAttemptId: UUID?
    private var tutorialWasPlaying = false
    @Published var connected = false
    @Published var drawingMissing = false
    @Published var page = 1
    @Published var hasNextPage = false
    // The Practice library arrives after sign-in has already opened the app.
    @Published var questionsLoading = false
    @Published var waitingSince: Date?
    @Published var pollGeneration = UUID()
    @Published var demo: Bool
    @Published var server: String
    @Published var demoOutcome: String
    @Published var authenticating = false
    @Published var loginRetryUntil: Date?
    @Published var loginMessage: String?
    @Published var showingSignup = false
    @Published var signupEnabled = true
    @Published var signupRetryUntil: Date?
    @Published var signupFieldErrors: [FieldError] = []
    @Published private var checkedUsername: (server: String, username: String, status: UsernameStatus)?
    @Published var loginPrefill: String?
    @Published var logoutNeedsConfirmation = false
    @Published var logoutFailure: String?
    // Telemetry (docs/TELEMETRY-DESIGN.md): result screen use and the attempt's writing time.
    var resultVisit: ResultVisit?
    var writingStopwatch = ActiveStopwatch()
    var writingAttemptId: UUID?
    private var lastStrokeCount = 0
    @Published private(set) var instrumentVoices: [InstrumentVoice] = []
    @Published private(set) var selectedVoice = "grand-piano"
    let drawing = DrawingController()
    let player = PianoPlayback()
    private var api: (any ExamAPI)?
    private let authentication = AuthenticationState()
    var rhythmConnection: RhythmConnection? {
        guard connected, !authenticating, let api, let profile, let ticket = authentication.ticket else { return nil }
        return RhythmConnection(api:api,profileId:profile.id,demo:demo,generation:ticket.generation)
    }
    private let httpSession: URLSession?
    let demoScope: String?
    private var operationGeneration = UUID()
    private var loginDeadlines: [String: Date] = [:]
    private var signupDeadlines: [String: Date] = [:]
    private var usernameCheckDeadlines: [String: Date] = [:]
    // A signup whose outcome is unknown: it may have created the account.
    private var uncertainSignup: (origin: String, username: String)?
    private var pendingLocalLogout: (base: URL, token: String, ticket: AuthenticationTicket)?
    // A login without "로그인 상태 유지" lives only for this launch, but settings can still reconnect with it.
    private var sessionOnlyToken: (origin: String, token: String)?
    private static let accountUsedKey = "sori.accountUsed"
    private var store: LocalStore?
    private var launchRestoreDone = false
    private var clock = AdvisoryClock()
    @Published private var saveFailed = false
    var isLocked: Bool { !connected || authenticating || session?.frozen == true || session?.attempt.status != "in_progress" || drawingMissing || saveFailed }
    var remaining: Int { clock.remaining() }
    var pendingCreation: Bool { (try? store?.pending()) != nil }
    var pendingPracticeCreation: Bool { (try? store?.pending())?.studyMode == .practice }
    var needsAuthentication: Bool { !demo && !connected }
    // Exam uses a dedicated pool and a three-choice screen instead of a library.
    var libraryScreen: Screen { selectedMode == .practice ? .home : .examSelection }
    // Classical stays Practice-only; legacy exam attempts remain resumable.
    var questionLibraryScreen: Screen {
        guard selectedMode == .practice else { return libraryScreen }
        if dailyPracticeItem != nil { return .dailyTraining }
        return selectedQuestion?.collection == "classical" ? .classical : .practiceQuestions
    }
    var resultLibraryScreen: Screen { resultFromHistory ? .history : session?.attempt.studyMode != .practice ? .main : dailyPracticeItem != nil ? .dailyTraining : session?.attempt.question.collection == "classical" ? .classical : .home }
    var canChooseNextExam: Bool {
        session?.attempt.studyMode == .exam && session?.attempt.status == "submitted" && session?.grading?.status == "completed"
    }
    func isUnfinished(_ record: SessionRecord) -> Bool {
        record.attempt.studyMode == .practice ? record.canResumePractice : record.attempt.status != "submitted"
    }
    var resumablePractice: SessionRecord? {
        history.first { $0.id == practiceResumeId && $0.canResumePractice }
    }
    func canOpenHistoryRecord(_ record: SessionRecord) -> Bool {
        !record.canResumePractice || record.id == practiceResumeId
    }
    /// An Exam that is being written, graded, retried or whose result was never opened.
    var unfinishedExam: SessionRecord? { history.filter { $0.blocksNewExam }.last }
    /// Writing, grading or an unseen result here, or on the server (another device included).
    var examNeedsAttention: Bool { unfinishedExam != nil || examProgress?.requiresAttention == true }
    /// History lists finished work only: completed self-assessment, or an Exam result already seen.
    func showsInHistory(_ item: AccountActivityRecord) -> Bool {
        guard item.completed else { return false }
        if item.mode == "practice" { return !discardedPractice.contains(item.id) }
        return history.first(where: { $0.id == item.id })?.awaitsResultView != true
    }
    private var discardedPractice: Set<UUID> { store?.discardedPractice() ?? [] }
    func selectPracticeLevel(_ level: PracticeLevel) {
        selectedPracticeLevel = level
        navigate(.practiceQuestions)
    }
    var practiceErrors: [MeasureError] { session?.practiceEdits ?? session?.selfAssessment?.errors ?? [] }
    var practiceHasConflict: Bool {
        guard let base = session?.practiceBaseRevision, let current = session?.selfAssessment?.revision else { return false }
        return base != current
    }
    var practiceComparisonReady: Bool {
        submittedImage != nil && (correctScoreImage != nil || (demo && session.map { PracticeReferenceAssets.reference(for:$0.attempt.question) != nil } == true) || (session?.attempt.question.correctScore == nil && mainScore != nil))
    }

    init(httpSession: URLSession? = nil, demoScope: String? = nil, developmentTools: Bool? = nil) {
        self.httpSession = httpSession; self.demoScope = demoScope
        let d = UserDefaults.standard
        let connection = DeploymentConfiguration.initialConnection(savedServer:d.string(forKey:"sori.server"),
            savedDemo:d.object(forKey:"sori.demo") as? Bool, development:developmentTools ?? DeploymentConfiguration.developmentToolsEnabled,
            configured:Bundle.main.object(forInfoDictionaryKey:"APIBaseURL") as? String ?? "")
        demo = connection.demo
        let savedServer = connection.server
        server = savedServer
        // Origin-scoped credentials and old drafts are preserved, never copied to
        // a different host. Returning testers may need to log in once again.
        d.set(savedServer,forKey:"sori.server"); d.set(connection.demo,forKey:"sori.demo")
        demoOutcome = d.string(forKey: "sori.demoOutcome") ?? "completed"
        // Returning users land on login. Older builds never set the flag, so a stored token counts too.
        showingSignup = !d.bool(forKey: Self.accountUsedKey) && (try? TokenVault.read(server: savedServer))?.isEmpty != false
        TokenVault.removeLegacyPlaintextCopies()
        if let choices: InstrumentChoices = try? Bundled.decode("instruments") {
            instrumentVoices = choices.voices
            let saved = d.string(forKey:"sori.voice") ?? choices.defaultVoice
            selectedVoice = choices.voices.contains(where: { $0.id == saved }) ? saved : choices.defaultVoice
            player.voiceId = selectedVoice
        }
        player.onCursor = { [weak self] cursor in
            guard let self, var record = session else { return }; record.cursor = cursor; try persist(record)
        }
        player.onError = { [weak self] error in self?.error = error.localizedDescription }
        drawing.onChange = { [weak self] value in self?.saveDrawing(value) }
        Telemetry.screen(screen.rawValue)
    }
    private static let demoBase = "https://demo.invalid/api/v1/"
    private static var hasConfiguredServer: Bool { !(Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String ?? "").isEmpty }
    static var defaultServer: String {
        let configured = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String ?? ""
        if !DeploymentConfiguration.developmentToolsEnabled || configured.isEmpty { return DeploymentConfiguration.productionAPI }
        return configured.hasSuffix("/api/v1/") ? configured : configured.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/v1/"
    }
    func report(_ error: Error) {
        if error is CancellationError { return }
        self.error = NetworkDiagnostics.userMessage(error) ?? error.localizedDescription
        Telemetry.log(.errorShown, ["code": TelemetryLabel.errorCode(error)])
    }
    func run(_ label: String, operation: () async throws -> Void) async {
        guard !busy, !authenticating else { return }; busy = true; busyText = label
        let generation = UUID(); operationGeneration = generation
        defer { if operationGeneration == generation { busy = false } }
        await Task.yield()
        guard operationGeneration == generation else { return }
        do { try await operation() } catch { if operationGeneration == generation { report(error) } }
    }
    private func clearUserState() {
        closeWritingTutorial(resumePlayback: false)
        if !isLocked { saveDrawing(drawing.canvas.drawing) }
        player.stopForPreparation(); drawing.freeze(true)
        operationGeneration = UUID(); busy = false; pollGeneration = UUID()
        api = nil; store = nil; profile = nil; questions = []; questionsLoading = false; history = []; session = nil; practiceResumeId = nil; resultFromHistory = false
        accountActivity = nil; activityError = nil; activityLoading = false; activityRequest = UUID()
        historyMonth = Date(); historyFilter = "전체"
        consentState = nil; showingAIConsent = false; acceptingAIConsent = false; checkingAIConsent = false; consentContinuation = nil; aiConsentError = nil
        classicalQuestions = []; classicalLoaded = false; classicalPage = 0; classicalHasNextPage = false; selectedComposer = nil; selectedPracticeLevel = nil; recommendedExam = nil
        examOffer = nil; levelTest = nil; levelTestDetail = false; selectedQuestion = nil; template = nil; submittedImage = nil; mainScore = nil
        correctScoreImage = nil; correctScoreError = nil; prepared = false; connected = false
        waitingSince = nil; error = nil; screen = .main; daily = DailyTrainingState()
        authenticating = false; logoutNeedsConfirmation = false; logoutFailure = nil; pendingLocalLogout = nil
        examProgress = nil; applyTelemetry(nil)
    }
    private func saveConnection() {
        let defaults = UserDefaults.standard
        defaults.set(demo, forKey: "sori.demo"); defaults.set(server, forKey: "sori.server"); defaults.set(demoOutcome, forKey: "sori.demoOutcome")
    }
    private func securedAPI(base: URL, token: String, ticket: AuthenticationTicket) throws -> HTTPExamAPI {
        let candidate = try HTTPExamAPI(base: base, token: token, session: httpSession)
        candidate.isCurrent = { [weak self] in self?.authentication.matches(ticket, token: token) == true }
        candidate.onUnauthorized = { [weak self] in
            guard let self, self.authentication.matches(ticket, token: token) else { return }
            self.sessionOnlyToken = nil
            do {
                if try TokenVault.read(server: base.absoluteString) == token { try TokenVault.delete(server: base.absoluteString) }
            } catch { self.report(error) }
            self.authentication.invalidate(ticket, token: token)
            self.clearUserState()
        }
        return candidate
    }
    private func activateUser(_ user: UserProfile, candidate: any ExamAPI, destination: Screen = .main, current: () -> Bool) async throws {
        let local = try LocalStore(scope: candidate.scope + ":" + user.id.uuidString)
        let records = try local.all()
        let resumeId = try local.practiceResume(records: records)
        // Keep valid credentials after network/5xx failures so recovery is explicit.
        guard current() else { throw CancellationError() }
        api = candidate; store = local; profile = user; history = records; practiceResumeId = resumeId; connected = true
        examOffer = try? local.examOffer()
        if !demo { UserDefaults.standard.set(true, forKey: Self.accountUsedKey); showingSignup = false }
        // The home screen does not need the library, so its many pages no longer hold the loading overlay.
        // Nor do the account's consents: that lookup retries, so a slow network held sign-in for up to ~50 s.
        // Analytics stays off (clearUserState) until the choice arrives, so nothing is reported on a guess,
        // and a missing required consent still opens its sheet as soon as the lookup answers.
        screen = destination; authenticating = false
        if !local.pendingDiscards().isEmpty { Task { await self.sendPendingDiscards() } }
        // Both still awaited, so sign-in returns with them in place; a failure here is not a sign-in failure.
        async let consents: Void = refreshAccountConsents()
        await loadPracticeLibrary(from: candidate, current: current)
        await consents
    }
    private func loadPracticeLibrary(from api: any ExamAPI, current: () -> Bool) async {
        questionsLoading = true
        defer { if current() { questionsLoading = false } }
        do {
            let list = try await PracticeQuestionList.load { try await api.questions(page:$0) }
            guard current() else { return }
            questions = list.questions; page = list.lastPage; hasNextPage = false
            // A Daily set opened while the library was loading is completed with its Practice items.
            if daily.plan != nil { refreshDailyPlan() }
        } catch { if current() { report(error) } }
    }
    func connect(token: String? = nil, destination: Screen = .main) async {
        authentication.cancel(); clearUserState(); saveConnection()
        screen = destination
        // The demo never contacts the saved address, so an invalid one must not block it.
        guard let base = URL(string: demo ? Self.demoBase : server), Origin(base) != nil else { report(SolfegeError.configuration("API 주소를 확인해 주세요.")); return }
        let ticket = authentication.begin(base: base)
        authenticating = true; busyText = "학습 공간을 불러오는 중"
        defer { if authentication.matches(ticket) { authenticating = false } }
        do {
            if demo {
                let candidate = try DemoExamAPI(outcome: demoOutcome, storageScope:demoScope)
                let user = try await candidate.profile()
                try await activateUser(user, candidate: candidate, destination: destination, current: { self.authentication.matches(ticket) })
            } else {
                _ = try HTTPExamAPI(base: base) // Validate HTTPS and base path before Keychain lookup.
                loginRetryUntil = loginDeadlines[Origin(base)!.key]
                signupRetryUntil = signupDeadlines[Origin(base)!.key]
                let sessionOnly = sessionOnlyToken?.origin == Origin(base)!.key ? sessionOnlyToken?.token : nil
                let value = try token ?? sessionOnly ?? TokenVault.read(server: server)
                guard !value.isEmpty else { return }
                authentication.accept(value, for: ticket)
                let candidate = try securedAPI(base: base, token: value, ticket: ticket)
                let user = try await candidate.profile()
                guard authentication.matches(ticket, token: value) else { return }
                if let token { try TokenVault.save(token, server: server) }
                try await activateUser(user, candidate: candidate, destination: destination, current: { self.authentication.matches(ticket, token: value) })
            }
        } catch { if authentication.matches(ticket) { report(error) } }
        if !authentication.matches(ticket), authentication.ticket == nil { authenticating = false }
        // The connection is finished here; the deferred reset would come too late for the restore.
        if authentication.matches(ticket) { authenticating = false }
        await restoreClosedPractice(destination: destination)
    }
    /// The system may close the app while a Practice is in the background. That is not an
    /// explicit exit, so the next launch returns to the same Practice instead of discarding it.
    private func restoreClosedPractice(destination: Screen) async {
        guard destination == .main, !launchRestoreDone, connected, !authenticating else { return }
        launchRestoreDone = true
        if let record = resumablePractice { await open(record) }
    }
    func login(username: String, password: String, keepSignedIn: Bool = true) async {
        guard let base = URL(string: server), let origin = Origin(base) else { report(SolfegeError.configuration("API 주소를 확인해 주세요.")); return }
        if let deadline = loginDeadlines[origin.key], deadline > Date() { loginRetryUntil = deadline; return }
        authentication.cancel(); clearUserState(); demo = false; saveConnection()
        let ticket = authentication.begin(base: base)
        authenticating = true; busyText = "로그인 확인 중"; loginMessage = nil
        defer { if authentication.matches(ticket) { authenticating = false } }
        do {
            let client = try HTTPExamAPI(base: base, session: httpSession)
            client.isCurrent = { [weak self] in self?.authentication.matches(ticket) == true }
            let result = try await client.login(username: username, password: password)
            guard authentication.accept(result.accessToken, for: ticket) else { return }
            Telemetry.login(signup: false)
            if keepSignedIn {
                try TokenVault.save(result.accessToken, server: base.absoluteString); sessionOnlyToken = nil
            } else {
                // Another account's stored token must not come back on the next launch.
                try TokenVault.delete(server: base.absoluteString); sessionOnlyToken = (origin.key, result.accessToken)
            }
            loginDeadlines[origin.key] = nil; loginRetryUntil = nil
            let candidate = try securedAPI(base: base, token: result.accessToken, ticket: ticket)
            try await activateUser(result.user, candidate: candidate, current: { self.authentication.matches(ticket, token: result.accessToken) })
        } catch {
            guard authentication.matches(ticket) else { return }
            if let deadline = Self.rateLimitDeadline(error) {
                loginDeadlines[origin.key] = deadline; loginRetryUntil = deadline
                loginMessage = "로그인 시도가 많아 잠시 기다려야 해요."
            } else if case SolfegeError.server(401, let envelope?, _) = error, envelope.error.code == "INVALID_CREDENTIALS" {
                loginMessage = "아이디 또는 비밀번호가 맞지 않아요."
            } else { report(error) }
        }
    }
    private static func rateLimitDeadline(_ error: Error) -> Date? {
        guard case SolfegeError.server(429, let envelope, let header) = error else { return nil }
        let seconds = max(header ?? 0, Double(envelope?.error.retryAfterMs ?? 0) / 1000)
        return Date().addingTimeInterval(max(1, seconds))
    }
    // Advisory only: a failed lookup keeps the entry visible, and signup's 403 has the final say.
    func refreshSignupAvailability() async {
        let requested = server
        guard !demo, let base = URL(string: requested), let client = try? HTTPExamAPI(base: base, session: httpSession) else { return }
        let enabled = (try? await client.signupAvailability().signupEnabled) ?? true
        guard !Task.isCancelled, server == requested else { return }
        signupEnabled = enabled
    }
    func openSignup() { signupFieldErrors = []; checkedUsername = nil; loginMessage = nil; showingSignup = true }
    func closeSignup() { signupFieldErrors = []; checkedUsername = nil; showingSignup = false }
    func clearSignupError(_ field: String) { signupFieldErrors.removeAll { $0.field == field } }
    // nil until a check of this username on this server has finished.
    func usernameStatus(_ username: String) -> UsernameStatus? {
        guard let checkedUsername, checkedUsername.server == server, checkedUsername.username == username else { return nil }
        return checkedUsername.status
    }
    // Advisory only: anything but a clear "taken" lets the form go on, and signup's 409 has the final say.
    func checkUsername(_ username: String) async {
        let requested = server
        var status = UsernameStatus.unknown
        if !demo, let base = URL(string: requested), let origin = Origin(base), (usernameCheckDeadlines[origin.key] ?? .distantPast) <= Date(),
           let client = try? HTTPExamAPI(base: base, session: httpSession) {
            do { status = try await client.usernameCheck(username).available ? .available : .taken }
            catch { if let deadline = Self.rateLimitDeadline(error) { usernameCheckDeadlines[origin.key] = deadline } }
        }
        // The form cancels a check when the username changes, so a late answer never replaces a newer one.
        guard !Task.isCancelled, server == requested else { return }
        checkedUsername = (requested, username, status)
    }
    // MARK: Service consents (terms, privacy, optional analytics)

    /// The signup checklist's server items. Empty until loaded; `consentRequirementsLegacy`
    /// means the server predates versioned consents and only takes `age_over_14`.
    @Published private(set) var consentRequirements: [ConsentRequirement] = []
    @Published private(set) var consentRequirementsLegacy = false
    @Published private(set) var consentRequirementsError: String?
    /// Bumped when the server says the published items changed; the signup form reloads them.
    @Published private(set) var consentReloadToken = 0
    /// The signed-in account's choices. Nil for the demo, older servers and while loading.
    @Published private(set) var accountConsents: AccountConsents?
    @Published private(set) var savingConsents = false
    /// An existing account that has not accepted the current required items yet.
    var needsServiceConsent: Bool { accountConsents?.needsRequiredConsent == true && connected && !demo }

    func loadConsentRequirements() async {
        let requested = server
        guard !demo, let base = URL(string: requested), let client = try? HTTPExamAPI(base: base, session: httpSession) else { return }
        consentRequirementsError = nil
        do {
            let value = try await client.consentRequirements()
            guard server == requested else { return }
            consentRequirements = value.items; consentRequirementsLegacy = false
        } catch SolfegeError.server(404, _, _) {
            guard server == requested else { return }
            consentRequirements = []; consentRequirementsLegacy = true
        } catch {
            guard server == requested, !(error is CancellationError) else { return }
            consentRequirementsError = "동의 항목을 불러오지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요."
        }
    }
    func refreshAccountConsents() async {
        guard !demo, let api, let store else { applyTelemetry(nil); return }
        do {
            let value = try await api.accountConsents()
            guard self.store === store else { return }
            applyTelemetry(value)
        } catch {
            // Unknown means off: never collect on a guess. Older servers have no consents.
            guard self.store === store else { return }
            applyTelemetry(nil)
        }
    }
    private func applyTelemetry(_ value: AccountConsents?) {
        accountConsents = value
        Telemetry.apply(enabled: value?.telemetryEnabled == true)
        // Unknown (offline) keeps waiting plays; an explicit refusal drops them, as the server does.
        if let value, let connection = rhythmConnection {
            if value.telemetryEnabled { MinigameUploads.shared.flush(connection) } else { MinigameUploads.shared.discard(connection) }
        }
    }
    @discardableResult func saveConsents(_ choices: [String: ConsentChoice]) async -> Bool {
        guard let api, let store, !savingConsents else { return false }
        savingConsents = true; defer { savingConsents = false }
        do {
            let value = try await api.saveConsents(choices)
            guard self.store === store else { return false }
            applyTelemetry(value); return true
        } catch {
            guard self.store === store else { return false }
            if case SolfegeError.server(409, let envelope?, _) = error, envelope.error.code == "POLICY_VERSION_CHANGED" {
                await refreshAccountConsents()
                self.error = "안내 내용이 바뀌었어요. 바뀐 내용을 확인한 뒤 다시 선택해 주세요."
            } else { report(error) }
            return false
        }
    }
    func setTelemetry(_ accepted: Bool) async {
        guard let item = accountConsents?.telemetry else { return }
        await saveConsents([item.kind: ConsentChoice(version: item.version, accepted: accepted)])
    }

    func signup(username: String, displayName: String, password: String, ageConfirmed: Bool = false, consents: [String: ConsentChoice] = [:]) async {
        guard ageConfirmed else { report(SolfegeError.configuration("이번 베타는 만 14세 이상만 참여할 수 있어요. 연령 확인 항목을 확인해 주세요.")); return }
        guard let base = URL(string: server), let origin = Origin(base) else { report(SolfegeError.configuration("API 주소를 확인해 주세요.")); return }
        if let deadline = signupDeadlines[origin.key], deadline > Date() { signupRetryUntil = deadline; return }
        authentication.cancel(); clearUserState(); demo = false; saveConnection()
        let ticket = authentication.begin(base: base)
        authenticating = true; busyText = "계정을 만드는 중"; signupFieldErrors = []
        defer { if authentication.matches(ticket) { authenticating = false } }
        let retried = uncertainSignup?.origin == origin.key && uncertainSignup?.username == username
        uncertainSignup = (origin.key, username)
        do {
            let client = try HTTPExamAPI(base: base, session: httpSession)
            client.isCurrent = { [weak self] in self?.authentication.matches(ticket) == true }
            let result = try await client.signup(username: username, displayName: displayName, password: password,ageConfirmed:ageConfirmed,consents:consents)
            guard authentication.accept(result.accessToken, for: ticket) else { return }
            // The server stored the form's choices with the account; apply them before any event.
            Telemetry.apply(enabled: consents[ConsentRequirement.telemetryKind]?.accepted == true)
            Telemetry.login(signup: true)
            uncertainSignup = nil; signupDeadlines[origin.key] = nil; signupRetryUntil = nil; showingSignup = false
            try TokenVault.save(result.accessToken, server: base.absoluteString); sessionOnlyToken = nil
            let candidate = try securedAPI(base: base, token: result.accessToken, ticket: ticket)
            try await activateUser(result.user, candidate: candidate, current: { self.authentication.matches(ticket, token: result.accessToken) })
        } catch {
            guard authentication.matches(ticket) else { return }
            signupFailed(error, origin: origin, username: username, retried: retried)
        }
    }
    private func signupFailed(_ error: Error, origin: Origin, username: String, retried: Bool) {
        if let deadline = Self.rateLimitDeadline(error) { signupDeadlines[origin.key] = deadline; signupRetryUntil = deadline }
        // Without a contract error the server may still have created the account.
        guard case SolfegeError.server(let status, let envelope?, _) = error, status < 500 else { report(error); return }
        if !retried { uncertainSignup = nil }
        switch envelope.error.code {
        case "USERNAME_TAKEN" where retried:
            uncertainSignup = nil; loginPrefill = username; showingSignup = false
            self.error = "직전 가입이 이미 완료되었을 수 있어요. 같은 아이디와 비밀번호로 로그인해 보세요."
        case "USERNAME_TAKEN", "VALIDATION_ERROR":
            signupFieldErrors = envelope.error.fields
            if envelope.error.fields.isEmpty { report(error) }
        case "POLICY_VERSION_CHANGED", "SERVICE_CONSENT_REQUIRED":
            // A newer document was published while the form was open, or a required item is missing.
            self.error = envelope.error.code == "POLICY_VERSION_CHANGED"
                ? "약관이나 개인정보 안내가 바뀌었어요. 바뀐 항목을 다시 확인하고 동의해 주세요." : envelope.error.message
            consentReloadToken += 1   // the signup form loads the current items again
        case "SIGNUP_DISABLED":
            signupEnabled = false; showingSignup = false
            self.error = "현재 회원가입을 제공하지 않습니다. 계정이 있다면 로그인해 주세요."
        case "RATE_LIMITED" where retried:
            loginPrefill = username
            let wait = max(1, Int(ceil(signupRetryUntil?.timeIntervalSinceNow ?? 1)))
            self.error = "\(wait)초 후 다시 시도할 수 있어요. 직전 가입이 이미 완료되었을 수 있으니 같은 아이디로 로그인을 먼저 시도해 보세요."
        default: report(error)
        }
    }
    func cancelLogin() {
        sessionOnlyToken = nil
        authentication.cancel(); authenticating = false; clearUserState()
    }
    func switchAccount() {
        // Preserve the server token until a new login replaces it. The new
        // operation generation immediately hides this user's local records.
        cancelLogin()
    }
    func logout() async {
        guard let base = URL(string: server), Origin(base) != nil, let token = authentication.token else { return }
        if !isLocked { saveDrawing(drawing.canvas.drawing) }
        player.invalidateAudio(); drawing.freeze(true)
        operationGeneration = UUID(); busy = false; pollGeneration = UUID()
        logoutNeedsConfirmation = false; logoutFailure = nil; pendingLocalLogout = nil
        let ticket = authentication.begin(base: base)
        authentication.accept(token, for: ticket); authenticating = true; busyText = "로그아웃 중"
        defer { if authentication.matches(ticket) { authenticating = false; drawing.freeze(isLocked) } }
        do {
            let candidate = try securedAPI(base: base, token: token, ticket: ticket)
            api = candidate
            // 401 also confirms that this token can no longer authenticate.
            do { try await candidate.logout() }
            catch SolfegeError.server(401, _, _) { }
            guard authentication.matches(ticket, token: token) else { authenticating = false; return }
            if try TokenVault.read(server: base.absoluteString) == token { try TokenVault.delete(server: base.absoluteString) }
            cancelLogin()
        } catch {
            guard authentication.matches(ticket, token: token) else { return }
            logoutFailure = "서버에서 로그아웃을 확인하지 못했습니다. 기기에서만 로그아웃하면 서버 토큰이 남아 있을 수 있습니다.\n" + error.localizedDescription
            pendingLocalLogout = (base, token, ticket)
            logoutNeedsConfirmation = true
        }
    }
    func localLogout() {
        guard let pending = pendingLocalLogout, authentication.matches(pending.ticket, token: pending.token) else { return }
        do {
            if try TokenVault.read(server: pending.base.absoluteString) == pending.token { try TokenVault.delete(server: pending.base.absoluteString) }
            cancelLogin()
        }
        catch { report(error) }
    }
    func deleteAccount() async {
        guard let base = URL(string: server), Origin(base) != nil, let token = authentication.token else { return }
        let local = store
        player.invalidateAudio(); drawing.freeze(true)
        operationGeneration = UUID(); busy = false; pollGeneration = UUID()
        logoutNeedsConfirmation = false; logoutFailure = nil; pendingLocalLogout = nil
        let ticket = authentication.begin(base: base)
        authentication.accept(token, for: ticket); authenticating = true; busyText = "계정을 삭제하는 중"
        defer { if authentication.matches(ticket) { authenticating = false; drawing.freeze(isLocked) } }
        do {
            let candidate = try securedAPI(base: base, token: token, ticket: ticket)
            let expire = candidate.onUnauthorized
            candidate.onUnauthorized = { [weak self] in
                guard let self, self.authentication.matches(ticket, token: token) else { return }
                expire()
                self.error = "계정이 이미 삭제됐거나 다른 기기에서 로그아웃했을 수 있어요. 같은 아이디로 다시 로그인되면 계정이 남아 있는 거예요."
            }
            api = candidate
            try await candidate.deleteAccount()
            guard authentication.matches(ticket, token: token) else { authenticating = false; return }
            // The account is gone, so local failures must not keep this user signed in.
            var cleaned = true
            do { if try TokenVault.read(server: base.absoluteString) == token { try TokenVault.delete(server: base.absoluteString) } } catch { cleaned = false }
            removeDailyStorage()
            // Remove the records last: leaving the session saves its drawing into this store.
            cancelLogin()
            do { try local?.removeAll() } catch { cleaned = false }
            if !cleaned { self.error = "계정은 삭제했지만 이 기기에 저장된 정보 일부를 지우지 못했어요." }
        } catch {
            guard authentication.matches(ticket, token: token), !(error is CancellationError) else { return }
            if case SolfegeError.server(403, let envelope?, _) = error, envelope.error.code == "ACCOUNT_DELETION_NOT_ALLOWED" {
                self.error = "관리자 계정은 앱에서 삭제할 수 없어요."
            } else {
                self.error = "계정이 삭제됐는지 확인하지 못했어요. 연결을 확인한 뒤 다시 시도해 주세요.\n" + error.localizedDescription
            }
        }
    }
    func setDemoMode(_ enabled: Bool) async {
        guard !busy, enabled != demo else { return }
        if !isLocked { saveDrawing(drawing.canvas.drawing) }
        demo = enabled
        // Persist the actual selection immediately, including when a live
        // connection still needs a server/token. Never keep the old API active.
        UserDefaults.standard.set(enabled,forKey:"sori.demo")
        await connect(destination:.settings)
    }
    // Reconnecting would clear the signed-in state and show the login gate mid-refresh.
    func refreshLibrary(destination: Screen) async {
        guard connected, let api else { await connect(destination:destination); return }
        await run("문제 목록을 불러오는 중") {
            let list = try await PracticeQuestionList.load { try await api.questions(page:$0) }
            self.questions = list.questions; self.page = list.lastPage; self.hasNextPage = false
        }
    }
    func loadMore() async {
        await run("문제 목록을 불러오는 중") {
            guard let api = self.api else { return }
            let value = try await api.questions(page: self.page+1)
            self.questions.append(contentsOf: value.results.filter { q in !self.questions.contains(where: { $0.id == q.id }) })
            self.page += 1; self.hasNextPage = value.next != nil
        }
    }
    func selectVoice(_ id: String) {
        guard instrumentVoices.contains(where: { $0.id == id }), id != selectedVoice else { return }
        player.stopForPreparation(); prepared = false
        selectedVoice = id; player.voiceId = id
        UserDefaults.standard.set(id,forKey:"sori.voice")
    }
    func loadClassical(reset: Bool = false) async {
        await run("클래식 문제를 불러오는 중") {
            guard let api = self.api else { return }
            if self.classicalLoaded && !self.classicalHasNextPage && !reset { return }
            var number = reset ? 1 : self.classicalPage+1
            var collected = reset ? [] : self.classicalQuestions
            while true {
                let value=try await api.classicalQuestions(page:number)
                collected.append(contentsOf:value.results.filter { q in !collected.contains(where: { $0.id == q.id }) })
                if value.next == nil { break }
                guard number<100 else { throw SolfegeError.configuration("클래식 문제 목록을 다시 불러와 주세요.") }
                number+=1
            }
            self.classicalQuestions=collected
            self.classicalPage=number; self.classicalHasNextPage=false; self.classicalLoaded=true
        }
    }
    func choose(_ id: UUID, mode: StudyMode = .exam) async {
        resultFromHistory = false
        await run("문제 안내를 불러오는 중") {
            guard let api = self.api else { return }; let question = try await api.question(id)
            try question.validate(); self.selectedQuestion = question; self.selectedMode = question.collection == "classical" ? .practice : mode; self.screen = .question
        }
    }
    func startRecommendedExam() async {
        resultFromHistory = false
        guard await requireAIConsent(then:.exam) else { return }
        guard !busy, !authenticating else { return }
        if pendingCreation { await recoverPending(); return }
        if let active = history.filter({ $0.blocksNewExam }).last {
            await open(active); return
        }
        // The first Exam of an account opens with the level test instead of the three choices.
        if levelTest?.needsLevelTest ?? true {
            var handled = false
            await run("레벨 테스트를 확인하는 중이에요") {
                guard let api = self.api, let store = self.store else { return }
                let state = try await api.levelTest(); try state.validate()
                guard self.store === store else { throw CancellationError() }
                self.levelTest = state
                guard state.needsLevelTest else { return }
                handled = true; self.selectedMode = .exam; self.levelTestDetail = false
                if let unresolved = state.unresolvedAttemptId { try await self.restoreExam(unresolved) }
                else { self.selectedQuestion = nil; self.screen = .levelTest }
            }
            if handled || levelTest == nil { return }
        }
        if examOffer != nil {
            selectedMode = .exam; selectedQuestion = nil; screen = .examSelection
            if let offer = examOffer { revalidateExamOffer(offer) }
            return
        }
        await run("시험을 불러오는 중이에요") {
            guard let api = self.api, let store = self.store else { return }
            self.selectedMode = .exam; self.screen = .recommendingExam
            let offer = try await api.examRecommendations(); try offer.validate()
            guard self.store === store, self.screen == .recommendingExam else { return }
            if let active = offer.activeAttemptId {
                try await self.restoreExam(active)
            } else {
                try self.store?.saveExamOffer(offer)
                self.examOffer = offer; self.selectedQuestion = nil; self.recommendedExam = nil; self.screen = .examSelection
            }
        }
        if screen == .recommendingExam { screen = .main }
    }
    private func revalidateExamOffer(_ cached: ExamOffer) {
        guard let api, let store else { return }
        Task {
            do {
                let fresh = try await api.examRecommendations(); try fresh.validate()
                guard self.store === store, self.screen == .examSelection, !self.busy,
                      self.examOffer?.id == cached.id else { return }
                if let active = fresh.activeAttemptId {
                    await self.run("진행 중인 시험을 불러오는 중") { try await self.restoreExam(active) }
                } else { try store.saveExamOffer(fresh); self.examOffer = fresh }
            } catch {
                // Keep the already-visible offer on a transient network failure.
                // Selection still goes through the server's single-active-exam check.
            }
        }
    }
    func chooseExam(_ choice: ExamChoice) async {
        guard let id = choice.questionId else { return }
        if pendingCreation { await recoverPending(); return }
        if let active = history.filter({ $0.blocksNewExam }).last { await open(active); return }
        await run("시험을 준비하는 중이에요") {
            guard let api = self.api, let store = self.store else { return }
            let question = try await api.question(id); try question.validate()
            guard self.store === store else { throw CancellationError() }
            guard question.version == choice.questionVersion,
                  let score = question.difficultyScore, let offeredScore = choice.difficultyScore,
                  abs(score-offeredScore) < 0.00001 else {
                self.examOffer = nil
                try self.store?.saveExamOffer(nil)
                throw SolfegeError.transport("시험 정보가 변경되었어요. 문제를 다시 추천받아 주세요.")
            }
            self.recommendedExam = question; self.selectedQuestion = question
            self.selectedMode = .exam
            do {
                let record = try await self.createSelectedAttempt()
                Telemetry.log(.examOffer, ["action": "accepted", "category": choice.category])
                self.selectedQuestion = record.attempt.question; self.screen = .question
            } catch let error as SolfegeError where ["EXAM_ALREADY_ACTIVE","EXAM_QUESTION_ALREADY_SEEN"].contains(error.code ?? "") {
                try await self.reconcileExamSelection()
            }
        }
    }
    // MARK: Level test

    /// Starts the next stage: the server fixes the question, then the usual intro screen opens.
    func startLevelTestStage() async {
        guard await requireAIConsent(then:.levelTest) else { return }
        if pendingCreation { await recoverPending(); return }
        await run("레벨 테스트 문제를 준비하는 중이에요") {
            guard let api = self.api, let store = self.store else { return }
            let next = try await api.levelTestNext(); try next.validate()
            let question = try await api.question(next.questionId); try question.validate()
            guard self.store === store else { throw CancellationError() }
            guard question.version == next.questionVersion else {
                throw SolfegeError.transport("레벨 테스트 문제가 바뀌었어요. 다시 시작해 주세요.")
            }
            self.selectedQuestion = question; self.selectedMode = .exam; self.levelTestDetail = false
            do {
                let record = try await self.createSelectedAttempt(levelTestStage:next.stage)
                Telemetry.log(.levelTestStage, ["stage": next.stage, "action": "start"])
                self.selectedQuestion = record.attempt.question; self.screen = .question
            } catch let error as SolfegeError where ["LEVEL_TEST_QUESTION_MISMATCH","LEVEL_TEST_STAGE_UNAVAILABLE"].contains(error.code ?? "") {
                self.levelTest = try await api.levelTest(); try self.levelTest?.validate()
                self.screen = .levelTest
                throw error
            }
        }
    }
    func finishLevelTest() async {
        await run("첫 레이팅을 정하는 중이에요") {
            guard let api = self.api, let store = self.store else { return }
            let state = try await api.finishLevelTest(); try state.validate()
            guard self.store === store else { throw CancellationError() }
            self.examOffer = nil; try store.saveExamOffer(nil)
            Telemetry.log(.levelTestStage, ["stage": state.stages.count, "action": "complete"])
            self.levelTest = state; self.levelTestDetail = false; self.screen = .levelTest
        }
    }
    func skipLevelTest() async {
        var skipped = false
        await run("레벨 테스트를 건너뛰는 중이에요") {
            guard let api = self.api, let store = self.store else { return }
            let state = try await api.skipLevelTest(); try state.validate()
            guard self.store === store else { throw CancellationError() }
            self.examOffer = nil; try store.saveExamOffer(nil)
            Telemetry.log(.levelTestStage, ["stage": 0, "action": "skip"])
            self.levelTest = state; skipped = true
        }
        if skipped { await startRecommendedExam() }
    }
    func refreshLevelTest() async {
        guard let api, let store else { return }
        do {
            let state = try await api.levelTest(); try state.validate()
            guard self.store === store else { return }
            levelTest = state
        } catch { report(error) }
    }
    /// Waits for the current stage's AI grade, then reloads the server's level test progress.
    func pollLevelTest() async {
        guard screen == .levelTest, session?.attempt.levelTestStage != nil else { return }
        await poll()
        guard screen == .levelTest, let record = session, record.attempt.levelTestStage != nil,
              record.grading?.status == "completed",
              levelTest?.stages.first(where: { $0.attemptId == record.id })?.grade == nil else { return }
        await refreshLevelTest()
    }
    /// Opens the regular Exam result for the latest stage.
    func openLevelTestResult() async {
        guard let id = levelTest?.stages.last?.attemptId else { return }
        levelTestDetail = true
        if let record = session, record.id == id, record.grading?.status == "completed" { screen = .result; return }
        if let record = history.first(where: { $0.id == id }) { await open(record) }
        else {
            await run("채점 결과를 불러오는 중이에요") { try await self.restoreExam(id) }
        }
        if screen != .result { levelTestDetail = false }
    }
    private func reconcileExamSelection() async throws {
        // The server has definitively rejected this creation. Another device may
        // have selected or completed the question while our old offer was visible.
        guard let api, let store else { return }
        let current = try await api.examRecommendations(); try current.validate()
        guard self.store === store else { throw CancellationError() }
        try store.savePending(nil); try store.saveExamOffer(nil); examOffer = nil
        if let active = current.activeAttemptId { try await restoreExam(active) }
        else {
            try store.saveExamOffer(current); examOffer = current
            selectedMode = .exam; selectedQuestion = nil; screen = .examSelection
        }
    }
    private func restoreExam(_ id: UUID) async throws {
        guard let api, let store else { return }
        let attempt = try await api.attempt(id)
        guard self.store === store else { throw CancellationError() }
        var record = SessionRecord(attempt:attempt)
        if store.exists("session.json",id:id) { record = try store.load(id) }
        record.attempt = attempt
        // A never-started exam has no handwriting yet. Never invent missing in-progress strokes.
        if attempt.status == "ready", !store.exists("drawing.pkdrawing",id:id) {
            try store.write(PKDrawing().dataRepresentation(),name:"drawing.pkdrawing",id:id)
        }
        try persist(record); try await presentExam(record)
    }
    private func presentExam(_ record: SessionRecord) async throws {
        if record.attempt.studyMode == .exam, record.attempt.status == "ready" {
            player.stopForPreparation(); prepared = false
            selectedMode = .exam; selectedQuestion = record.attempt.question; screen = .question
        } else { try await activate(record) }
    }
    func persistRecord(_ record: SessionRecord) throws { try persist(record) }
    private func persist(_ record: SessionRecord) throws {
        guard let store else { throw SolfegeError.storage("로컬 저장소가 준비되지 않았습니다.") }
        try store.save(record); self.session = record; history = try store.all()
        if record.id == practiceResumeId, !record.canResumePractice {
            try store.savePracticeResume(nil); practiceResumeId = nil
        }
    }
    func begin() async {
        resultFromHistory = false
        await run("새 연습을 준비하는 중") {
            if self.selectedMode == .exam, let selected = self.selectedQuestion,
               let record = self.history.first(where: {
                   $0.attempt.studyMode == .exam && $0.attempt.question.id == selected.id &&
                       ($0.blocksNewExam || $0.attempt.status != "submitted")
               }) {
                guard let api = self.api else { return }
                var current = record; current.attempt = try await api.attempt(record.id)
                try self.persist(current); try await self.activate(current); return
            }
            let record = try await self.createSelectedAttempt()
            try await self.activate(record)
        }
    }
    private func createSelectedAttempt(levelTestStage: Int? = nil) async throws -> SessionRecord {
        guard let api = self.api, let store = self.store, let selected = self.selectedQuestion else { throw SolfegeError.storage("선택한 문제를 먼저 확인해 주세요.") }
        var stale = try store.pending()
        // Practice is never resumed, so another question's unconfirmed Practice creation is dropped.
        if let old = stale, old.studyMode == .practice, old.question.id != selected.id || self.selectedMode != .practice {
            try store.savePending(nil); stale = nil
        }
        var pending = stale ?? PendingCreation(question: selected, key: UUID(), mode:self.selectedMode, levelTestStage:levelTestStage)
        guard pending.question.id == selected.id, pending.studyMode == self.selectedMode else {
            throw SolfegeError.storage("이전 문제의 생성 요청을 먼저 복구해 주세요. 연습 기록과 필기는 보관되어 있습니다.")
        }
        try store.savePending(pending)
        let attempt: Attempt
        do { attempt = try await api.createAttempt(question: pending.question, mode:pending.studyMode, key: pending.key, levelTestStage:pending.levelTestStage) }
        catch let error as SolfegeError where pending.levelTestStage != nil &&
                ["QUESTION_VERSION_MISMATCH","LEVEL_TEST_QUESTION_MISMATCH","LEVEL_TEST_STAGE_UNAVAILABLE"].contains(error.code ?? "") {
            // The server fixes each stage's question; a stale request is dropped and the stage is asked for again.
            try store.savePending(nil); throw error
        }
        catch let error as SolfegeError where error.code == "QUESTION_VERSION_MISMATCH" {
            let fresh = try await api.question(pending.question.id); try fresh.validate()
            pending = PendingCreation(question: fresh, key: UUID(), mode:pending.studyMode); try store.savePending(pending)
            attempt = try await api.createAttempt(question: fresh, mode:pending.studyMode, key: pending.key)
        }
        guard self.store === store else { throw CancellationError() }
        guard attempt.studyMode == pending.studyMode, attempt.question.id == pending.question.id, attempt.question.version == pending.question.version else {
            throw SolfegeError.transport("생성된 문제의 모드가 요청과 다릅니다. 앱과 서버의 버전을 확인해 주세요.")
        }
        var record = SessionRecord(attempt: attempt)
        if store.exists("session.json", id: attempt.id) { record = try store.load(attempt.id); record.attempt = attempt }
        else { try store.write(PKDrawing().dataRepresentation(), name: "drawing.pkdrawing", id: attempt.id) }
        try self.persist(record); try store.savePending(nil)
        if pending.studyMode == .exam { self.recommendedExam = nil; self.examOffer = nil; try store.saveExamOffer(nil) }
        return record
    }
    func recoverPending() async {
        await run("선택한 문제를 확인하는 중") {
            guard let pending = try self.store?.pending() else { return }
            self.selectedQuestion = pending.question; self.selectedMode = pending.studyMode
            do {
                let record = try await self.createSelectedAttempt()
                try await self.presentExam(record)
            } catch let error as SolfegeError where ["EXAM_ALREADY_ACTIVE","EXAM_QUESTION_ALREADY_SEEN"].contains(error.code ?? "") {
                try await self.reconcileExamSelection()
            }
        }
    }
    func open(_ record: SessionRecord) async {
        await run("저장한 연습을 복구하는 중") {
            guard let api = self.api, let store = self.store else { return }
            var current = try store.load(record.id)
            guard self.canOpenHistoryRecord(current) ||
                    (self.session?.id == current.id && (self.screen == .exam || self.screen == .result)) else {
                throw SolfegeError.configuration("새 연습으로 교체된 문제예요. Practice에서 풀던 문제를 이어서 할 수 있어요.")
            }
            current.attempt = try await api.attempt(record.id)
            guard self.store === store else { throw CancellationError() }
            try self.persist(current); try await self.presentExam(current)
        }
    }
    private func resultScreen(for record: SessionRecord) -> Screen {
        record.attempt.levelTestStage != nil && !levelTestDetail ? .levelTest : .result
    }
    private func activate(_ record: SessionRecord) async throws {
        selectedQuestion = record.attempt.question
        selectedMode = record.attempt.studyMode
        if record.attempt.question.collection == "classical" { selectedComposer = record.attempt.question.composer }
        else { selectedPracticeLevel = record.attempt.question.practiceLevel }
        player.stopForPreparation(); prepared = false; drawingMissing = false; saveFailed = false; mainScore = nil; submittedImage = nil; template = nil; correctScoreImage = nil; correctScoreError = nil; waitingSince = nil
        guard let store else { return }
        clock.sync(record.attempt)
        switch record.attempt.status {
        case "ready", "in_progress":
            screen = .exam
            if store.exists("drawing.pkdrawing", id: record.id) { drawing.load(try PKDrawing(data: store.read("drawing.pkdrawing", id: record.id))) }
            else { drawingMissing = true; drawing.load(PKDrawing()) }
            lastStrokeCount = drawing.canvas.drawing.strokes.count
            drawing.freeze(isLocked)
            try await prepareAssets()
        case "submitted": screen = resultScreen(for:record); drawing.freeze(true); try await loadResult()
        default: throw SolfegeError.unsupported("지원하지 않는 응시 상태입니다: \(record.attempt.status)")
        }
    }
    private func cached(_ name: String, url: URL, authenticated: Bool, sha: String, limit: Int, id: UUID) async throws -> Data {
        guard let store, let api else { throw SolfegeError.storage("저장소가 준비되지 않았습니다.") }
        let shared = try? ImmutableContentCache(scope:api.scope)
        if store.exists(name, id: id) {
            let data = try store.read(name, id: id)
            if data.count <= limit, data.sha256 == sha { try? shared?.store(data,sha:sha); return data }
        }
        let data: Data
        if let shared, let hit = try? shared.read(sha:sha,limit:limit) { data = hit }
        else { data = try await api.asset(url, authenticated: authenticated, limit: limit) }
        guard data.sha256 == sha else { throw SolfegeError.invalidScore("SCORE_HASH_MISMATCH: \(name) 파일의 해시가 다릅니다.") }
        try? shared?.store(data,sha:sha)
        try store.write(data, name: name, id: id); return data
    }
    private func prepareAssets() async throws {
        guard let record = session else { return }
        // Response time from choosing a question to playable score and piano.
        Telemetry.beginTrace("question_prepare"); var outcome = "failed"
        defer { Telemetry.endTrace("question_prepare", outcome: outcome) }
        let q = record.attempt.question, plan = record.attempt.playbackPlan
        try q.validate(); try plan.validate()
        let imageData = try await cached("template.png", url: q.sheetLayout.templatePngUrl, authenticated: false, sha: q.sheetLayout.templateSha256, limit: 10_485_760, id: record.id)
        let mainData = try await cached("main.mxl", url: q.scoreAssets.main.url, authenticated: true, sha: q.scoreAssets.main.sha256, limit: 1_048_576, id: record.id)
        let scaleData = try await cached("scale.mxl", url: q.scoreAssets.scale.url, authenticated: true, sha: q.scoreAssets.scale.sha256, limit: 1_048_576, id: record.id)
        let main = try MusicXMLParser.parseMXL(mainData, asset: q.scoreAssets.main)
        let scale = try MusicXMLParser.parseMXL(scaleData, asset: q.scoreAssets.scale)
        guard main.timeSignature == q.timeSignature, scale.timeSignature == q.timeSignature,
              main.keySignature == q.keySignature,
              scale.keySignature.fifths == q.keySignature.fifths,
              q.keySignature.mode == "unspecified" || scale.keySignature == q.keySignature
        else { throw SolfegeError.invalidScore("문제 안내·선율·음계의 조성이나 박자가 다릅니다.") }
        self.template = try AnswerExporter.validateTemplate(imageData, layout: q.sheetLayout); self.mainScore = main
        try player.prepare(main: main, scale: scale, plan: plan); player.restore(record.cursor)
        self.prepared = true; outcome = "ready"
    }
    func retryPrepare() async { await run("악보와 피아노를 준비하는 중") { try await self.prepareAssets() } }
    func start() async {
        guard !writingTutorialOpen else { return }
        await run("연습을 시작하는 중") {
            guard self.prepared, let api = self.api, let store = self.store, var record = self.session else { return }
            record.attempt = try await api.start(record.id)
            Telemetry.log(record.attempt.studyMode == .practice ? .practiceStart : .examStart)
            guard self.store === store else { throw CancellationError() }
            if record.attempt.studyMode == .practice {
                // Browsing and preparation leave the previous slot intact. Replace
                // it only after the server acknowledges that the new practice began.
                if let old = self.practiceResumeId, old != record.id { self.dropPracticeFiles(old, store: store) }
                try store.savePracticeResume(record.id); self.practiceResumeId = record.id
            }
            self.clock.sync(record.attempt); try self.persist(record)
            self.drawing.freeze(self.isLocked); self.player.resume()
            self.updateWritingTime()
        }
    }
    func openWritingTutorial() {
        guard !writingTutorialOpen, screen == .exam, prepared, let record = session,
              ["ready", "in_progress"].contains(record.attempt.status), !record.frozen else { return }
        tutorialAttemptId = record.id
        tutorialWasPlaying = player.isPlaying
        player.suspendForTutorial()
        clock.pause()
        drawing.freeze(true)
        writingTutorialOpen = true
        updateWritingTime()
        countForAttempt { $0.tutorialOpenCount += 1 }
    }
    func closeWritingTutorial(resumePlayback: Bool = true) {
        guard writingTutorialOpen else { return }
        let sameAttempt = tutorialAttemptId == session?.id
        let resume = resumePlayback && sameAttempt && tutorialWasPlaying && foreground &&
            screen == .exam && !isLocked && !busy
        writingTutorialOpen = false; tutorialAttemptId = nil; tutorialWasPlaying = false
        clock.resume()
        drawing.freeze(isLocked)
        player.finishTutorial(resumePlayback: resume)
        updateWritingTime()
    }
    func saveDrawing(_ value: PKDrawing) {
        guard !isLocked, var record = session, let store else { return }
        do {
            try store.write(value.dataRepresentation(), name: "drawing.pkdrawing", id: record.id)
            record.hasDrawing = !value.strokes.isEmpty
            if record.attempt.status == "in_progress" {
                var stats = record.clientStats ?? ClientStats()
                stats.countStrokes(from: lastStrokeCount, to: value.strokes.count); record.clientStats = stats
            }
            lastStrokeCount = value.strokes.count
            try persist(record)
        } catch {
            saveFailed = true; drawing.freeze(true); player.pause(); self.error = "필기를 저장하지 못해 편집을 잠시 멈췄습니다. 저장 재시도로 복구해 주세요.\n" + error.localizedDescription
        }
    }
    func retryDrawingSave() {
        guard let store, var record = session else { return }
        do { try store.write(drawing.canvas.drawing.dataRepresentation(), name: "drawing.pkdrawing", id: record.id); record.hasDrawing = !drawing.canvas.drawing.strokes.isEmpty; try persist(record); saveFailed = false; drawing.freeze(isLocked) } catch { report(error) }
    }
    func submit() async {
        if session?.attempt.studyMode == .exam, !(await requireAIConsent(then:.submit)) { return }
        guard !writingTutorialOpen else { return }
        await run("답안을 안전하게 제출하는 중") {
            self.updateWritingTime(stopping: true)
            guard let api = self.api, let store = self.store, var record = self.session else { return }
            var step = "reconcile"
            do {
            self.player.invalidateAudio(); self.drawing.freeze(true)
            // Reconcile before any write: a timed-out submit may already have committed.
            record.attempt = try await api.attempt(record.id); try self.persist(record)
            if record.attempt.status == "submitted" { self.screen = self.resultScreen(for:record); try await self.loadResult(); return }
            guard record.attempt.status == "in_progress", !self.drawingMissing, !self.saveFailed else { throw SolfegeError.storage("필기 원본과 응시 상태를 먼저 복구해 주세요.") }
            if !record.frozen {
                step = "save"
                guard let template = self.template else { throw SolfegeError.storage("오선 템플릿이 준비되지 않았습니다.") }
                try store.write(self.drawing.canvas.drawing.dataRepresentation(), name: "drawing.pkdrawing", id: record.id)
                let png = try AnswerExporter.png(template: template, drawing: self.drawing.canvas.drawing, layout: record.attempt.question.sheetLayout)
                try store.write(png, name: "submission.png", id: record.id)
                record.clientAnswerId = UUID(); record.uploadKey = UUID(); record.submitKey = UUID(); record.frozen = true
                try self.persist(record)
            }
            let png = try store.read("submission.png", id: record.id)
            guard let client = record.clientAnswerId, let uploadKey = record.uploadKey, let submitKey = record.submitKey else { throw SolfegeError.storage("제출 복구 정보가 손상되었습니다.") }
            if record.uploaded == nil {
                step = "upload"
                let answer = try await api.upload(record.id, png: png, clientId: client, layout: record.attempt.question.sheetLayout.id, key: uploadKey)
                guard answer.attemptId == record.id, answer.clientAnswerId == client, answer.sha256 == png.sha256, answer.sizeBytes == png.count,
                      answer.imageWidth == 2660, answer.imageHeight == 1692, answer.answerFormatVersion == 1,
                      answer.sheetLayoutId == record.attempt.question.sheetLayout.id, answer.contentType == "image/png" else { throw SolfegeError.transport("서버의 업로드 영수증이 제출 파일과 다릅니다.") }
                record.uploaded = answer; try self.persist(record)
            }
            guard let answer = record.uploaded else { return }
            step = "submit"
            if record.attempt.studyMode == .practice {
                let review = try await api.submitPractice(record.id,answerId:answer.id,key:submitKey,clientStats:Telemetry.allowed ? record.clientStats : nil)
                try review.validate(attemptId:record.id,answerId:answer.id,measureCount:record.attempt.question.measureCount)
                record.selfAssessment = review; record.grading = nil
                Telemetry.log(.answerSubmit, ["mode": "practice"])
            } else {
                let grading = try await api.submit(record.id, answerId: answer.id, key: submitKey, clientStats: Telemetry.allowed ? record.clientStats : nil)
                guard grading.attemptId == record.id, grading.answerId == answer.id else { throw SolfegeError.transport("제출 결과의 답안 ID가 다릅니다.") }
                record.grading = grading
                if record.attempt.levelTestStage == nil, record.resultViewed == nil { record.resultViewed = false }
                Telemetry.log(.answerSubmit, ["mode": "exam"])
                if let stage = record.attempt.levelTestStage { Telemetry.log(.levelTestStage, ["stage": stage.stage, "action": "finish"]) }
                // Response time of AI grading, from submission until a final result is seen.
                Telemetry.beginTrace("grading_wait", key: "grading_wait:" + record.id.uuidString)
            }
            step = "result"
            record.attempt = try await api.attempt(record.id); try self.persist(record)
            self.screen = self.resultScreen(for:record); self.waitingSince = Date(); try await self.loadResult()
            } catch {
                if !(error is CancellationError) {
                    Telemetry.log(.submitFailed, ["mode": record.attempt.studyMode.rawValue, "step": step, "code": TelemetryLabel.errorCode(error)])
                }
                throw error
            }
        }
        drawing.freeze(isLocked)
        updateWritingTime()
    }
    private func acknowledgeResult(_ id: UUID, jobId: UUID) {
        guard let api, let store else { return }
        Task {
            // A failure leaves the server's copy unseen; recommendations bring the result back.
            guard let receipt = try? await api.acknowledgeExamResult(id, jobId: jobId), self.store === store,
                  var record = self.history.first(where: { $0.id == id }) else { return }
            record.attempt.examResultViewedAt = receipt.viewedAt
            try? store.save(record); self.history = (try? store.all()) ?? self.history
            if self.session?.id == id { self.session?.attempt.examResultViewedAt = receipt.viewedAt }
            await self.refreshExamProgress()
        }
    }
    /// The server's view of an unfinished Exam, so another device's exam shows as in progress.
    @Published private(set) var examProgress: ExamProgress?
    func refreshExamProgress() async {
        guard !demo, let api, let store else { return }
        guard let value = try? await api.examProgress(), self.store === store else { return }
        examProgress = value
    }
    private func loadResult() async throws {
        guard let api, let store, var record = session else { return }
        guard let answerId = record.attempt.submittedAnswerId else { throw SolfegeError.transport("제출한 답안이 없습니다.") }
        if record.attempt.studyMode == .practice {
            let review = try await api.practiceAssessment(record.id)
            try review.validate(attemptId:record.id,answerId:answerId,measureCount:record.attempt.question.measureCount)
            guard review.featureAnalysisId == record.attempt.featureAnalysisId else { throw SolfegeError.transport("문제 분석 버전이 응시와 다릅니다.") }
            record.selfAssessment = review; record.grading = nil; waitingSince = nil
        } else {
            let grading = try await api.result(record.id)
            guard self.store === store, self.session?.id == record.id else { throw CancellationError() }
            guard grading.attemptId == record.id, grading.answerId == answerId else { throw SolfegeError.transport("결과가 제출한 답안과 일치하지 않습니다.") }
            record.grading = grading
            if !grading.isPending { Telemetry.endTrace("grading_wait:" + record.id.uuidString, outcome: grading.status) }
            if grading.status == "completed", let change = grading.ratingChange,
               let offer = self.examOffer, offer.rating.completed <= change.completedBefore {
                // No new offer is fetched until the user explicitly asks for another exam.
                self.examOffer = nil; try store.saveExamOffer(nil)
            }
            if grading.isPending && waitingSince == nil { waitingSince = Date() }
            if grading.status == "completed", record.resultViewed != true || record.attempt.examResultViewedAt == nil,
               screen == .result, foreground {
                // The completed result is on screen now; only then does it join History. Level-test
                // results are acknowledged too. Polling or loading in the background never counts.
                record.resultViewed = true
                acknowledgeResult(record.id, jobId: grading.jobId)
            }
        }
        try persist(record)
        if let answer = [record.uploaded, record.attempt.latestAnswer].compactMap({ $0 }).first(where: { $0.id == answerId }) {
            for name in ["submitted.png","submission.png"] where submittedImage == nil && store.exists(name,id:record.id) {
                let data = try store.read(name,id:record.id)
                if data.sha256 == answer.sha256 { submittedImage = UIImage(data:data) }
            }
            if submittedImage == nil {
                let data = try await api.answerImage(answer)
                guard self.store === store, self.session?.id == record.id else { throw CancellationError() }
                guard data.sha256 == answer.sha256, data.count == answer.sizeBytes, let image = UIImage(data: data), image.cgImage?.width == 2660, image.cgImage?.height == 1692 else { throw SolfegeError.transport("제출 이미지의 해시·크기가 일치하지 않습니다.") }
                try store.write(data, name: "submitted.png", id: record.id); submittedImage = image
            }
        } else {
            // latest_answer is not necessarily the submitted answer: address the pinned answer directly.
            if let id = record.attempt.submittedAnswerId {
                let url = record.attempt.question.scoreAssets.main.url
                guard let base = URLComponents(url: url, resolvingAgainstBaseURL: false), let scheme = base.scheme, let host = base.host else { throw SolfegeError.transport("이미지 주소 오류") }
                var components = URLComponents(); components.scheme = scheme; components.host = host; components.port = base.port
                components.path = "/api/v1/attempts/\(record.id.uuidString.lowercased())/answers/\(id.uuidString.lowercased())/image/"
                let bytes = try await api.asset(components.url!, authenticated: true, limit: 10_485_760)
                guard self.store === store, self.session?.id == record.id else { throw CancellationError() }
                guard let image = UIImage(data: bytes), image.cgImage?.width == 2660, image.cgImage?.height == 1692 else { throw SolfegeError.transport("제출 이미지 형식 오류") }; submittedImage = image
            }
        }
        await loadReferenceImage()
        guard self.store === store, self.session?.id == record.id else { throw CancellationError() }
        if mainScore == nil {
            let asset = record.attempt.question.scoreAssets.main
            let data = try await cached("main.mxl", url: asset.url, authenticated: true, sha: asset.sha256, limit: 1_048_576, id: record.id)
            guard self.store === store, self.session?.id == record.id else { throw CancellationError() }
            mainScore = try MusicXMLParser.parseMXL(data, asset: asset)
        }
    }
    private func loadReferenceImage() async {
        guard correctScoreImage == nil, let record = session, let asset = record.attempt.question.correctScore else { return }
        do {
            guard asset.contentType == "image/png", asset.sizeBytes > 0, asset.sizeBytes <= 2_097_152,
                  asset.pixelWidth > 0, asset.pixelWidth <= 4096, asset.pixelHeight > 0, asset.pixelHeight <= 2048 else { throw SolfegeError.invalidScore("정답 이미지 규격을 확인해 주세요.") }
            if let geometry = asset.geometry, !geometry.isValid { throw SolfegeError.invalidScore("정답 악보의 마디 위치를 확인해 주세요.") }
            let data = try await cached("correct-score.png", url:asset.url, authenticated:true, sha:asset.sha256, limit:2_097_152, id:record.id)
            guard data.count == asset.sizeBytes, let image = UIImage(data:data), image.cgImage?.width == asset.pixelWidth,
                  image.cgImage?.height == asset.pixelHeight else { throw SolfegeError.invalidScore("정답 이미지의 크기가 일치하지 않습니다.") }
            guard session?.id == record.id else { return }
            correctScoreImage = image; correctScoreError = nil
        } catch { if session?.id == record.id { correctScoreError = error.localizedDescription } }
    }
    func refreshResult() async { await run("결과를 확인하는 중") { try await self.loadResult() }; pollGeneration = UUID() }
    func saveFeedbackRating(jobId: UUID, feedbackId: String, stars: Int, reason: String) async throws -> FeedbackRatingState {
        guard let api, let store, let record = session, let grading = record.grading,
              grading.jobId == jobId, grading.status == "completed", grading.feedbackRating?.enabled == true,
              grading.feedbackRating?.feedbackId == feedbackId else { throw SolfegeError.configuration("평가할 채점 결과를 다시 확인해 주세요.") }
        let result = try await api.saveFeedbackRating(record.id, request:FeedbackRatingWrite(jobId:jobId,feedbackId:feedbackId,stars:stars,reason:reason))
        guard self.store === store, var current = session, current.id == record.id, current.grading?.jobId == jobId else { throw CancellationError() }
        current.grading?.feedbackRating = result
        try persist(current)
        return result
    }
    func poll() async {
        while !Task.isCancelled, foreground, screen == .result || screen == .levelTest, session?.attempt.studyMode == .exam, session?.grading?.isPending == true {
            do {
                let ms = max(500, session?.grading?.pollAfterMs ?? 2000)
                try await Task.sleep(for: .milliseconds(ms)); try Task.checkCancellation()
                guard foreground, screen == .result || screen == .levelTest else { return }
                try await loadResult()
            } catch is CancellationError { return }
            catch { report(error); return }
        }
    }
    func retryGrading() async {
        guard await requireAIConsent(then:.retry) else { return }
        await run("채점을 다시 요청하는 중") {
            guard let api = self.api, var record = self.session, record.attempt.studyMode == .exam, record.grading?.canRetry == true else { return }
            if record.gradingRetryKey == nil { record.gradingRetryKey = UUID(); try self.persist(record) }
            do {
                let grading = try await api.retryGrading(record.id, key: record.gradingRetryKey!)
                record.grading = grading; record.gradingRetryKey = nil; try self.persist(record)
                Telemetry.beginTrace("grading_wait", key: "grading_wait:" + record.id.uuidString)
            } catch let error as SolfegeError where ["GRADING_IN_PROGRESS", "GRADING_NOT_RETRYABLE"].contains(error.code ?? "") {
                record.gradingRetryKey = nil; try self.persist(record); try await self.loadResult()
            }
            self.waitingSince = Date(); self.pollGeneration = UUID()
        }
    }
    func togglePracticeError(measure: Int, type: SelfAssessmentErrorType) {
        guard !resultIsReadOnly, !busy, var record = session, record.attempt.studyMode == .practice, record.selfAssessmentSave == nil,
              record.attempt.status == "submitted", let review = record.selfAssessment else { return }
        do {
            record.practiceEdits = try SelfAssessmentEdits.toggling(practiceErrors,measure:measure,type:type,measureCount:record.attempt.question.measureCount)
            record.practiceBaseRevision = record.practiceBaseRevision ?? review.revision
            try persist(record)
        } catch { report(error) }
    }
    func savePracticeAssessment(completed: Bool) async {
        guard !resultIsReadOnly else { return }
        await run("자기채점 기록을 저장하는 중") {
            guard let api = self.api, var record = self.session, record.attempt.studyMode == .practice,
                  let review = record.selfAssessment, let answerId = record.attempt.submittedAnswerId else { return }
            guard self.practiceComparisonReady else { throw SolfegeError.configuration("정답과 내 악보를 불러온 뒤 채점을 완료해 주세요.") }
            if record.selfAssessmentSave == nil {
                guard !self.practiceHasConflict else { throw SolfegeError.configuration("변경된 채점 기록을 먼저 확인해 주세요.") }
                let request = SelfAssessmentWrite(expectedRevision:record.practiceBaseRevision ?? review.revision,
                    errors:try SelfAssessmentEdits.normalized(self.practiceErrors,measureCount:record.attempt.question.measureCount),completed:completed)
                record.practiceBaseRevision = request.expectedRevision
                record.practiceEdits = request.errors
                record.selfAssessmentSave = PendingSelfAssessment(key:UUID(),request:request)
                try self.persist(record)
            }
            guard let pending = record.selfAssessmentSave else { return }
            do {
                let saved = try await api.saveSelfAssessment(record.id,request:pending.request,key:pending.key)
                try saved.validate(attemptId:record.id,answerId:answerId,measureCount:record.attempt.question.measureCount)
                guard saved.revision == pending.request.expectedRevision+1, saved.featureAnalysisId == record.attempt.featureAnalysisId,
                      saved.errors == pending.request.errors, saved.isCompleted == pending.request.completed else {
                    throw SolfegeError.transport("저장된 자기채점 버전이 요청과 다릅니다.")
                }
                record.selfAssessment = saved; record.selfAssessmentSave = nil
                record.practiceEdits = nil; record.practiceBaseRevision = nil
                try self.persist(record)
                if saved.isCompleted, let index = self.questions.firstIndex(where: { $0.id == record.attempt.question.id }) {
                    self.questions[index].practiceCompleted = true
                }
            } catch let error as SolfegeError where error.code == "SELF_ASSESSMENT_REVISION_CONFLICT" {
                let latest = try await api.practiceAssessment(record.id)
                try latest.validate(attemptId:record.id,answerId:answerId,measureCount:record.attempt.question.measureCount)
                record.selfAssessment = latest; record.selfAssessmentSave = nil
                try self.persist(record)
                throw error
            }
        }
    }
    func useServerPracticeAssessment() {
        guard !busy, var record = session, record.selfAssessmentSave == nil else { return }
        record.practiceEdits = nil; record.practiceBaseRevision = nil
        do { try persist(record) } catch { report(error) }
    }
    @discardableResult func finishPracticeAssessment() async -> Bool {
        guard !resultIsReadOnly, !busy, let id = session?.id, session?.attempt.studyMode == .practice, !practiceHasConflict else { return false }
        let dailyIndex = resultFromHistory ? nil : dailyPracticeItem?.id
        if session?.selfAssessment?.isCompleted != true || session?.practiceEdits != nil || session?.selfAssessmentSave != nil {
            await savePracticeAssessment(completed:true)
            // First reconcile an interrupted temporary-save operation using its
            // original key and body, then issue a separate completion request.
            if session?.id == id, session?.selfAssessment?.isCompleted != true,
               session?.selfAssessmentSave == nil, !practiceHasConflict, error == nil {
                await savePracticeAssessment(completed:true)
            }
        }
        // S14 presents explicit keep-local/use-server actions for this state.
        if practiceHasConflict { error = nil; return false }
        guard session?.id == id, session?.selfAssessment?.isCompleted == true,
              session?.practiceEdits == nil, session?.selfAssessmentSave == nil else { return false }
        releaseCompletedContent()
        if let dailyIndex { completeDailyItem(dailyIndex); exitDailyItem() }
        else { navigate(resultLibraryScreen) }
        return true
    }
    /// True when leaving the Practice result now would discard an unfinished self-assessment.
    var practiceReviewNeedsExitConfirmation: Bool {
        !resultIsReadOnly && session?.attempt.studyMode == .practice && session?.selfAssessment?.isCompleted != true
    }
    func leavePracticeReview() {
        if practiceReviewNeedsExitConfirmation { discardCurrentPractice() }
        releaseCompletedContent()
        if !resultFromHistory, dailyPracticeItem != nil { exitDailyItem() }
        else { navigate(resultLibraryScreen) }
    }
    @discardableResult func leaveWritingScreen(to target: Screen) -> Bool {
        guard !busy, let store else { return false }
        if session?.attempt.studyMode == .practice {
            // An explicit exit ends the Practice. Backgrounding never comes through here.
            discardCurrentPractice(); navigate(target); return true
        }
        if !isLocked { saveDrawing(drawing.canvas.drawing) }
        guard !saveFailed else { return false }
        player.pause()
        do {
            if let record=session {
                try persist(record)
                if record.canResumePractice {
                    try store.savePracticeResume(record.id); practiceResumeId=record.id
                }
            }
            navigate(target); return true
        } catch { report(error); return false }
    }
    /// Removes the current Practice and its handwriting. A completed self-assessment is never discarded.
    func discardCurrentPractice() {
        guard let store, let record = session, record.attempt.studyMode == .practice,
              record.selfAssessment?.isCompleted != true else { return }
        closeWritingTutorial(resumePlayback: false)
        player.stopForPreparation(); prepared = false
        // Clear the session first so the canvas reset below cannot save into the removed folder.
        session = nil; waitingSince = nil
        drawing.freeze(true); drawing.load(PKDrawing())
        submittedImage = nil; mainScore = nil; template = nil; correctScoreImage = nil; correctScoreError = nil
        do {
            try store.addDiscardedPractice(record.id)
            if (try? store.pending())?.question.id == record.attempt.question.id { try store.savePending(nil) }
        } catch { report(error) }
        dropPracticeFiles(record.id, store: store)
        // The server deletes it too. Offline, the request waits and is sent on the next connection.
        try? store.addPendingDiscard(record.id)
        Task { await sendPendingDiscards() }
    }
    /// Sends explicit Practice exits that have not reached the server yet. A deleted, missing or
    /// already-completed attempt is final; only connection failures keep the request for later.
    func sendPendingDiscards() async {
        guard let api, let store else { return }
        for id in store.pendingDiscards() {
            do { try await api.abandonPractice(id) }
            catch SolfegeError.server(let status, _, _) where status == 404 || status == 409 { }
            catch { return }
            guard self.store === store else { return }
            try? store.removePendingDiscard(id)
        }
    }
    private func dropPracticeFiles(_ id: UUID, store: LocalStore) {
        do {
            try store.remove(id)
            if practiceResumeId == id { try store.savePracticeResume(nil); practiceResumeId = nil }
            history = try store.all()
        } catch { report(error) }
    }
    func keepLocalPracticeEdits() {
        guard !busy, var record = session, record.selfAssessmentSave == nil, let review = record.selfAssessment else { return }
        record.practiceBaseRevision = review.revision
        do { try persist(record) } catch { report(error) }
    }
    func background() {
        if screen == .exam, session?.attempt.status == "in_progress", session?.frozen != true { countForAttempt { $0.backgroundCount += 1 } }
        foreground = false; updateWritingTime(); player.invalidateAudio(); if !isLocked { saveDrawing(drawing.canvas.drawing) }
    }
    func foregroundAgain() async {
        foreground = true; pollGeneration = UUID(); updateWritingTime()
        if let connection = rhythmConnection { MinigameUploads.shared.flush(connection) }
        if writingTutorialOpen { return }
        guard !busy, let record = session, screen == .exam || screen == .result || (screen == .levelTest && record.grading?.isPending == true) else { return }
        // Explicit user input is still required to resume sound.
        await open(record)
    }
    func navigate(_ target: Screen) {
        if target != .exam { closeWritingTutorial(resumePlayback: false) }
        if screen == .result, target != .result { releaseCompletedContent(); levelTestDetail = false; resultFromHistory = false }
        if target != .exam { player.invalidateAudio() }
        // Leaving for a library or home ends the Daily Training run; its progress stays saved.
        if [.main, .home, .practiceLevels, .practiceQuestions, .classical, .dailyTraining].contains(target) { daily.activeIndex = nil }
        if target == .examSelection {
            Task { await self.startRecommendedExam() }; return
        }
        if [.home, .practiceLevels, .practiceQuestions, .classical].contains(target) { selectedMode = .practice }
        // Only a return from a record's result restores the month and filter being viewed.
        if target == .history, screen != .result, screen != .history { historyMonth = Date(); historyFilter = "전체" }
        screen = target
    }
    private func releaseCompletedContent() {
        guard let record = session, record.attempt.status == "submitted",
              (record.attempt.studyMode == .practice ? record.selfAssessment?.isCompleted == true : record.grading?.status == "completed") else { return }
        try? store?.releaseReproducibleAssets(record.id)
    }
}

extension AppModel {
    func sendSupportMessage(_ draft: SupportMessageDraft, key: UUID) async throws -> SupportMessageReceipt {
        if !demo, connected, let api { return try await api.sendSupportMessage(draft,key:key) }
        guard let base=URL(string:server) else { throw SolfegeError.configuration("문의 서버 주소를 확인해 주세요.") }
        return try await HTTPExamAPI(base:base,session:httpSession).sendSupportMessage(draft,key:key)
    }

    func resetMinigameProgress() async -> Bool {
        var saved = false
        await run("미니게임 진행 상황을 초기화하는 중") {
            let root = try LocalStore(scope:self.rhythmConnection?.scope ?? "drill-stairs-guest").root
            try DrillStairsStore(root:root).save(DrillStairsProgress())
            saved = true
        }
        return saved
    }

    private func requireAIConsent(then continuation: ConsentContinuation) async -> Bool {
        if demo { return true }
        if consentState?.isCurrent == true { return true }
        guard !checkingAIConsent, !busy, let api, let store, let userID=profile?.id else { return false }
        checkingAIConsent=true
        defer { if self.store === store { checkingAIConsent=false } }
        do {
            let value = try await api.aiConsent()
            guard profile?.id == userID, self.store === store else { return false }
            consentState = value
            if value.isCurrent { return true }
            consentContinuation = continuation; aiConsentError = nil; showingAIConsent = true
        } catch { if profile?.id == userID, self.store === store { report(error) } }
        return false
    }
    func cancelAIConsent() {
        guard !acceptingAIConsent else { return }
        showingAIConsent = false; consentContinuation = nil; aiConsentError = nil
    }
    func acceptAIConsent() async {
        guard !acceptingAIConsent, let api, let store, let userID=profile?.id else { return }
        acceptingAIConsent = true; aiConsentError = nil
        defer { if self.store === store { acceptingAIConsent = false } }
        do {
            let value = try await api.acceptAIConsent()
            guard profile?.id == userID, self.store === store else { return }
            guard value.isCurrent else { throw SolfegeError.transport("AI 답안 전송 동의를 저장하지 못했어요.") }
            consentState = value; showingAIConsent = false
            let next = consentContinuation; consentContinuation = nil
            switch next {
            case .exam: await startRecommendedExam()
            case .levelTest: await startLevelTestStage()
            case .submit: await submit()
            case .retry: await retryGrading()
            case nil: break
            }
        } catch { if profile?.id == userID, self.store === store { aiConsentError = error.localizedDescription } }
    }
    func refreshActivity(month: String, append: Bool = false) async {
        guard let api, let userID=profile?.id else { return }
        let requestID=UUID(); activityRequest=requestID; activityLoading=true; activityError=nil
        defer { if activityRequest == requestID { activityLoading=false } }
        do {
            let page = append && accountActivity?.month == month ? (accountActivity?.page ?? 0)+1 : 1
            var value: AccountActivity
            if demo { value=localActivity(month:month) }
            else { value=try await api.accountActivity(month:month,page:page) }
            guard profile?.id == userID, activityRequest == requestID else { return }
            try value.validate(month:month)
            if append, let previous=accountActivity, previous.month == month {
                let ids=Set(previous.records.map(\.id)); value.records=previous.records+value.records.filter { !ids.contains($0.id) }
            }
            accountActivity=value
        } catch { if profile?.id == userID, activityRequest == requestID { activityError=error.localizedDescription } }
    }
    private func localActivity(month: String) -> AccountActivity {
        let now=Date(), cal=ActivityCalendar.seoul
        let week=cal.dateInterval(of:.weekOfYear,for:now)!
        let facts=history.filter { $0.attempt.status == "submitted" }.map { record -> AccountActivityRecord in
            let done=record.attempt.studyMode == .practice ? record.selfAssessment?.isCompleted == true : record.grading?.status == "completed"
            let completedAt=record.attempt.studyMode == .practice ? record.selfAssessment?.completedAt : record.grading?.updatedAt
            return AccountActivityRecord(id:record.id,mode:record.attempt.studyMode.rawValue,title:record.attempt.question.title,
                questionId:record.attempt.question.id,status:record.attempt.status,completed:done,
                activityAt:(done ? completedAt : nil) ?? record.attempt.submittedAt ?? record.attempt.createdAt,
                score:record.grading?.score,gradingStatus:record.grading?.status,ratingDelta:record.grading?.ratingChange?.delta,
                difficultyScore:record.attempt.question.difficultyScore)
        }
        let selected=facts.filter { ActivityCalendar.monthKey($0.activityAt) == month }.sorted { $0.activityAt > $1.activityAt }
        func counts(_ rows:[AccountActivityRecord]) -> ActivityCounts {
            let done=rows.filter(\.completed)
            return ActivityCounts(examCount:done.filter { $0.mode == "exam" }.count,practiceCount:done.filter { $0.mode == "practice" }.count,
                activeDays:Set(done.map { cal.startOfDay(for:$0.activityAt) }).count)
        }
        let formatter=DateFormatter(); formatter.calendar=cal; formatter.timeZone=cal.timeZone; formatter.dateFormat="yyyy-MM-dd"
        return AccountActivity(month:month,timezone:"Asia/Seoul",weekStart:formatter.string(from:week.start),
            weekEnd:formatter.string(from:week.end.addingTimeInterval(-1)),weekly:counts(facts.filter { $0.activityAt >= week.start && $0.activityAt < week.end }),
            monthly:counts(selected),rating:examOffer?.rating.value,latestRatingDelta:facts.first(where:{$0.ratingDelta != nil})?.ratingDelta,
            count:selected.count,hasNext:false,page:1,records:Array(selected.prefix(50)),serverTime:now)
    }
    func openActivityRecord(_ item: AccountActivityRecord) async {
        resultFromHistory = true; levelTestDetail = true
        defer { if screen != .result { resultFromHistory = false; levelTestDetail = false } }
        if let local=history.first(where:{$0.id == item.id}) { await open(local); return }
        await run("연습 결과를 불러오는 중") {
            guard let api=self.api, let store=self.store else { return }
            let attempt=try await api.attempt(item.id)
            guard attempt.status == "submitted" else { throw SolfegeError.storage("미제출 필기는 작성하던 iPad에서 이어서 열어 주세요.") }
            guard self.store === store else { throw CancellationError() }
            let record=SessionRecord(attempt:attempt)
            self.levelTestDetail=attempt.levelTestStage != nil
            try self.persist(record); try await self.presentExam(record)
        }
    }
}
