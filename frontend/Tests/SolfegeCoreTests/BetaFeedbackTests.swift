import XCTest
import Foundation
@testable import SolfegeCore

/// Beta feedback: signup consent, Practice display names, list defaults and scale tempo.
final class BetaFeedbackTests: XCTestCase {
    // MARK: Signup consent

    func testNothingStartsCheckedAndOptionalItemsNeverBlockSignup() {
        var consent = SignupConsentState()
        XCTAssertTrue(consent.accepted.isEmpty)
        XCTAssertFalse(consent.requiredAccepted)
        XCTAssertEqual(consent.items.filter(\.required).map(\.kind), [.age, .terms, .privacy])
        XCTAssertEqual(consent.items.filter { !$0.required }.map(\.kind), [.diagnostics, .usage])
        for kind in [SignupConsentItem.Kind.age, .terms, .privacy] { consent.toggle(kind) }
        XCTAssertTrue(consent.requiredAccepted)
        XCTAssertFalse(consent.allAccepted)
        XCTAssertTrue(consent.ageConfirmed)
        let telemetry = consent.telemetry()
        XCTAssertFalse(telemetry.diagnostics)
        XCTAssertFalse(telemetry.usage)
    }

    func testEachRequiredItemIsNeededAndAgeIsNotTheOnlyOne() {
        for missing in [SignupConsentItem.Kind.age, .terms, .privacy] {
            var consent = SignupConsentState()
            consent.setAll(true)
            consent.toggle(missing)
            XCTAssertFalse(consent.requiredAccepted, "\(missing)")
            XCTAssertEqual(consent.missingRequired.map(\.kind), [missing])
        }
    }

    func testAllToggleAndPerPurposeTelemetry() {
        var consent = SignupConsentState()
        consent.setAll(true)
        XCTAssertTrue(consent.allAccepted)
        XCTAssertEqual(consent.telemetry().diagnostics, true)
        XCTAssertEqual(consent.telemetry().usage, true)
        consent.toggle(.usage)
        XCTAssertFalse(consent.allAccepted)
        XCTAssertEqual(consent.telemetry().diagnostics, true)
        XCTAssertEqual(consent.telemetry().usage, false)
        consent.setAll(false)
        XCTAssertTrue(consent.accepted.isEmpty)
    }

    func testTelemetryChoiceIsStoredPerVersionAndUndecidedMeansOff() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "telemetry-consent-\(UUID())"))
        XCTAssertNil(TelemetryConsent.load(defaults))
        TelemetryConsent(diagnostics: true, usage: false, decidedAt: Date(timeIntervalSince1970: 0)).save(defaults)
        let loaded = try XCTUnwrap(TelemetryConsent.load(defaults))
        XCTAssertTrue(loaded.diagnostics)
        XCTAssertFalse(loaded.usage)
        // A new collection scope needs a new choice.
        TelemetryConsent(diagnostics: true, usage: true, version: "older", decidedAt: Date()).save(defaults)
        XCTAssertNil(TelemetryConsent.load(defaults))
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
