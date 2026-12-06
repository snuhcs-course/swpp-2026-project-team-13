import XCTest
import SwiftUI
@testable import IPadApp

@MainActor final class BetaReadinessIntegrationTests: XCTestCase {
    func testLeavingSelfAssessmentDiscardsThePracticeAndCompletedOnesAreReadOnlyHistory() async throws {
        let scope="beta-history-"+UUID().uuidString
        let model=AppModel(demoScope:scope); model.demo=true
        defer { model.player.pause(); try? LocalStore(scope:scope).removeAll() }
        await model.connect()
        let question=try XCTUnwrap(model.questions.first?.id)
        let month=ActivityCalendar.monthKey(Date())
        await model.choose(question,mode:.practice); await model.begin(); await model.start(); model.player.pause(); await model.submit()
        XCTAssertNil(model.error)
        let abandoned=try XCTUnwrap(model.session?.id)
        XCTAssertEqual(model.resumablePractice?.id,abandoned)
        XCTAssertTrue(model.practiceReviewNeedsExitConfirmation)
        // Leaving before the self-assessment is complete discards the whole Practice.
        model.leavePracticeReview()
        XCTAssertNil(model.resumablePractice)
        XCTAssertFalse(model.history.contains { $0.id == abandoned })
        await model.refreshActivity(month:month)
        XCTAssertFalse(model.accountActivity?.records.contains { $0.id == abandoned && model.showsInHistory($0) } ?? false)

        await model.choose(question,mode:.practice); await model.begin(); await model.start(); model.player.pause(); await model.submit()
        let done=try XCTUnwrap(model.session?.id)
        model.togglePracticeError(measure:1,type:.pitch)
        let finished=await model.finishPracticeAssessment()
        XCTAssertTrue(finished); XCTAssertNil(model.error)
        await model.refreshActivity(month:month)
        let item=try XCTUnwrap(model.accountActivity?.records.first { $0.id == done })
        XCTAssertTrue(item.completed); XCTAssertTrue(model.showsInHistory(item))
        model.navigate(.history); await model.openActivityRecord(item)
        XCTAssertNil(model.error); XCTAssertEqual(model.screen,.result)
        XCTAssertTrue(model.resultFromHistory); XCTAssertTrue(model.resultIsReadOnly)
        XCTAssertFalse(model.practiceReviewNeedsExitConfirmation)
        model.leavePracticeReview(); XCTAssertEqual(model.screen,.history)
        XCTAssertTrue(model.history.contains { $0.id == done }, "Completed Practice stays in history")
    }

    func testResetClearsOnlyTheCurrentMinigameStairs() async throws {
        let model=AppModel(demoScope:"beta-reset-"+UUID().uuidString); model.demo=true
        await model.connect()
        let root=try LocalStore(scope:try XCTUnwrap(model.rhythmConnection?.scope)).root
        let store=try DrillStairsStore(root:root)
        var progress=DrillStairsProgress(); progress.clear(1); progress.clear(2)
        try store.save(progress)
        let sentinel=root.appendingPathComponent("preserved-learning-record.txt")
        try Data("keep".utf8).write(to:sentinel)
        let reset=await model.resetMinigameProgress()
        XCTAssertTrue(reset); XCTAssertTrue(try store.load().cleared.isEmpty)
        XCTAssertFalse(try store.load().blackKeyPressed(above:1))
        XCTAssertEqual(try Data(contentsOf:sentinel),Data("keep".utf8))
        try FileManager.default.removeItem(at:sentinel)
    }
    func testFixedStagesAndTheirScoresPrepareWithoutNetworkRequests() async throws {
        let config=URLSessionConfiguration.ephemeral; config.protocolClasses=[DeliveryAppProtocol.self]
        let http=URLSession(configuration:config)
        let api=try HTTPExamAPI(base:URL(string:"https://installed-\(UUID().uuidString.lowercased()).example/api/v1/")!,token:"test",session:http)
        let connection=RhythmConnection(api:api,profileId:UUID(),demo:false,generation:UUID())
        let root=try LocalStore(scope:connection.scope).root
        var requests=0
        DeliveryAppProtocol.respond={ _ in requests += 1; throw URLError(.notConnectedToInternet) }
        defer { DeliveryAppProtocol.respond=nil; http.invalidateAndCancel(); try? FileManager.default.removeItem(at:root) }
        XCTAssertTrue(InstalledMinigames.available)
        let stairs=DrillStairsModel(connection:connection,root:root)
        await stairs.prepareCourse(); XCTAssertNil(stairs.error)
        let course=try XCTUnwrap(stairs.course)
        let memory=MelodyRunModel(connection:connection,stageMode:true)
        let rhythm=RhythmPuzzleModel(connection:connection,stageMode:true)
        defer { memory.stop(); rhythm.close() }
        let memorySet=try XCTUnwrap(course.stages.first { $0.game == .memoryRun })
        let rhythmSet=try XCTUnwrap(course.stages.first { $0.game == .rhythmPuzzle })
        try await memory.prepareStage(memorySet.questions)
        try await rhythm.prepareStage(rhythmSet.questions)
        XCTAssertNil(memory.error); XCTAssertNil(rhythm.error)
        XCTAssertEqual(rhythm.catalog?.version,"rhythm-puzzle-installed-v2")
        XCTAssertEqual(requests,0,"The fixed course, notation and source XML must all be installed")
    }

