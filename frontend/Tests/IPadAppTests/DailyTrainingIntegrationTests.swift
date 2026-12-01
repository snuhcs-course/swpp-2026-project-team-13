import XCTest
@testable import IPadApp

@MainActor final class DailyTrainingIntegrationTests: XCTestCase {
    private func freshModel(scope: String) async throws -> AppModel {
        let model = AppModel(demoScope: scope); model.demo = true
        await model.connect(); XCTAssertNil(model.error)
        return model
    }
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }
    private func finishPractice(_ model: AppModel) async {
        await model.begin(); await model.start(); model.player.pause(); XCTAssertNil(model.error)
        await model.submit(); XCTAssertNil(model.error)
        XCTAssertEqual(model.screen, .result)
        await model.savePracticeAssessment(completed: true); XCTAssertNil(model.error)
    }
    func testPracticeReviewCompletionReturnsToDailyListAndMarksOnlyThatItem() async throws {
        let model = try await freshModel(scope:"daily-review-"+UUID().uuidString)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey:key) }
        model.openDaily(); model.startDailyItem(2)
        try await waitUntil { model.screen == .question }
        await finishPractice(model)
        let result = await model.finishPracticeAssessment()
        XCTAssertTrue(result); XCTAssertEqual(model.screen,.dailyTraining)
        XCTAssertNil(model.daily.activeIndex)
        XCTAssertEqual(model.daily.plan?.items[2].completed,true)
        XCTAssertEqual(model.daily.plan?.completedCount,1)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey:key) }
    }

    func testEachItemMovesOnOnlyWhenAskedAndTheSetEndsOnTheList() async throws {
        let scope = "daily-" + UUID().uuidString
        let model = try await freshModel(scope: scope)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey: key) }
        model.openDaily()
        XCTAssertEqual(model.screen, .dailyTraining)
        let plan = try XCTUnwrap(model.daily.plan)
        XCTAssertEqual(plan.items.map(\.kind.isMinigame), [true, true, false, false])

        // Minigames open over S24, and finishing one waits for "다음 항목".
        model.startDailyItem(0)
        XCTAssertEqual(model.daily.presentedGame?.id, 0)
        model.completeDailyItem(0)
        XCTAssertEqual(model.daily.presentedGame?.id, 0)
        XCTAssertEqual(model.dailyNextTitle(after: 0), plan.items[1].title)
        model.advanceDaily()
        XCTAssertEqual(model.daily.presentedGame?.id, 1)
        model.completeDailyItem(1)

        // The next Practice item opens its own question screens; back leads to S24.
        model.advanceDaily()
        try await waitUntil { model.screen == .question }
        XCTAssertNil(model.daily.presentedGame)
        XCTAssertEqual(model.dailyPracticeItem?.id, 2)
        XCTAssertEqual(model.questionLibraryScreen, .dailyTraining)
        await finishPractice(model)
        XCTAssertEqual(model.resultLibraryScreen, .dailyTraining)
        XCTAssertEqual(model.screen, .result, "Grading never moves on by itself")
        XCTAssertEqual(model.dailyNextTitle(after: 2), plan.items[3].title)

        model.advanceDaily()
        try await waitUntil { model.screen == .question && model.selectedQuestion?.id == plan.items[3].questionId }
        await finishPractice(model)
        XCTAssertNil(model.dailyNextTitle(after: 3), "The last item's button reads 완료")
        model.advanceDaily()
        XCTAssertEqual(model.screen, .dailyTraining)
        XCTAssertNil(model.daily.activeIndex)
        XCTAssertEqual(model.daily.plan?.isComplete, true)

        XCTAssertEqual(model.dailyStreakCount(), 1, "Finishing every item counts today")

        // The same day keeps the same, finished set.
        let again = try await freshModel(scope: scope)
        again.openDaily()
        XCTAssertEqual(again.daily.plan, model.daily.plan)
        XCTAssertEqual(again.dailyStreakCount(), 1)
        model.removeDailyStorage()
    }

    func testStreakGrowsOnlyWhenTheWholeSetIsDoneAndAccountRemovalClearsIt() async throws {
        let scope = "daily-streak-" + UUID().uuidString
        let model = try await freshModel(scope: scope)
        model.removeDailyStorage()
        let today = DailyPlanner.dayKey(Date())
        var earlier = DailyStreak()
        let yesterday = try XCTUnwrap(DailyStreak.day(before: today))
        earlier.record(try XCTUnwrap(DailyStreak.day(before: yesterday))); earlier.record(yesterday)
        let streakKey = try XCTUnwrap(model.dailyStreakKey)
        UserDefaults.standard.set(try JSONEncoder().encode(earlier), forKey: streakKey)

        model.openDaily()
        XCTAssertEqual(model.dailyStreakCount(), 2, "Yesterday's run shows before today is done")
        let plan = try XCTUnwrap(model.daily.plan)
        for index in plan.items.indices.dropLast() { model.completeDailyItem(index) }
        XCTAssertEqual(model.dailyStreakCount(), 2, "A partly finished day does not count")
        model.completeDailyItem(plan.items.count - 1)
        XCTAssertEqual(model.dailyStreakCount(), 3)

        let again = try await freshModel(scope: scope)
        again.loadDailyStreak()
        XCTAssertEqual(again.dailyStreakCount(), 3)
        again.removeDailyStorage()
        XCTAssertNil(UserDefaults.standard.data(forKey: streakKey))
        XCTAssertNil(UserDefaults.standard.data(forKey: try XCTUnwrap(again.dailyStorageKey)))
        XCTAssertEqual(again.dailyStreakCount(), 0)
    }

    func testMemoryRunShowsTheSetEndOnlyOnTheLastAnsweredQuestion() async throws {
        let api = try DemoExamAPI(outcome: "completed", storageScope: UUID().uuidString)
        let connection = RhythmConnection(api: api, profileId: UUID(), demo: true, generation: UUID())
        defer { if let folder = try? LocalStore(scope: connection.scope).root { try? FileManager.default.removeItem(at: folder) } }
        let game = MelodyRunModel(connection: connection, stageMode: true); defer { game.stop() }
        await game.prepareContent(); await game.prepareDailyPool()
        game.newDailySet(difficulty: .beginner)
        for index in 0..<game.setCount {
            try await waitUntil { game.page == .playing && !game.advancing }
            XCTAssertEqual(game.setIndex, index)
            game.finish()
            XCTAssertEqual(game.page, .result)
            XCTAssertEqual(game.showsSetEnd, index == game.setCount - 1)
            guard index < game.setCount - 1 else { break }
            game.next()
            // The next question loads for about a second while the answered one stays on screen.
            XCTAssertEqual(game.page, .result)
            XCTAssertTrue(game.advancing)
            XCTAssertFalse(game.showsSetEnd, "Moving to the last question must not show the set's end button")
        }
    }

    func testDailyMinigamesOpenAWholeSet() async throws {
        let api = try DemoExamAPI(outcome: "completed", storageScope: UUID().uuidString)
        let connection = RhythmConnection(api: api, profileId: UUID(), demo: true, generation: UUID())
        defer { if let folder = try? LocalStore(scope: connection.scope).root { try? FileManager.default.removeItem(at: folder) } }

        let memory = MelodyRunModel(connection: connection, stageMode: true); defer { memory.stop() }
        await memory.prepareContent()
        memory.newDailySet(difficulty: .beginner)
        XCTAssertTrue(memory.setExcerpts.isEmpty, "A Daily set waits for the pool that keeps the stairs out")
        memory.error = nil
        await memory.prepareDailyPool()
        let memoryPool = try XCTUnwrap(memory.dailyPool)
        XCTAssertFalse(memoryPool.stageMemorySources.isEmpty)
        memory.newDailySet(difficulty: .beginner)
        XCTAssertNil(memory.error)
        XCTAssertEqual(memory.setExcerpts.count, MemoryDifficulty.beginner.barPlan.count)
        XCTAssertTrue(memory.setExcerpts.allSatisfy { !memoryPool.stageMemorySources.contains($0.sourceId) }, "Daily never plays a stair melody")
        XCTAssertFalse(memory.isLastRound, "The Daily item ends after the set's last question, not the first")

        let rhythm = RhythmPuzzleModel(connection: connection, stageMode: true); defer { rhythm.close() }
        await rhythm.prepareContent(); await rhythm.prepareDailyPool()
        let rhythmPool = try XCTUnwrap(rhythm.dailyPool)
        rhythm.newDailySet(difficulty: .beginner)
        XCTAssertNil(rhythm.error)
        let draft = try XCTUnwrap(rhythm.draft)
        XCTAssertGreaterThan(draft.setIds.count, 1)
        XCTAssertEqual(draft.index, 0)
        let rounds = try XCTUnwrap(rhythm.catalog).rounds.filter { draft.setIds.contains($0.id) }
        XCTAssertEqual(rounds.count, draft.setIds.count)
        XCTAssertTrue(rounds.allSatisfy { !rhythmPool.stageRhythmQuestions.contains($0.questionId) }, "Daily never plays a stair question")
    }

    func testOfflineSamplePackHoldsADailySetOutsideTheStairs() throws {
        let course: DrillStageCourse = try DemoContent.decode("drill-stage-sets-v3", forceSmall: true)
        let memory = try JSONDecoder().decode(MemoryCatalog.self, from: DemoContent.data("memory-run-v3", forceSmall: true))
        let pool = DailyMinigamePool(course: course, memory: memory)
        var rng = SystemRandomNumberGenerator()
        for level in MemoryDifficulty.allCases {
            let set = try memory.makeSet(level: level, excludedSourceIds: pool.stageMemorySources, using: &rng)
            XCTAssertEqual(set.map(\.bars), level.barPlan)
        }
        let rhythm: RhythmCatalog = try DemoContent.decode("rhythm-puzzle-v4", forceSmall: true)
        for level in MemoryDifficulty.allCases {
            XCTAssertTrue(rhythm.rounds.contains { $0.level == level.rawValue && !pool.stageRhythmQuestions.contains($0.questionId) }, "\(level)")
        }
    }

    func testLosingTheNetworkClosesOnlyServerItemsAndTheEndButtonSkipsThem() async throws {
        let model = try await freshModel(scope: "daily-offline-" + UUID().uuidString)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey: key) }
        model.openDaily()
        let plan = try XCTUnwrap(model.daily.plan)
        let memory = try XCTUnwrap(plan.items.firstIndex { $0.kind == .memoryRun })
        let key = model.dailyStorageKey
        // A signed-in account stays "connected" when airplane mode is turned on later.
        model.demo = false; NetworkStatus.shared.online = false
        defer { model.demo = true; NetworkStatus.shared.online = true }
        XCTAssertFalse(model.dailyAvailable(plan.items[memory]))
        XCTAssertFalse(plan.items.filter { $0.kind != .memoryRun }.contains(where: model.dailyAvailable))
        XCTAssertNil(plan.firstOpen(available: model.dailyAvailable))
        XCTAssertNil(model.dailyNextTitle(after: memory), "Nothing else can open offline, so the button reads 완료")
        model.startDailyItem(try XCTUnwrap(plan.items.firstIndex { $0.kind == .practice }))
        XCTAssertNil(model.daily.activeIndex, "A closed row does not start")

        NetworkStatus.shared.online = true
        XCTAssertNotNil(model.dailyNextTitle(after: memory))
        if let key { UserDefaults.standard.removeObject(forKey: key) }
    }

    func testLeavingAnItemKeepsItOpenAndPracticeOutsideTheSetIsUnaffected() async throws {
        let model = try await freshModel(scope: "daily-leave-" + UUID().uuidString)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey: key) }
        model.openDaily()
        let plan = try XCTUnwrap(model.daily.plan)
        model.startDailyItem(2)
        try await waitUntil { model.screen == .question }
        XCTAssertEqual(model.dailyPracticeItem?.id, 2)
        model.navigate(model.questionLibraryScreen)
        XCTAssertEqual(model.screen, .dailyTraining)
        XCTAssertNil(model.daily.activeIndex)
        XCTAssertEqual(model.daily.plan?.completedCount, 0)

        model.startDailyItem(0); model.exitDailyItem()
        XCTAssertNil(model.daily.presentedGame)
        XCTAssertFalse(model.daily.plan?.items[0].completed ?? true, "Closing a minigame early leaves it open")

        // The same question chosen from the Practice library is not a Daily Training item.
        model.navigate(.home)
        await model.choose(try XCTUnwrap(plan.items[2].questionId), mode: .practice)
        XCTAssertNil(model.dailyPracticeItem)
        XCTAssertNotEqual(model.questionLibraryScreen, .dailyTraining)
        if let key = model.dailyStorageKey { UserDefaults.standard.removeObject(forKey: key) }
    }
}
