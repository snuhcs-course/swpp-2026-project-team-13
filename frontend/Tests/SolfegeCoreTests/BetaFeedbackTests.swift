import XCTest
import Foundation
@testable import SolfegeCore

/// Beta feedback: signup consent, Practice display names, list defaults and scale tempo.
final class BetaFeedbackTests: XCTestCase {
    // MARK: Signup consent (server contract: auth/consent-requirements/, signup consents)

    private let published = [
        ConsentRequirement(kind: "terms", version: "terms-ko-2026-12-07-v1", title: "이용약관 동의", required: true,
                           documentUrl: URL(string: "https://example.org/legal/terms/"), description: nil),
        ConsentRequirement(kind: "privacy", version: "privacy-ko-2026-12-07-v2", title: "개인정보 수집·이용 동의", required: true,
                           documentUrl: URL(string: "https://example.org/legal/privacy-v2/"), description: "필수 정보"),
        ConsentRequirement(kind: "telemetry", version: "analytics-diagnostics-v1", title: "앱 이용·오류 분석 정보 수집 동의", required: false,
                           documentUrl: URL(string: "https://example.org/legal/privacy-v2/"), description: "선택"),
    ]

    func testNothingStartsCheckedAndOptionalAnalyticsNeverBlocksSignup() throws {
        try ConsentRequirements(items: published).validate()
        var consent = SignupConsentState(requirements: published)
        XCTAssertTrue(consent.accepted.isEmpty)
        XCTAssertFalse(consent.requiredAccepted)
        XCTAssertEqual(consent.rows.filter(\.required).map(\.kind), ["age", "terms", "privacy"])
        for kind in ["age", "terms", "privacy"] { consent.toggle(kind) }
        XCTAssertTrue(consent.requiredAccepted); XCTAssertFalse(consent.allAccepted); XCTAssertTrue(consent.ageConfirmed)
        // Every published item is sent with its version; declined analytics is an explicit false.
        XCTAssertEqual(consent.choices, [
            "terms": ConsentChoice(version: "terms-ko-2026-12-07-v1", accepted: true),
            "privacy": ConsentChoice(version: "privacy-ko-2026-12-07-v2", accepted: true),
            "telemetry": ConsentChoice(version: "analytics-diagnostics-v1", accepted: false)])
    }

    func testEachRequiredItemIsNeededAndAgeIsNotTheOnlyOne() {
        for missing in ["age", "terms", "privacy"] {
            var consent = SignupConsentState(requirements: published)
            consent.setAll(true); consent.toggle(missing)
            XCTAssertFalse(consent.requiredAccepted, missing)
            XCTAssertEqual(consent.missingRequired.map(\.kind), [missing])
        }
        XCTAssertFalse(SignupConsentState().requiredAccepted, "Nothing can be submitted before the items load")
    }

    func testAllToggleAndANewVersionClearsTheChecks() {
        var consent = SignupConsentState(requirements: published)
        consent.setAll(true)
        XCTAssertTrue(consent.allAccepted); XCTAssertEqual(consent.choices["telemetry"]?.accepted, true)
        var changed = published; changed[1].version = "privacy-ko-2027-01-01-v3"
        consent.replace(changed)
        XCTAssertEqual(consent.accepted, ["age"], "A republished document must be read and accepted again")
        consent.replace(changed)
        XCTAssertEqual(consent.accepted, ["age"])
    }

    func testRequirementsMustKeepTermsAndPrivacyRequiredAndAnalyticsOptional() {
        var optionalPrivacy = published; optionalPrivacy[1].required = false
        XCTAssertThrowsError(try ConsentRequirements(items: optionalPrivacy).validate())
        var requiredTelemetry = published; requiredTelemetry[2].required = true
        XCTAssertThrowsError(try ConsentRequirements(items: requiredTelemetry).validate())
        var plainHTTP = published; plainHTTP[0].documentUrl = URL(string: "http://example.org/terms/")
        XCTAssertThrowsError(try ConsentRequirements(items: plainHTTP).validate())
    }

    func testAccountConsentsDecodeFromTheServerShape() throws {
        let json = """
        {"items":[{"kind":"terms","version":"t1","title":"이용약관 동의","required":true,"document_url":"https://example.org/t/","description":"d","accepted":true,"updated_at":"2026-12-07T00:00:00Z"},
                  {"kind":"telemetry","version":"a1","title":"분석","required":false,"document_url":null,"description":null,"accepted":false,"updated_at":null}],
         "needs_required_consent":false,"telemetry_enabled":false}
        """
        let value = try ContractJSON.decoder().decode(AccountConsents.self, from: Data(json.utf8))
        XCTAssertFalse(value.needsRequiredConsent); XCTAssertFalse(value.telemetryEnabled)
        XCTAssertEqual(value.telemetry?.version, "a1")
        XCTAssertEqual(value.items.first?.requirement.documentUrl?.absoluteString, "https://example.org/t/")
    }

    // MARK: Practice lists

    private func summary(_ title: String, level: Int?, collection: String? = "practice", key: Int = 0) -> QuestionSummary {
        QuestionSummary(id: UUID(), version: 1, title: title, source: "test",
                        keySignature: KeySignature(tonic: "C", mode: "major", fifths: key),
                        timeSignature: TimeSignature(numerator: 4, denominator: 4), measureCount: 8,
                        recommendedDurationSeconds: 60, collection: collection, practiceLevelNumber: level)
    }

    func testPracticeNamesFollowQuestionNumbersWithinEachLevel() {
        let a = summary("문제 10", level: 2), b = summary("문제 2", level: 2), c = summary("문제 1", level: 1)
        let classical = summary("Bach BWV 1", level: 2, collection: "classical")
        let names = PracticeDisplayName.names(for: [a, b, c, classical])
        XCTAssertEqual(names[b.id], "Level 2-1")
        XCTAssertEqual(names[a.id], "Level 2-2")
        XCTAssertEqual(names[c.id], "Level 1-1")
        XCTAssertNil(names[classical.id], "Classical keeps its own title")
    }

    func testDefaultSortsSurviveAFilterReset() {
        var practice = QuestionFilter.practiceDefault
        XCTAssertEqual(practice.sortOrder, .ascending)
        practice.meter = TimeSignature(numerator: 3, denominator: 4)
        practice.resetNarrowing()
        XCTAssertFalse(practice.isActive)
        XCTAssertEqual(practice.sortOrder, .ascending)
        var classical = QuestionFilter.classicalDefault
        XCTAssertEqual(classical.sortOrder, .questionNumber)
        classical.meter = TimeSignature(numerator: 3, denominator: 4)
        classical.resetNarrowing()
        XCTAssertEqual(classical.sortOrder, .questionNumber)
    }

    // MARK: Playback

    func testScaleTempoIsOneFixedPace() {
        XCTAssertEqual(PlaybackPlan.scaleQuarterBpm, 80)
    }
}