    // The installed catalogs hold only stair questions, and Daily Training leaves every stair question
    // out. Daily must therefore draw from the server bank while the stairs keep their installed course.
    func testDailyMinigamesDrawFromTheServerBankBesideTheInstalledStairs() async throws {
        let base=URL(string:"https://daily-\(UUID().uuidString.lowercased()).example/api/v1/")!
        let config=URLSessionConfiguration.ephemeral; config.protocolClasses=[DeliveryAppProtocol.self]
        let http=URLSession(configuration:config)
        let api=try HTTPExamAPI(base:base,token:"test",session:http)
        let connection=RhythmConnection(api:api,profileId:UUID(),demo:false,generation:UUID())
        let storage=try LocalStore(scope:connection.scope)
        let cache=try ImmutableContentCache(scope:api.scope)
        defer {
            DeliveryAppProtocol.respond=nil; http.invalidateAndCancel()
            try? FileManager.default.removeItem(at:storage.root); try? FileManager.default.removeItem(at:cache.root)
        }
        XCTAssertTrue(InstalledMinigames.available)
        var files:[String:Data]=[:]
        for name in ["memory-run-v3","memory-groove-v2","rhythm-puzzle-v4","rhythm-engraving-v4"] {
            files[name+".json"]=try DemoContent.data(name,forceSmall:true)
        }
        let assets=files.mapValues { bytes in ContentAsset(url:base.appendingPathComponent("content/assets/\(bytes.sha256)/"),sha256:bytes.sha256,sizeBytes:bytes.count,contentType:"application/json") }
        let manifest=try ContractJSON.encoder().encode(ContentManifest(version:1,assets:assets))
        var requested=Set<String>()
        DeliveryAppProtocol.respond={ request in
            let last=try XCTUnwrap(request.url?.lastPathComponent)
            if last == "manifest" { return ("application/json",manifest) }
            let entry=try XCTUnwrap(files.first { $0.value.sha256 == last },"Unexpected request \(request.url!)")
            requested.insert(entry.key)
            return (request.value(forHTTPHeaderField:"Accept")!,entry.value)
        }
        let installedRhythm=try ContractJSON.decoder().decode(RhythmCatalog.self,from:InstalledMinigames.data("rhythm-puzzle-v4.json"))

        // The stairs' own model still starts from the installed catalog, before any request.
        let stairMemory=MelodyRunModel(connection:connection,stageMode:true); defer { stairMemory.stop() }
        XCTAssertNotNil(stairMemory.catalog)
        XCTAssertTrue(requested.isEmpty)

        let memory=MelodyRunModel(connection:connection,stageMode:true,installedContent:false); defer { memory.stop() }
        XCTAssertNil(memory.catalog,"Daily must not start from the installed stair-only catalog")
        await memory.prepareContent(); await memory.prepareDailyPool()
        XCTAssertNil(memory.error)
        let memoryPool=try XCTUnwrap(memory.dailyPool)
        let stairCourse=try await DrillStageCourse.current(connection:connection)
        XCTAssertEqual(memoryPool,DailyMinigamePool(course:stairCourse,memory:memory.catalog),"Daily leaves out the installed stairs' questions")
        memory.newDailySet(difficulty:.beginner)
        XCTAssertNil(memory.error)
        XCTAssertEqual(memory.setExcerpts.count,MemoryDifficulty.beginner.barPlan.count)
        XCTAssertTrue(memory.setExcerpts.allSatisfy { !memoryPool.stageMemorySources.contains($0.sourceId) })

        let rhythm=RhythmPuzzleModel(connection:connection,stageMode:true,installedContent:false); defer { rhythm.close() }
        XCTAssertNil(rhythm.catalog)
        await rhythm.prepareContent(); await rhythm.prepareDailyPool()
        XCTAssertNil(rhythm.error)
        XCTAssertNotEqual(rhythm.catalog?.version,installedRhythm.version)
        let rhythmPool=try XCTUnwrap(rhythm.dailyPool)
        rhythm.newDailySet(difficulty:.beginner)
        XCTAssertNil(rhythm.error)
        let draft=try XCTUnwrap(rhythm.draft)
        XCTAssertGreaterThan(draft.setIds.count,1)
        let rounds=try XCTUnwrap(rhythm.catalog).rounds.filter { draft.setIds.contains($0.id) }
        XCTAssertEqual(rounds.count,draft.setIds.count)
        XCTAssertTrue(rounds.allSatisfy { !rhythmPool.stageRhythmQuestions.contains($0.questionId) })
        XCTAssertEqual(requested,Set(files.keys),"Daily reads the server catalogs, not the installed ones")
    }

