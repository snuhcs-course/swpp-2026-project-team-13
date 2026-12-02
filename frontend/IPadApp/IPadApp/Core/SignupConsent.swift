import Foundation

/// One line of the signup consent list.
///
/// Today the server only accepts `age_over_14` at signup, so that is the one item sent.
/// Terms and privacy are checked in the app before the request is allowed; the server does
/// not record them yet. When the server publishes its consent items (id, required, version,
/// document) this local catalog is replaced by that list. See the PR's server API notes.
struct SignupConsentItem: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case age, terms, privacy, diagnostics, usage }
    enum Document: Equatable { case terms, privacy, telemetry }
    let kind: Kind
    let title: String
    let detail: String?
    let required: Bool
    let document: Document?
    var id: String { kind.rawValue }

    static let catalog: [SignupConsentItem] = [
        SignupConsentItem(kind: .age, title: "만 14세 이상입니다", detail: nil, required: true, document: nil),
        SignupConsentItem(kind: .terms, title: "이용약관에 동의합니다", detail: nil, required: true, document: .terms),
        SignupConsentItem(kind: .privacy, title: "개인정보 수집·이용에 동의합니다", detail: "학습 기록과 접속·보안 기록처럼 서비스에 꼭 필요한 정보예요.", required: true, document: .privacy),
        SignupConsentItem(kind: .diagnostics, title: "오류·멈춤 진단 정보 보내기", detail: "앱이 꺼지거나 멈췄을 때의 기술 정보를 Firebase로 보내요.", required: false, document: .telemetry),
        SignupConsentItem(kind: .usage, title: "이용 통계와 응답 시간 보내기", detail: "화면 이동, 기능 사용 횟수와 요청 응답 시간을 Firebase로 보내요.", required: false, document: .telemetry),
    ]
}

/// What the person has checked. Nothing starts checked, and optional items never block signup.
struct SignupConsentState: Equatable {
    private(set) var accepted: Set<SignupConsentItem.Kind> = []
    var items: [SignupConsentItem] = SignupConsentItem.catalog

    func isAccepted(_ kind: SignupConsentItem.Kind) -> Bool { accepted.contains(kind) }
    mutating func toggle(_ kind: SignupConsentItem.Kind) {
        if accepted.contains(kind) { accepted.remove(kind) } else { accepted.insert(kind) }
    }
    var allAccepted: Bool { items.allSatisfy { accepted.contains($0.kind) } }
    /// "전체 동의" checks every item, optional ones included; unchecking clears them all.
    mutating func setAll(_ value: Bool) { accepted = value ? Set(items.map(\.kind)) : [] }
    var requiredAccepted: Bool { items.filter(\.required).allSatisfy { accepted.contains($0.kind) } }
    var missingRequired: [SignupConsentItem] { items.filter { $0.required && !accepted.contains($0.kind) } }
    var ageConfirmed: Bool { accepted.contains(.age) }
    func telemetry(at date: Date = Date()) -> TelemetryConsent {
        TelemetryConsent(diagnostics: accepted.contains(.diagnostics), usage: accepted.contains(.usage), decidedAt: date)
    }
}

/// The device's choice for the two optional Firebase purposes. Firebase stays off until a
/// choice exists, and a declined purpose sends nothing (Info.plist also starts it off).
struct TelemetryConsent: Codable, Equatable {
    static let currentVersion = "telemetry-firebase-v1"
    static let storageKey = "sori.telemetry-consent"
    /// Crash reports and app hangs (Crashlytics).
    var diagnostics: Bool
    /// Screens, feature use and response times (Analytics, Performance).
    var usage: Bool
    var version: String = TelemetryConsent.currentVersion
    var decidedAt: Date

    /// Nil when nothing was decided for the current version: collect nothing.
    static func load(_ defaults: UserDefaults = .standard) -> TelemetryConsent? {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(TelemetryConsent.self, from: data),
              value.version == currentVersion else { return nil }
        return value
    }
    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }

    static let explanation: [(title: String, body: String)] = [
        ("무엇을 보내나요", "오류·멈춤 진단: 앱이 비정상 종료되거나 2초 이상 멈췄을 때의 기기 모델, iPadOS·앱 버전, 발생 화면과 기술적인 오류 기록이에요.\n이용 통계와 응답 시간: 어떤 화면과 기능을 썼는지(예: Practice 시작, 미니게임 시작)와 서버 요청에 걸린 시간이에요."),
        ("보내지 않는 것", "아이디, 닉네임, 비밀번호, 필기 답안, 점수, 자유 입력 의견은 보내지 않아요."),
        ("누가 처리하나요", "Google LLC의 Firebase(Crashlytics, Analytics, Performance Monitoring)가 국외에서 처리해요. 수집한 정보는 앱 안정성 확인과 사용성 개선에만 써요."),
        ("동의하지 않아도 돼요", "두 항목 모두 선택이에요. 동의하지 않아도 모든 기능을 똑같이 쓸 수 있어요. 설정에서 언제든 켜거나 끌 수 있고, 끄면 그때부터 보내지 않아요."),
    ]
}
