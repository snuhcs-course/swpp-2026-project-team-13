import XCTest
@testable import SolfegeCore

final class DailyTrainingTests: XCTestCase {
    private func question(level: Int, index: Int, completed: Bool? = nil, collection: String? = nil) -> QuestionSummary {
        let id = UUID(uuidString: String(format: "00000000-0000-0000-%04d-%012d", level, index))!
        return QuestionSummary(id: id, version: 1, title: "L\(level)-\(index)", source: "test",
                               keySignature: KeySignature(tonic: "C", mode: "major", fifths: 0),
                               timeSignature: TimeSignature(numerator: 4, denominator: 4), measureCount: 8, recommendedDurationSeconds: 60,
                               collection: collection, practiceLevelNumber: level, practiceCompleted: completed)
    }
    private var bank: [QuestionSummary] { (1...9).flatMap { level in (0..<6).map { question(level: level, index: $0) } } }

    func testSetIsTwoMinigamesThenTwoPracticeQuestionsAtTheChosenLevel() {
        let plan = DailyPlanner.make(day: "2026-11-16", user: "u1", questions: bank, completed: [], level: .level3)
        XCTAssertEqual(plan.items.map(\.id), [0, 1, 2, 3])
        XCTAssertEqual(Set(plan.items.prefix(2).map(\.kind)), [.memoryRun, .rhythmPuzzle])
        XCTAssertEqual(plan.items.suffix(2).map(\.kind), [.practice, .practice])
        let picked = plan.items.suffix(2).compactMap(\.questionId)
        XCTAssertEqual(Set(picked).count, 2)
        XCTAssertTrue(picked.allSatisfy { id in bank.first { $0.id == id }?.practiceLevel == .level3 })
    }
    func testSameDayAndUserGiveTheSameSetAndOtherDaysVary() {
        let a = DailyPlanner.make(day: "2026-11-16", user: "u1", questions: bank, completed: [], level: .level5)
        XCTAssertEqual(a, DailyPlanner.make(day: "2026-11-16", user: "u1", questions: bank.reversed(), completed: [], level: .level5))
        let others = (1...20).map { DailyPlanner.make(day: String(format: "2026-12-%02d", $0), user: "u1", questions: bank, completed: [], level: .level5) }
        XCTAssertGreaterThan(Set(others.map { $0.items.compactMap(\.questionId) }).count, 1)
        XCTAssertGreaterThan(Set(others.map { $0.items[0].kind }).count, 1)
    }
    func testSolvedQuestionsAndClassicalAreSkippedAndNearbyLevelsFillTheGap() {
        var questions = bank.filter { $0.practiceLevel != .level4 }
        questions.append(question(level: 4, index: 0))
        questions.append(question(level: 4, index: 1, completed: true))
        questions.append(question(level: 4, index: 2, collection: "classical"))
        let solved = question(level: 4, index: 3); questions.append(solved)
        let plan = DailyPlanner.make(day: "2026-11-16", user: "u2", questions: questions, completed: [solved.id], level: .level4)
        let levels = plan.items.compactMap(\.questionId).map { id in questions.first { $0.id == id }!.practiceLevel.number }
        XCTAssertEqual(levels.first, 4)
        XCTAssertTrue([3, 5].contains(levels.last))
        XCTAssertFalse(plan.items.contains { [questions[questions.count - 3].id, questions[questions.count - 2].id, solved.id].contains($0.questionId) })
    }
    func testNoPracticeQuestionsLeavesOnlyTheMinigames() {
        let plan = DailyPlanner.make(day: "2026-11-16", user: "u3", questions: [], completed: [], level: .level1)
        XCTAssertEqual(plan.items.count, 2)
        XCTAssertTrue(plan.items.allSatisfy { $0.kind.isMinigame })
    }
    func testNextSkipsFinishedAndUnavailableItemsAndWrapsAround() {
        var plan = DailyPlanner.make(day: "2026-11-16", user: "u1", questions: bank, completed: [], level: .level1)
        XCTAssertEqual(plan.firstOpen(), 0)
        XCTAssertFalse(plan.hasStarted)
        plan.items[0].completed = true
        XCTAssertEqual(plan.next(after: 0), 1)
        // Started from the third item: after the fourth, the next is the open second one.
        XCTAssertEqual(plan.next(after: 3), 1)
        let offline: (DailyItem) -> Bool = { $0.kind == .memoryRun }
        let memory = plan.items.firstIndex { $0.kind == .memoryRun }!
        plan.items[0].completed = false
        XCTAssertEqual(plan.firstOpen(available: offline), memory)
        for i in plan.items.indices { plan.items[i].completed = true }
        XCTAssertTrue(plan.isComplete)
        XCTAssertNil(plan.next(after: 0))
        XCTAssertNil(plan.firstOpen())
    }
    func testDayKeyUsesTheLocalCalendarDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let lateNight = Date(timeIntervalSince1970: 1_794_841_200 - 60) // 2026-11-16 23:59 KST
        XCTAssertEqual(DailyPlanner.dayKey(lateNight, calendar: calendar), "2026-11-16")
        XCTAssertEqual(DailyPlanner.dayKey(lateNight.addingTimeInterval(120), calendar: calendar), "2026-11-17")
    }
    func testStreakCountsFinishedDaysInARowAndWaitsForToday() {
        var streak = DailyStreak()
        XCTAssertEqual(streak.current(today: "2026-12-01"), 0)
        for day in ["2026-11-27", "2026-11-28", "2026-11-29", "2026-11-30"] { XCTAssertTrue(streak.record(day)) }
        XCTAssertFalse(streak.record("2026-11-30"), "A day is recorded once")
        XCTAssertEqual(streak.current(today: "2026-12-01"), 4, "Yesterday's run still counts before today is done")
        streak.record("2026-12-01")
        XCTAssertEqual(streak.current(today: "2026-12-01"), 5)
        XCTAssertEqual(streak.current(today: "2026-12-03"), 0, "A missed day ends the run")
        streak.record("2026-11-25")
        XCTAssertEqual(streak.current(today: "2026-12-01"), 5, "A gap before the run is not counted")
    }
    func testStreakStepsAcrossMonthsYearsAndIgnoresBadKeys() {
        XCTAssertEqual(DailyStreak.day(before: "2026-03-01"), "2026-02-28")
        XCTAssertEqual(DailyStreak.day(before: "2028-03-01"), "2028-02-29")
        XCTAssertEqual(DailyStreak.day(before: "2027-01-01"), "2026-12-31")
        var streak = DailyStreak()
        XCTAssertFalse(streak.record("2026-02-30")); XCTAssertFalse(streak.record("today"))
        streak.record("2026-12-31"); streak.record("2027-01-01")
        XCTAssertEqual(streak.current(today: "2027-01-01"), 2)
    }
    func testStreakKeepsOnlyTheMostRecentDays() throws {
        var streak = DailyStreak()
        var day = "2026-12-31"
        for _ in 0..<(DailyStreak.limit + 10) { streak.record(day); day = try XCTUnwrap(DailyStreak.day(before: day)) }
        XCTAssertEqual(streak.days.count, DailyStreak.limit)
        XCTAssertEqual(streak.days.last, "2026-12-31")
        XCTAssertEqual(streak.current(today: "2026-12-31"), DailyStreak.limit)
        let decoded = try JSONDecoder().decode(DailyStreak.self, from: JSONEncoder().encode(streak))
        XCTAssertEqual(decoded, streak)
    }
    private func resource(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("IPadApp/IPadApp/Resources/\(name).json"))
    }
    func testDailyPoolLeavesOutEveryStairMelodyAndQuestion() throws {
        let course = try ContractJSON.decoder().decode(DrillStageCourse.self, from: resource("drill-stage-sets-v3"))
        try course.validate()
        let memory = try JSONDecoder().decode(MemoryCatalog.self, from: resource("memory-run-v3"))
        let pool = DailyMinigamePool(course: course, memory: memory)
        let stairs = { (game: DrillGame) in course.stages.filter { $0.game == game }.flatMap(\.questions) }
        let stairSources = Set(stairs(.memoryRun).compactMap { id in memory.excerpts.first { $0.id == id.catalogId }?.sourceId })
        XCTAssertEqual(pool.stageMemorySources, stairSources)
        XCTAssertEqual(pool.stageRhythmQuestions, Set(stairs(.rhythmPuzzle).compactMap { UUID(uuidString: $0.questionId) }))
        XCTAssertEqual(DailyMinigamePool(course: course, memory: nil), pool, "Excerpt ids name their melody without the catalog")

        var rng = SeededGenerator(seed: 7)
        for level in MemoryDifficulty.allCases {
            for _ in 0..<20 {
                let set = try memory.makeSet(level: level, excludedSourceIds: pool.stageMemorySources, using: &rng)
                XCTAssertEqual(set.map(\.bars), level.barPlan)
                XCTAssertTrue(set.allSatisfy { !pool.stageMemorySources.contains($0.sourceId) })
            }
        }
        let rhythm = try ContractJSON.decoder().decode(RhythmCatalog.self, from: resource("rhythm-puzzle-v4"))
        for level in MemoryDifficulty.allCases {
            var bank = rhythm
            bank.rounds = rhythm.rounds.filter { $0.level == level.rawValue && !pool.stageRhythmQuestions.contains($0.questionId) }
            let set = bank.set()
            XCTAssertEqual(set.count, 5, "\(level) still fills a whole set without the stairs")
            XCTAssertTrue(set.allSatisfy { !pool.stageRhythmQuestions.contains($0.questionId) })
        }
    }
    func testLevelsMapToMinigameDifficulty() {
        XCTAssertEqual(PracticeLevel.level3.minigameDifficulty, .beginner)
        XCTAssertEqual(PracticeLevel.level4.minigameDifficulty, .intermediate)
        XCTAssertEqual(PracticeLevel.level9.minigameDifficulty, .advanced)
    }
}
