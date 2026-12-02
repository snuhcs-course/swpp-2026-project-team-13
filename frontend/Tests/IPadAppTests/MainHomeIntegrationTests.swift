import XCTest
@testable import IPadApp

@MainActor final class MainHomeIntegrationTests: XCTestCase {
    private let demoScope = "exam-test-"+UUID().uuidString
    func testConnectLandsOnHomeAndKeysKeepTheirModes() async {
        let model = AppModel(demoScope:demoScope); model.demo = true; await model.connect()
        XCTAssertNil(model.error); XCTAssertEqual(model.screen, .main)
        await model.startRecommendedExam()
        XCTAssertEqual(model.screen, .examSelection); XCTAssertEqual(model.selectedMode, .exam)
        model.navigate(model.questionLibraryScreen)
        XCTAssertEqual(model.screen, .examSelection); XCTAssertEqual(model.selectedMode, .exam)
        model.navigate(.home)
        XCTAssertEqual(model.screen, .home); XCTAssertEqual(model.selectedMode, .practice)
    }

    func testResumeOffersExamOnlyUntilSubmitted() async throws {
        let model = AppModel(demoScope:demoScope); model.demo = true; model.demoOutcome = "completed"; await model.connect()
        await model.startRecommendedExam()
        await model.chooseExam(try XCTUnwrap(model.examOffer?.choices.first { $0.category == "matched" && $0.questionId != nil })); await model.begin(); await model.start(); model.player.pause()
        XCTAssertNil(model.error)
        let id = try XCTUnwrap(model.session?.id)
        XCTAssertNil(model.resumablePractice, "Exam uses its dedicated restore flow")
        XCTAssertTrue(model.isUnfinished(try XCTUnwrap(model.history.first { $0.id == id })))
        await model.submit()
        XCTAssertNil(model.error)
        XCTAssertFalse(model.isUnfinished(try XCTUnwrap(model.history.first { $0.id == id })))
    }

    func testSubmittedPracticeLeavesTheResumeSlotForHistory() async throws {
        let model = AppModel(demoScope:demoScope); model.demo = true; await model.connect()
        let summary = try XCTUnwrap(model.questions.first)
        await model.choose(summary.id, mode: .practice); await model.begin(); await model.start(); model.player.pause()
        let id = try XCTUnwrap(model.session?.id)
        XCTAssertEqual(model.resumablePractice?.id, id, "An unsubmitted draft holds the one Practice resume slot")
        XCTAssertTrue(model.isUnfinished(try XCTUnwrap(model.history.first { $0.id == id })))
        await model.submit()
        XCTAssertNil(model.error); XCTAssertEqual(model.session?.attempt.status, "submitted")
        // A submitted answer belongs to history, even before self-assessment.
        let record = try XCTUnwrap(model.history.first { $0.id == id })
        XCTAssertFalse(model.isUnfinished(record))
        XCTAssertNil(model.resumablePractice)
        XCTAssertTrue(model.canOpenHistoryRecord(record))
    }

    func testLogoutReturnsToHomeForTheNextAccount() async {
        let model = AppModel(demoScope:demoScope); model.demo = true; await model.connect()
        model.navigate(.history)
        model.switchAccount()
        XCTAssertEqual(model.screen, .main)
    }
}
