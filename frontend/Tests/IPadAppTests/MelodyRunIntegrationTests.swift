import XCTest
import SwiftUI
import AVFoundation
@testable import IPadApp

@MainActor final class MelodyRunIntegrationTests: XCTestCase {
    func testMemoryAllowsMutedEntryDuringReferenceAndPreservesSelectedBar() async throws {
        let game=makeGame(mode:.memory)
        defer { game.stop() }
        await game.start()
        try await waitUntil({ game.phase == .listen && game.canEnter })
        XCTAssertFalse(game.canReplay,"Restarting the reference is available after the first listen")
        let round=try XCTUnwrap(game.round)
        let target=try XCTUnwrap(game.answers?.next(in:game.measure))
        game.keyDown(round.targets[target].midi);game.keyUp(round.targets[target].midi)
        XCTAssertNotNil(game.answers?.pitches[target])
        game.selectBar(2)
        try await waitUntil({ game.canReplay })
        XCTAssertEqual(game.measure,2,"The reference clock must not move the answer cursor back")
    }
    func testWrongSubmissionsStayOnTheBoardUntilThirdAttemptRevealsAnswer() async throws {
        let game=makeGame(mode:.memory)
        defer { game.stop() }
        await game.start(); try await waitUntil({game.canEnter})
        game.submit()
        XCTAssertEqual(game.page,.playing); XCTAssertEqual(game.submissionCount,1)
        XCTAssertFalse(game.answerRevealed)
        XCTAssertEqual(game.message,"음정이 일치하지 않아요. 다시 들어보세요.")
        game.submit()
        XCTAssertEqual(game.page,.playing); XCTAssertEqual(game.submissionCount,2)
        XCTAssertFalse(game.answerRevealed)
        game.submit()
        XCTAssertEqual(game.page,.result); XCTAssertTrue(game.answerRevealed)
        await game.start()
        XCTAssertEqual(game.submissionCount,0); XCTAssertFalse(game.answerRevealed)
    }
    func testCorrectingAnAnswerFinishesWithoutRevealingIt() async throws {
        let game=makeGame(mode:.memory)
        defer { game.stop() }
        await game.start(); try await waitUntil({game.canEnter})
        game.submit()
        let round=try XCTUnwrap(game.round)
        for _ in round.targets {
            if let target=game.answers?.next(in:game.measure) {
                game.keyDown(round.targets[target].midi); game.keyUp(round.targets[target].midi)
            }
        }
        XCTAssertTrue(game.allEntered)
        game.submit()
        XCTAssertEqual(game.page,.result); XCTAssertEqual(game.answers?.result.accuracy,100)
        XCTAssertFalse(game.answerRevealed)
    }
    private func makeGame(mode: MelodyMode, early: Bool = false) -> MelodyRunModel {
        let game = MelodyRunModel()
        game.selection = "Batchellor-Charmbury-1884a_1-1-018"
        game.settings.mode = mode; game.settings.bars = 2; game.settings.bpm = 180
        game.settings.gapMeasures = 1; game.settings.inputBars = 1; game.settings.advanceEarly = early
        return game
    }
    private func waitUntil(_ predicate: ()->Bool, seconds: Double = 15) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime+seconds
        while !predicate(), ProcessInfo.processInfo.systemUptime < deadline { try await Task.sleep(for:.milliseconds(20)) }
        XCTAssertTrue(predicate(),"Game did not reach the expected audio-clock phase")
    }
    func testMemoryAndBothGroovePoliciesCompleteWithPerfectResults() async throws {
        for (mode,early) in [(MelodyMode.memory,false),(.groove,false),(.groove,true)] {
            let game = makeGame(mode:mode,early:early)
            await game.start(); XCTAssertNil(game.error)
            let round = try XCTUnwrap(game.round)
            let deadline = ProcessInfo.processInfo.systemUptime+15
            while game.page == .playing, ProcessInfo.processInfo.systemUptime < deadline {
                if game.canEnter, let answers = game.answers, let target = answers.next(in:game.measure) {
                    let pitch = round.targets[target].midi
                    game.keyDown(pitch); game.keyUp(pitch)
                }
                if mode == .memory, game.allEntered { game.finish() }
                try await Task.sleep(for:.milliseconds(25))
            }
            XCTAssertEqual(game.page,.result); XCTAssertNil(game.error)
            XCTAssertEqual(game.answers?.result.accuracy,100)
            game.replay(user:false); XCTAssertNotNil(game.replaying)
            game.replay(user:true); XCTAssertEqual(game.replaying,"내 연주")
            game.stopReplay(); XCTAssertNil(game.replaying)
            game.stop()
        }
    }
    func testPauseDuringRecallPreservesInputAndAllowsUndoAfterResuming() async throws {
        let game = makeGame(mode:.memory)
        defer { game.stop() }
        await game.start(); XCTAssertNil(game.error)
        // Entry is also possible during listening now; this test specifically
        // covers free recall, which resumes without another count-in.
        try await waitUntil({game.canReplay})
        let target = try XCTUnwrap(game.answers?.next(in:game.measure))
        let pitch = try XCTUnwrap(game.round?.targets[target].midi)
        game.keyDown(pitch); game.keyUp(pitch)
        let before = game.answers?.pitches
        game.pause(); XCTAssertTrue(game.paused)
        game.keyDown(99); XCTAssertEqual(game.answers?.pitches,before)
        game.resume(); XCTAssertNil(game.error); XCTAssertFalse(game.paused)
        XCTAssertEqual(game.answers?.pitches,before)
        game.undo(); XCTAssertNil(game.answers?.pitches[target])
        XCTAssertNil(game.answers?.pitches.first ?? nil)
        XCTAssertEqual(game.guidedPitch,game.round?.targets.first?.midi)
    }
    func testEndOfListeningAlreadyAcceptsGrooveInputWithoutAPreparationBar() async throws {
        let game = makeGame(mode:.groove)
        defer { game.stop() }
        await game.start(); XCTAssertNil(game.error)
        try await waitUntil({game.inputReady && game.phase == .listen})
        XCTAssertTrue(game.canEnter)
        let target = try XCTUnwrap(game.answers?.next(in:game.measure))
        let pitch = try XCTUnwrap(game.round?.targets[target].midi)
        game.keyDown(pitch); game.keyUp(pitch)
        XCTAssertEqual(game.answers?.pitches[target],pitch)
    }
    func testSelectedCompletedBarReplacesOnKeyPressAndUndoRestoresIt() async throws {
        let game = makeGame(mode:.memory)
        defer { game.stop() }
        await game.start(); try await waitUntil({game.canEnter})
        let round = try XCTUnwrap(game.round)
        let guided = try XCTUnwrap(round.targets.first?.midi)
        game.keyDown(guided); game.keyUp(guided)
        game.selectBar(1); XCTAssertEqual(game.replacementMeasure,1)
        game.keyDown(guided); game.keyUp(guided)
        XCTAssertEqual(round.targetIndices(measure:1).filter { game.answers?.pitches[$0] != nil }.count,1)
        game.clearBar()
        for i in round.targetIndices(measure:1) { game.keyDown(round.targets[i].midi); game.keyUp(round.targets[i].midi) }
        let before = try XCTUnwrap(game.answers?.pitches)
        game.selectBar(1); XCTAssertEqual(game.replacementMeasure,1)
        let first = try XCTUnwrap(round.targets.first?.midi)
        game.keyDown(first); game.keyUp(first)
        XCTAssertEqual(round.targetIndices(measure:1).filter { game.answers?.pitches[$0] != nil }.count,1)
        game.undo(); XCTAssertEqual(game.answers?.pitches,before)
        game.listenAgain(includeCountIn:false)
        try await waitUntil({game.canEnter})
        XCTAssertEqual(game.answers?.pitches,before)
        XCTAssertEqual(game.tempoLabel,"♩ = 180")
    }
    func testConnectedEngravingAndTutorialsRenderInBothOrientations() async throws {
        let game = makeGame(mode:.memory)
        await game.start(); defer { game.stop() }
        let round = try XCTUnwrap(game.round), answers = try XCTUnwrap(game.answers)
        XCTAssertEqual(MemoryGlyphInk.glyphs.count,29)
        for width in [CGFloat(834),1194] {
            let content = VStack {
                Text("정답"); MemoryPhraseView(round:round,answers:answers.pitches,reveal:true)
                Text("내 답"); MemoryPhraseView(round:round,answers:answers.pitches,markErrors:true)
            }.padding(24).frame(width:width).background(.white)
            let image = try XCTUnwrap(ImageRenderer(content:content).uiImage)
            let attachment = XCTAttachment(image:image); attachment.name = "memory-connected-\(Int(width))"; attachment.lifetime = .keepAlways; add(attachment)
        }
        let tutorial = ImageRenderer(content:TutorialWalkthrough(kind:.memoryRun,done:{}).frame(width:834,height:1000))
        XCTAssertNotNil(tutorial.uiImage)
    }
    func testExpandedPoolContainsOtherKeysClassicalAndIntermediateWithoutAdvancedDictation() {
        let game = MelodyRunModel()
        XCTAssertFalse(game.questions.isEmpty)
        XCTAssertTrue(game.questions.contains { !$0.isDemoEligible })
        XCTAssertTrue(game.questions.contains { $0.collection == "classical" })
        XCTAssertTrue(game.questions.contains { $0.collection == "intermediate" })
        XCTAssertTrue(game.catalog?.sources.allSatisfy { ["library","intermediate","classical"].contains($0.collection ?? "") } == true)
    }
    func testFourRoundBeginnerSetStoresObservationsAndReachesSummary() async throws {
        let game = MelodyRunModel()
        defer { game.stop() }
        game.difficulty = .beginner
        game.newSet()
        for index in 0..<4 {
            try await waitUntil({game.page == .playing && !game.working},seconds:12)
            XCTAssertEqual(game.setIndex,index)
            XCTAssertEqual(game.round?.score.measures,2)
            XCTAssertEqual(game.settings.bpm,60)
            XCTAssertEqual(game.keyboardRange,60...72)
            XCTAssertTrue(game.excerpt?.beginnerEligible == true)
            let given = try XCTUnwrap(game.round?.targets.first?.midi)
            XCTAssertNil(game.answers?.pitches.first ?? nil)
            XCTAssertEqual(game.guidedPitch,given)
            game.finish() // A deliberately incomplete submission is recorded, not filled in.
            XCTAssertEqual(game.page,.result)
            XCTAssertEqual(game.answers?.result.accuracy,0)
            game.next()
        }
        XCTAssertEqual(game.page,.summary)
        XCTAssertTrue(game.setScores.allSatisfy { $0 == 0 })
        let csv = try String(contentsOf:XCTUnwrap(game.exportURL),encoding:.utf8)
        XCTAssertTrue(csv.contains("prior_pattern_exposures")); XCTAssertTrue(csv.contains("submitted"))
        XCTAssertFalse(game.storageFailed)
    }
    func testHelpOrBackgroundCancelsDelayedStart() async throws {
        let game = MelodyRunModel()
        game.newSet()
        try await waitUntil({game.working},seconds:3)
        game.pause()
        try await Task.sleep(for:.milliseconds(1100))
        XCTAssertEqual(game.page,.setup); XCTAssertFalse(game.audio.isRunning)
        game.stop()
    }
    func testBackToDifficultyStopsPendingAndActivePlayback() async throws {
        let game = MelodyRunModel(); defer { game.stop() }
        game.settings.mode = .groove; game.difficulty = .intermediate
        game.newSet()
        game.setup()
        try await Task.sleep(for:.milliseconds(1100))
        XCTAssertEqual(game.page,.setup); XCTAssertFalse(game.audio.isRunning); XCTAssertFalse(game.working)
        XCTAssertEqual(game.settings.mode,.groove); XCTAssertEqual(game.difficulty,.intermediate)
        let active = makeGame(mode:.memory); defer { active.stop() }
        await active.start(); XCTAssertEqual(active.page,.playing)
        active.setup(); XCTAssertEqual(active.page,.setup); XCTAssertFalse(active.audio.isRunning)
    }
    func testMiniGameDoesNotReplacePreparedExamAttempt() async throws {
        let exam = AppModel(); exam.demo = true
        await exam.connect(); await exam.choose(try XCTUnwrap(exam.questions.first?.id),mode:.practice); await exam.begin()
        XCTAssertNil(exam.error)
        let id = try XCTUnwrap(exam.session?.id), score = exam.mainScore
        exam.navigate(.minigames)
        let game = makeGame(mode:.memory)
        await game.start(); XCTAssertNil(game.error); game.stop()
        XCTAssertEqual(exam.session?.id,id); XCTAssertEqual(exam.mainScore,score)
        exam.navigate(.exam); await exam.start(); exam.player.pause()
        XCTAssertNil(exam.error); XCTAssertEqual(exam.session?.attempt.status,"in_progress")
    }
    func testActiveAudioCanStopReplayAndRebuildWithoutLosingLiveKeys() async throws {
        let game = makeGame(mode:.memory)
        await game.start(); XCTAssertNil(game.error)
        defer { game.stop() }
        let round = try XCTUnwrap(game.round), settings = game.settings
        game.stop()
        let events = try round.score.segment(from:1,through:1)
        let timeline = MelodyTimeline(round:round,settings:settings)
        for _ in 0..<2 {
            try game.audio.prepare()
            try game.audio.start(timeline,round:round,settings:settings)
            try await Task.sleep(for:.milliseconds(200))
            game.audio.stopClock()
            try game.audio.startOutput()
            XCTAssertTrue(game.audio.isRunning,"Recall must retain the live piano engine")
            game.audio.noteOn(60); game.audio.noteOff(60)
            for _ in 0..<2 {
                try game.audio.replay(events:events,ticks:round.score.timeSignature.ticksPerMeasure,bpm:settings.bpm)
                try await Task.sleep(for:.milliseconds(200))
                XCTAssertTrue(game.audio.isRunning)
            }
            game.audio.stop(); game.audio.stop()
            XCTAssertFalse(game.audio.isRunning)
        }
    }
    func testReferencePhraseUsesThePianoSamplerAfterCountIn() async throws {
        let graph = PianoAudioGraph(), piano = PianoTimbreProbe(), click = PianoTimbreProbe()
        let audio = MelodyRunAudio(graph:graph)
        try audio.prepare()
        let format = graph.piano.outputFormat(forBus:0)
        graph.piano.installTap(onBus:0,bufferSize:1024,format:nil) { buffer,_ in piano.append(buffer) }
        graph.click.installTap(onBus:0,bufferSize:1024,format:nil) { buffer,_ in click.append(buffer) }
        defer { audio.stop(); graph.piano.removeTap(onBus:0); graph.click.removeTap(onBus:0) }
        let score = MusicScore(tempo:180,measures:2,events:[
            MusicEvent(midi:69,onset:0,duration:1920),MusicEvent(midi:69,onset:1920,duration:1920)
        ],symbols:[])
        let round = try MelodyRound(source:MelodySource(score:score,fifths:0,mode:"major",clef:"G"),start:1,bars:2)
        var settings = MelodySettings(); settings.bpm = 180; settings.bars = 2
        let timeline = MelodyTimeline(round:round,settings:settings)
        try audio.start(timeline,round:round,settings:settings)
        let captured = try await piano.waitForNote(rate:format.sampleRate)
        let reference = try XCTUnwrap(captured,"No complete piano note arrived after the count-in")
        let afterCountIn = Array(click.snapshot().suffix(Int(format.sampleRate*0.2)))
        audio.stopClock()
        XCTAssertGreaterThan(PianoTimbreProbe.rms(reference),0.0001,"The reference must reach the SF2 piano, not the click instrument")
        XCTAssertLessThan(PianoTimbreProbe.rms(afterCountIn),0.0001,"The count-in sampler must be silent during the melody")
        XCTAssertGreaterThan(PianoTimbreProbe.power(reference,hz:440,rate:format.sampleRate),
                             4*PianoTimbreProbe.power(reference,hz:420,rate:format.sampleRate),"Reference A4 must retain its piano pitch")
        XCTAssertGreaterThan(PianoTimbreProbe.harmonicFraction(reference,rate:format.sampleRate),0.005,"A tuned sine wave is not the sampled piano")
        let engine=graph.engine, sampler=graph.piano
        for nextQuestion in [false,true] {
            piano.reset()
            if nextQuestion { try audio.start(timeline,round:round,settings:settings) }
            else { try audio.replay(events:[MusicEvent(midi:69,onset:0,duration:1920)],ticks:1920,bpm:120) }
            let capturedReplay = try await piano.waitForNote(rate:format.sampleRate)
            let replayed = try XCTUnwrap(capturedReplay,"No complete piano note arrived on replay/next question")
            audio.stopClock()
            XCTAssertTrue(graph.engine === engine && graph.piano === sampler,"Replays and next questions must retain the prepared sampler graph")
            XCTAssertGreaterThan(PianoTimbreProbe.rms(replayed),0.0001)
            XCTAssertGreaterThan(PianoTimbreProbe.harmonicFraction(replayed,rate:format.sampleRate),0.005,"Replay/next question must not revert to a sine wave")
        }
    }
    func testTimbreRegressionRejectsAPureSineWave() {
        let rate=48000.0
        let sine=(0..<12000).map { Float(sin(2*Double.pi*440*Double($0)/rate)) }
        let rich=sine.enumerated().map { index,value in value+Float(0.3*sin(2*Double.pi*880*Double(index)/rate)) }
        XCTAssertLessThan(PianoTimbreProbe.harmonicFraction(sine,rate:rate),0.005)
        XCTAssertGreaterThan(PianoTimbreProbe.harmonicFraction(rich,rate:rate),0.02)
    }
    func testTimbreWindowTracksTheOnsetInsteadOfTheDecayingTail() throws {
        for rate in [44100.0,48000] {
            let piano=(0..<Int(rate*1.4)).map { index -> Float in
                let t=Double(index)/rate, phase=2*Double.pi*440*t
                return Float(exp(-t)*sin(phase)+0.5*exp(-8*t)*sin(2*phase))
            }
            // This piano-like signal really does become nearly sinusoidal late
            // in the note. The previous suffix-after-sleep check rejected it.
            XCTAssertLessThan(PianoTimbreProbe.harmonicFraction(piano,rate:rate),0.005)
            var expected: [Float]?
            for delay in [0.05,0.8,2.0] {
                let input=Array(repeating:Float.zero,count:Int(rate*delay))+piano
                let window=try XCTUnwrap(PianoTimbreProbe.firstNoteWindow(in:input,rate:rate))
                XCTAssertGreaterThan(PianoTimbreProbe.harmonicFraction(window,rate:rate),0.005)
                if let expected { XCTAssertEqual(window,expected,"Render delay must not change the measured part of a note") }
                expected=window
            }
        }
    }
    func testTimbreWindowNeedsAudibleCompleteAudio() {
        let rate=48000.0
        let silence=Array(repeating:Float.zero,count:2400)
        let short=(0..<3000).map { Float(sin(2*Double.pi*440*Double($0)/rate)) }
        XCTAssertNil(PianoTimbreProbe.firstNoteWindow(in:silence,rate:rate))
        XCTAssertNil(PianoTimbreProbe.firstNoteWindow(in:silence+short,rate:rate))
        XCTAssertNil(PianoTimbreProbe.firstNoteWindow(in:silence,rate:0))
    }
    func testTimbreWindowRejectsASineReplayAfterAPreviousRichNote() throws {
        let rate=48000.0
        let sine=(0..<18000).map { Float(sin(2*Double.pi*440*Double($0)/rate)) }
        let previous=sine.enumerated().map { index,value in value+Float(0.3*sin(2*Double.pi*880*Double(index)/rate)) }
        let input=previous+Array(repeating:Float.zero,count:2400)+sine
        let window=try XCTUnwrap(PianoTimbreProbe.firstNoteWindow(in:input,rate:rate))
        XCTAssertLessThan(PianoTimbreProbe.harmonicFraction(window,rate:rate),0.005,
                          "A previous piano buffer must not hide a replay that became a sine wave")
    }
    func testLandscapeKeyboardAndBothClefsRender() async throws {
        let game = makeGame(mode:.memory)
        await game.start(); XCTAssertNil(game.error)
        defer { game.stop() }
        let round = try XCTUnwrap(game.round), answers = try XCTUnwrap(game.answers)
        let score = round.display(measure:1,answers:answers.pitches)
        let renderer = ImageRenderer(content:VStack(spacing:16) {
            Text("멜로디 런 · 메모리").font(.title.bold())
            MelodyStaff(score:score.0,fifths:0,clef:"G",pending:score.1)
            MelodyStaff(score:score.0,fifths:-3,clef:"F",pending:score.1)
        }.padding(24).frame(width:1194).background(.white))
        let image = try XCTUnwrap(renderer.uiImage)
        let attachment = XCTAttachment(image:image); attachment.name = "melody-run-staff-landscape"; attachment.lifetime = .keepAlways; add(attachment)
        let keyboard = MelodyPianoKeyboard(frame:CGRect(x:0,y:0,width:1146,height:280))
        keyboard.configure(range:48...72,enabled:true,onDown:{_ in},onUp:{_ in})
        XCTAssertTrue(keyboard.isMultipleTouchEnabled)
        keyboard.layer.displayIfNeeded()
        let piano = UIGraphicsImageRenderer(size:keyboard.bounds.size).image { keyboard.layer.render(in:$0.cgContext) }
        let keys = XCTAttachment(image:piano); keys.name = "melody-run-multitouch-keyboard"; keys.lifetime = .keepAlways; add(keys)
    }
}
