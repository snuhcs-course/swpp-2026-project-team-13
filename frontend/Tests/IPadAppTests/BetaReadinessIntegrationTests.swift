import XCTest
import SwiftUI
@testable import IPadApp

@MainActor final class BetaReadinessIntegrationTests: XCTestCase {
    func testSubmittedPracticeCanBeReviewedFromHistoryWithoutReopeningCompletedEdits() async throws {
        let scope="beta-history-"+UUID().uuidString
        let model=AppModel(demoScope:scope); model.demo=true
        defer { model.player.pause(); try? LocalStore(scope:scope).removeAll() }
        await model.connect()
        let question=try XCTUnwrap(model.questions.first?.id)
        await model.choose(question,mode:.practice); await model.begin(); await model.start(); model.player.pause(); await model.submit()
        XCTAssertNil(model.error)
        let submitted=try XCTUnwrap(model.session?.id)
        XCTAssertNil(model.resumablePractice)
        await model.refreshActivity(month:ActivityCalendar.monthKey(Date()))
        let item=try XCTUnwrap(model.accountActivity?.records.first { $0.id == submitted })
        XCTAssertFalse(item.completed)
        // A new unsubmitted problem may replace the slot, never the submitted answer.
        model.navigate(.home)
        await model.choose(question,mode:.practice); await model.begin()
        model.navigate(.history); await model.openActivityRecord(item)
        XCTAssertNil(model.error); XCTAssertEqual(model.screen,.result)
        XCTAssertTrue(model.resultFromHistory); XCTAssertFalse(model.resultIsReadOnly)
        model.togglePracticeError(measure:1,type:.pitch)
        let finished=await model.finishPracticeAssessment()
        XCTAssertTrue(finished); XCTAssertEqual(model.screen,.history)
        await model.openActivityRecord(item)
        XCTAssertTrue(model.resultIsReadOnly)
        let before=model.session?.selfAssessment
        model.togglePracticeError(measure:2,type:.rhythm)
        await model.savePracticeAssessment(completed:false)
        XCTAssertNil(model.session?.practiceEdits)
        XCTAssertEqual(model.session?.selfAssessment?.revision,before?.revision)
        model.leavePracticeReview(); XCTAssertEqual(model.screen,.history)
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
        XCTAssertEqual(rhythm.catalog?.version,"rhythm-puzzle-installed-v1")
        XCTAssertEqual(requests,0,"The fixed course, notation and source XML must all be installed")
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