    func testWritingKeepsFooterLockedAcrossSuccessiveStrokesAndUnlocksAfterLift() async throws {
        let drawing=DrawingController()
        drawing.beginUsingTool(); XCTAssertTrue(drawing.suppressesControls)
        drawing.endUsingTool()
        try await Task.sleep(for:.milliseconds(200))
        drawing.beginUsingTool()
        try await Task.sleep(for:.milliseconds(200))
        XCTAssertTrue(drawing.suppressesControls,"The previous stroke's release must be canceled")
        drawing.endUsingTool(); try await Task.sleep(for:.milliseconds(500))
        XCTAssertFalse(drawing.suppressesControls)
        drawing.beginUsingTool(); drawing.freeze(true)
        XCTAssertFalse(drawing.suppressesControls)
    }

    func testApprovedAccountScreensRenderOnBothIPadWidths() async throws {
        let scope="beta-account-"+UUID().uuidString
        let model=AppModel(demoScope:scope); model.demo=true
        await model.connect(); XCTAssertNil(model.error)
        await model.refreshActivity(month:ActivityCalendar.monthKey(Date()))
        XCTAssertNil(model.activityError)
        model.demo=false // Render real-account actions, not the deliberately retained test fixture badge.
        for size in [CGSize(width:1024,height:744),CGSize(width:1194,height:810),CGSize(width:1366,height:1000)] {
            for (name,view) in [("settings",AnyView(SettingsView(model:model))),
                                ("history",AnyView(HistoryView(model:model))),
                                ("profile",AnyView(AccountProfileView(model:model))),
                                ("practice",AnyView(PracticeEntryView(model:model)))] {
                let renderer=ImageRenderer(content:view.frame(width:size.width,height:size.height)); renderer.scale=1
                let image=try XCTUnwrap(renderer.uiImage)
                XCTAssertEqual(image.size,size)
                let attachment=XCTAttachment(image:image); attachment.name="beta-"+name+"-"+String(Int(size.width))
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }
}
