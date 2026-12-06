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

    func testPracticeHoldsTheSlotUntilItsSelfAssessmentIsCompleted() async throws {
        let model = AppModel(demoScope:demoScope); model.demo = true; await model.connect()
        let summary = try XCTUnwrap(model.questions.first)
        await model.choose(summary.id, mode: .practice); await model.begin(); await model.start(); model.player.pause()
        let id = try XCTUnwrap(model.session?.id)
        XCTAssertEqual(model.resumablePractice?.id, id, "An unsubmitted draft holds the one Practice slot")
        XCTAssertTrue(model.isUnfinished(try XCTUnwrap(model.history.first { $0.id == id })))
        await model.submit()
        XCTAssertNil(model.error); XCTAssertEqual(model.session?.attempt.status, "submitted")
        // Self-assessment is part of the same Practice: still unfinished, still in the slot.
        XCTAssertEqual(model.resumablePractice?.id, id)
        XCTAssertTrue(model.isUnfinished(try XCTUnwrap(model.history.first { $0.id == id })))
        XCTAssertTrue(model.practiceReviewNeedsExitConfirmation)
        await model.savePracticeAssessment(completed: true); XCTAssertNil(model.error)
        let record = try XCTUnwrap(model.history.first { $0.id == id })
        XCTAssertFalse(model.isUnfinished(record))
        XCTAssertNil(model.resumablePractice)
        XCTAssertTrue(model.canOpenHistoryRecord(record))
    }

    func testExamResultIsUnfinishedUntilOpenedAndOnlyThenJoinsHistory() async throws {
        let model = AppModel(demoScope:demoScope); model.demo = true; model.demoOutcome = "completed"; await model.connect()
        await model.startRecommendedExam()
        await model.chooseExam(try XCTUnwrap(model.examOffer?.choices.first { $0.category == "matched" && $0.questionId != nil })); await model.begin(); await model.start(); model.player.pause()
        let id = try XCTUnwrap(model.session?.id)
        XCTAssertEqual(model.unfinishedExam?.id, id, "Writing counts as the unfinished Exam")
        await model.submit(); XCTAssertNil(model.error)
        let record = try XCTUnwrap(model.history.first { $0.id == id })
        if model.screen == .result && record.grading?.status == "completed" {
            XCTAssertEqual(record.resultViewed, true, "Opening the result marks it seen")
            XCTAssertFalse(record.awaitsResultView); XCTAssertNil(model.unfinishedExam)
        } else {
            XCTAssertEqual(model.unfinishedExam?.id, id, "Grading still counts as unfinished")
        }
        var unseen = record; unseen.resultViewed = false
        if unseen.grading?.status == "completed" {
            XCTAssertTrue(unseen.awaitsResultView); XCTAssertTrue(unseen.blocksNewExam)
        }
    }

    func testMenuKeysPlayTheirOwnNotes() {
        XCTAssertEqual(MenuKeySound.homeNotes, [65, 67, 69, 71], "F, G, A, B from the left")
        let notes = DrillStairs.stages.compactMap { MenuKeySound.stairNote(letter: $0.letter, octave: $0.octave) }
        XCTAssertEqual(notes.count, DrillStairs.count)
        XCTAssertEqual(notes.first, 48); XCTAssertEqual(notes.last, 98)
        XCTAssertEqual(notes, notes.sorted()); XCTAssertEqual(Set(notes).count, notes.count)
        let room = MenuKeySound.room
        XCTAssert((1...100).contains(room.wetDryMix), "menu keys ring in a room, not dry")
        XCTAssertLessThanOrEqual(room.decayLow, 1, "a short room: the tail must not run into the next screen")
        XCTAssertLessThan(room.decayHigh, room.decayLow, "highs die first, so the tail stays warm")
    }

    func testLogoutReturnsToHomeForTheNextAccount() async {
        let model = AppModel(demoScope:demoScope); model.demo = true; await model.connect()
        model.navigate(.history)
        model.switchAccount()
        XCTAssertEqual(model.screen, .main)
    }
}
