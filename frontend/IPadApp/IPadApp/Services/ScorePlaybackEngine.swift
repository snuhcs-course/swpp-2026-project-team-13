import Foundation
import AVFoundation
import AudioToolbox

@MainActor protocol ScorePlaybackEngine: AnyObject {
    func prepare(main: MusicScore, scale: MusicScore, plan: PlaybackPlan) throws
    func pause()
    func resume()
}

@MainActor final class PianoPlayback: ObservableObject, ScorePlaybackEngine {
    @Published private(set) var isPlaying = false
    @Published private(set) var cursor = PlaybackCursor()
    @Published private(set) var message = "재생 준비 중"
    @Published private(set) var scaleKey: KeySignature?
    @Published private(set) var scaleStartedAt: Date?
    @Published private(set) var scaleDuration: TimeInterval = 0
    var showsScaleNotice: Bool { prepared && cursor.index == 0 }
    var onCursor: ((PlaybackCursor) throws -> Void)?
    var onError: ((Error) -> Void)?
    var voiceId = "grand-piano"
    private let audioGraph: PianoAudioGraph
    private var engine: AVAudioEngine { audioGraph.engine }
    private var sampler: AVAudioUnitSampler { audioGraph.piano }
    private var metronome: AVAudioUnitSampler { audioGraph.click }
    private var transport: PianoSequenceTransport?
    private var sequencer: AVAudioSequencer? { transport?.sequencer }
    private var loadedIndex: Int?
    private struct SegmentAudio {
        var piano: [MusicEvent]; var clicks: [MusicEvent]; var ticks: Int
    }
    private var preparedAudio: [Int:SegmentAudio] = [:]
    private var audioLeadTicks = 0
    private var scaleLeadTicks = 0
    /// The key's scale always plays at one fixed tempo; the question keeps its own tempo.
    private func bpm(_ index: Int, _ plan: PlaybackPlan) -> Double { index == 0 ? PlaybackPlan.scaleQuarterBpm : plan.tempoBpm }
    private func leadTicks(_ index: Int) -> Int { index == 0 ? scaleLeadTicks : audioLeadTicks }
    private(set) var sequenceCreationCount = 0
    var loadedSegmentIndex: Int? { loadedIndex }
    private var main: MusicScore?
    private var scale: MusicScore?
    private var plan: PlaybackPlan?
    private var runner: Task<Void, Never>?
    private var prepared = false
    private var waitAnchor: TimeInterval?
    private var waitInitialMs = 0
    // Start of the sounding segment (system uptime) and the offset it resumed from.
    private var segmentAnchor: (uptime: TimeInterval, offset: TimeInterval)?
    private var graphNeedsRebuild = true
    private var playbackGeneration = UUID()
    private(set) var tutorialSuspended = false
    private var instrumentURL: URL?
    private var clickURL: URL?
    private var instrumentProgram: UInt8 = 0
    private var bankMSB: UInt8 = 121
    private var bankLSB: UInt8 = 0
    private var outputGain: Float = 1
    private var noteVelocity = 80
    var canSkipWritingWait: Bool { prepared && isPlaying && cursor.canSkipForward }
    var canAdvancePlayback: Bool {
        prepared && isPlaying && !tutorialSuspended &&
        (cursor.canSkipForward || (cursor.phase == "segment" && (cursor.index == 0 || cursor.index == 11)))
    }

    init(graph: PianoAudioGraph = PianoAudioGraph()) { audioGraph = graph }

    // Forward remains available while listening. The last segment advances to
    // its final writing allowance, rather than silently submitting the answer.
    func advancePlayback() {
        guard canAdvancePlayback else { return }
        if cursor.index == 0 { jump(to:1); return }
        if cursor.index == 11 {
            playbackGeneration = UUID(); runner?.cancel(); runner = nil
            waitAnchor = nil; segmentAnchor = nil; silence(); isPlaying = false
            cursor.phase = "gap"; cursor.shortenedGap = nil; cursor.segmentOffsetMs = nil
            cursor.remainingWaitMs = plan?.steps.last?.pauseAfterMs ?? 120_000
            do { try onCursor?(cursor); resume() }
            catch { pause(); onError?(error) }
            return
        }
        skipWritingWait()
    }

    func skipWritingWait() {
        guard prepared, isPlaying else { return }
        checkpointWait()
        var next = cursor
        guard next.skipForward() else { return }
        // Stop the active sequencer and cancel its runner before scheduling a
        // single replacement. Repeated taps update that pending target safely.
        playbackGeneration = UUID(); runner?.cancel(); runner = nil
        waitAnchor = nil; segmentAnchor = nil; silence(); isPlaying = false; cursor = next
        // Keep the live audio graph warm. Loading the piano bank again on
        // every tap would make the requested short lead feel much longer.
        message = "\(next.index + 1) / 11 재생 준비 · 1.5초"
        do { try onCursor?(cursor); resume() }
        catch { pause(); onError?(error) }
    }

    // Practice only: replay one of the 11 segments from its beginning, then continue in order.
    func jump(to index: Int) {
        guard !tutorialSuspended, prepared, (0...11).contains(index) else { return }
        playbackGeneration = UUID(); runner?.cancel(); runner = nil
        waitAnchor = nil; segmentAnchor = nil; silence(); isPlaying = false; scaleStartedAt = nil
        cursor = PlaybackCursor(index: index, phase: "segment")
        do { try onCursor?(cursor); resume() }
        catch { pause(); onError?(error) }
    }

    func prepare(main: MusicScore, scale: MusicScore, plan: PlaybackPlan) throws {
        prepared = false; pause()
        try plan.validate()
        if let count = plan.countIn {
            guard count.beatsPerMeasure == main.timeSignature.numerator, count.beatUnit == main.timeSignature.denominator,
                  scale.timeSignature == main.timeSignature, scale.measures == plan.scale.toMeasure,
                  main.measures == 8 else { throw SolfegeError.invalidScore("예비박과 문제의 박자표가 다릅니다.") }
        }
        struct Bank: Decodable { var sha256:String; var sizeBytes:Int }
        let choices: InstrumentChoices = try Bundled.decode("instruments")
        guard let voice = choices.voices.first(where: { $0.id == voiceId }) else {
            throw SolfegeError.invalidScore("음원 리소스가 없습니다. 음원이 포함된 최신 앱으로 설치해 주세요.")
        }
        if voiceId == "grand-piano" {
            let piano = try ClassicalPiano.load()
            instrumentURL = piano.url; instrumentProgram = piano.program; bankMSB = piano.bankMsb; bankLSB = piano.bankLsb
            outputGain = pow(10,piano.gainDb/20); noteVelocity = Int(piano.noteVelocity)
        } else {
            guard let url = Bundle.main.url(forResource:"GeneralUser-GS",withExtension:"sf2") else { throw SolfegeError.invalidScore("음원 리소스가 없습니다.") }
            let bank: Bank = try Bundled.decode("instrument-bank")
            let data = try Data(contentsOf:url)
            guard data.count == bank.sizeBytes, data.sha256 == bank.sha256 else { throw SolfegeError.invalidScore("SOUND_BANK_UNAVAILABLE: 음원 리소스가 손상되었습니다.") }
            instrumentURL = url; instrumentProgram = voice.program; bankMSB = 121; bankLSB = 0
            outputGain = pow(10,voice.gainDb / 20); noteVelocity = plan.velocity
        }
        clickURL = nil
        if let count = plan.countIn {
            guard let url = Bundle.main.url(forResource:count.profileId,withExtension:"wav") else { throw SolfegeError.invalidScore("예비박 소리 리소스가 없습니다.") }
            clickURL = url
        }
        self.main = main; self.scale = scale; self.plan = plan
        // As in the minigames, reserve output startup time before the first
        // MIDI event. A click at beat zero can be lost while I/O starts.
        audioLeadTicks = MelodyTimeline.ticks(milliseconds: MelodyTimeline.audioLeadMilliseconds, bpm: plan.tempoBpm)
        scaleLeadTicks = MelodyTimeline.ticks(milliseconds: MelodyTimeline.audioLeadMilliseconds, bpm: PlaybackPlan.scaleQuarterBpm)
        scaleKey = scale.keySignature; scaleStartedAt = nil
        scaleDuration = Double(scale.totalTicks)/480*60/PlaybackPlan.scaleQuarterBpm
        preparedAudio = [:]
        for i in 0...11 { preparedAudio[i] = try segmentAudio(index:i) }
        try rebuildAudioGraph()
        prepared = true; message = "스케일·예비박·11개 구간이 준비되었어요"
    }
    // A sampler is rebuilt after leaving a problem or an audio interruption. Reusing a
    // stopped I/O graph can leave a running sequencer connected to a silent instrument.
    private func rebuildAudioGraph() throws {
        engine.stop(); transport?.stop(); transport = nil; loadedIndex = nil
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback,mode:.default,options:[])
        try audio.setActive(true)
        guard let url = instrumentURL else { throw SolfegeError.invalidScore("SOUND_BANK_UNAVAILABLE") }
        try audioGraph.rebuild(bank:url,program:instrumentProgram,bankMSB:bankMSB,bankLSB:bankLSB,clickURL:clickURL,gain:outputGain)
        transport = PianoSequenceTransport(graph:audioGraph)
        sequenceCreationCount += 1
        engine.prepare(); graphNeedsRebuild = false
    }
    func audioConfigurationChanged(_ notification: Notification) {
        guard let changed = notification.object as? AVAudioEngine, changed === engine, !engine.isRunning else { return }
        invalidateAudio()
    }
    func invalidateAudio() { pause(); graphNeedsRebuild = true; engine.pause() }
    func stopForPreparation() { prepared = false; invalidateAudio() }
    func restore(_ cursor: PlaybackCursor) {
        self.cursor = cursor
        message = cursor.index > 11 ? "필기 시간 종료 · 답안을 제출해 주세요" : "재생을 누르면 멈춘 곳부터 이어져요"
    }
    private func countIn(index:Int) -> CountInPlayback? {
        guard let count = plan?.countIn, count.beforeStepOrders.contains(index) else { return nil }
        return count
    }
    private func segmentAudio(index:Int) throws -> SegmentAudio {
        guard let plan, let main, let scale else { throw SolfegeError.invalidScore("PLAYBACK_PREPARE_FAILED") }
        let score = index == 0 ? scale : main
        let from = index == 0 ? 1 : plan.steps[index-1].fromMeasure
        let through = index == 0 ? plan.scale.toMeasure : plan.steps[index-1].toMeasure
        let events = try score.segment(from:from,through:through)
        let ticks = (through-from+1)*score.ticksPerMeasure
        let count = countIn(index:index)
        let prefix = count?.totalTicks ?? 0
        let lead = leadTicks(index)
        let piano = events.map { MusicEvent(midi:$0.midi,onset:$0.onset+prefix+lead,duration:$0.duration) }
        let clicks = count.map { count in
            (0..<(count.measures*count.beatsPerMeasure)).map {
                MusicEvent(midi:60,onset:$0*count.ticksPerBeat+lead,duration:min(40,count.ticksPerBeat))
            }
        } ?? []
        return SegmentAudio(piano:piano,clicks:clicks,ticks:ticks+prefix+lead)
    }
    private func sequence(index: Int) throws -> PianoSequenceTransport {
        if loadedIndex == index, let transport { return transport }
        guard let transport, let audio = preparedAudio[index], let plan else { throw SolfegeError.invalidScore("PLAYBACK_PREPARE_FAILED") }
        // Seeking to another section must not detach a MusicSequence from a
        // live render graph. Reuse the same stopped tracks, as in the games.
        let count = countIn(index:index)
        try transport.configure(piano:audio.piano,clicks:audio.clicks,totalTicks:audio.ticks,bpm:bpm(index,plan),
                                pianoVelocity:UInt8(noteVelocity),clickVelocity:UInt8(count?.velocity ?? 70),
                                accentVelocity:UInt8(count?.accentVelocity ?? 110))
        loadedIndex = index
        return transport
    }
    private func checkpointSegment() {
        guard let anchor = segmentAnchor, cursor.phase == "segment" else { return }
        cursor.segmentOffsetMs = max(0, Int((anchor.offset + ProcessInfo.processInfo.systemUptime - anchor.uptime) * 1000))
    }
    private func checkpointWait() {
        if let anchor = waitAnchor {
            cursor.remainingWaitMs = max(0,Int(ceil(Double(waitInitialMs)-(ProcessInfo.processInfo.systemUptime-anchor)*1000)))
        }
    }
    private func wait(_ milliseconds:Int,label:String,releaseTail:Bool = false) async throws {
        waitInitialMs = cursor.remainingWaitMs ?? milliseconds
        waitAnchor = ProcessInfo.processInfo.systemUptime
        cursor.remainingWaitMs = waitInitialMs
        try onCursor?(cursor)
        var released = !releaseTail
        while (cursor.remainingWaitMs ?? 0) > 0 {
            try Task.checkCancellation()
            let remaining = cursor.remainingWaitMs ?? 0
            let seconds = cursor.shortenedGap == true ? String(format:"%.1f",Double(remaining)/1000) : String((remaining+999)/1000)
            message = "\(cursor.shortenedGap == true ? "\(cursor.index + 1) / 11 재생 준비" : label) · \(seconds)초"
            // Natural piano release occupies the beginning of the prescribed pause, not extra time.
            if !released, remaining <= waitInitialMs-min(plan?.releaseTailMs ?? 0,waitInitialMs) {
                silence(); released = true
            }
            try await Task.sleep(for:.milliseconds(min(remaining,cursor.shortenedGap == true || !released ? 50 : 1000)))
            checkpointWait()
            try onCursor?(cursor)
        }
        if releaseTail { silence() }
        waitAnchor = nil; cursor.remainingWaitMs = nil
    }
    func resume() {
        guard !tutorialSuspended, prepared, !isPlaying, cursor.index <= 11 else { return }
        let generation = UUID(); playbackGeneration = generation
        isPlaying = true
        runner = Task { [weak self] in
            await Task.yield()
            guard let self, let plan else { return }
            do {
                try Task.checkCancellation()
                guard generation == playbackGeneration else { throw CancellationError() }
                if graphNeedsRebuild { try rebuildAudioGraph() }
                try AVAudioSession.sharedInstance().setActive(true)
                if cursor.index == 0, cursor.phase == "initial" {
                    try await wait(plan.initialDelayMs ?? 0,label:"시작 대기")
                    cursor.phase = "segment"; try onCursor?(cursor)
                }
                while cursor.index <= 11 {
                    try Task.checkCancellation()
                    guard generation == playbackGeneration else { throw CancellationError() }
                    let index = cursor.index
                    if cursor.phase != "gap" {
                        guard let score = (index == 0 ? self.scale : self.main) else { throw SolfegeError.invalidScore("PLAYBACK_PREPARE_FAILED") }
                        let audio = try sequence(index:index)
                        let count = countIn(index:index)
                        let bars = index == 0 ? plan.scale.toMeasure-plan.scale.fromMeasure+1 : plan.steps[index-1].toMeasure-plan.steps[index-1].fromMeasure+1
                        let countTicks = count?.totalTicks ?? 0
                        let tempo = bpm(index,plan)
                        let seconds = Double(bars*score.ticksPerMeasure+countTicks) / 480 * 60 / tempo
                        let countSeconds = Double(countTicks) / 480 * 60 / tempo
                        // A segment paused part-way continues from where it stopped.
                        let offset = min(seconds, Double(cursor.segmentOffsetMs ?? 0) / 1000)
                        let leadSeconds = Double(leadTicks(index)) / 480 * 60 / tempo
                        let startDelay = offset > 0 ? 0 : leadSeconds
                        // Saved offsets describe music, excluding startup silence.
                        // A genuine resume seeks past the lead, without adding it again.
                        audio.prepareToPlay(seconds:offset > 0 ? offset+leadSeconds : 0)
                        let section = index == 0 ? "스케일 제시" : "\(index) / 11 · \(plan.steps[index-1].fromMeasure)–\(plan.steps[index-1].toMeasure)마디"
                        message = offset < countSeconds ? count.map { "예비박 · \($0.beatsPerMeasure)/\($0.beatUnit) · \($0.beatsPerMeasure)박" } ?? section : section
                        try audio.start()
                        let began = ProcessInfo.processInfo.systemUptime
                        segmentAnchor = (began+startDelay, offset)
                        if index == 0 { scaleStartedAt = Date().addingTimeInterval(startDelay-offset) }
                        if countTicks > 0, offset < countSeconds {
                            try await Task.sleep(for:.seconds(countSeconds-offset+startDelay))
                            message = section
                        }
                        let remaining = max(0,seconds-offset+startDelay-(ProcessInfo.processInfo.systemUptime-began))
                        if remaining > 0 { try await Task.sleep(for:.seconds(remaining)) }
                        audio.stop(); segmentAnchor = nil; cursor.segmentOffsetMs = nil
                        if index == 0 { scaleStartedAt = nil }
                        sampler.sendController(123,withValue:0,onChannel:0)
                        metronome.sendController(123,withValue:0,onChannel:0)
                        cursor.phase = "gap"; cursor.remainingWaitMs = nil; cursor.shortenedGap = nil; try onCursor?(cursor)
                    }
                    let gap = index == 0 ? plan.pauseAfterScaleMs : plan.steps[index-1].pauseAfterMs
                    let label = index == 0 ? "예비박까지" : index == 11 ? "마지막 필기 시간" : "필기 시간"
                    try await wait(gap,label:label,releaseTail:true)
                    cursor.index += 1; cursor.phase = "segment"; cursor.shortenedGap = nil; try onCursor?(cursor)
                }
                message = "필기 시간 종료 · 답안을 제출해 주세요"
                isPlaying = false; engine.pause()
            } catch is CancellationError { }
            catch { if generation == playbackGeneration { pause(); onError?(error) } }
        }
    }
    private func silence() {
        transport?.stop()
        for unit in [sampler,metronome] {
            unit.sendController(120,withValue:0,onChannel:0)
            unit.sendController(123,withValue:0,onChannel:0)
        }
    }
    func suspendForTutorial() {
        guard !tutorialSuspended else { return }
        tutorialSuspended = true
        pause()
    }
    func finishTutorial(resumePlayback: Bool) {
        guard tutorialSuspended else { return }
        tutorialSuspended = false
        if resumePlayback { resume() }
    }
    func pause() {
        let wasPlaying = isPlaying
        isPlaying = false
        playbackGeneration = UUID()
        runner?.cancel(); runner = nil
        checkpointWait(); waitAnchor = nil
        checkpointSegment(); segmentAnchor = nil
        // Keep a healthy engine and its loaded instrument warm for user pause.
        // Backgrounding/interruption explicitly invalidates it instead.
        silence(); scaleStartedAt = nil
        if prepared, cursor.index <= 11 {
            if wasPlaying { do { try onCursor?(cursor) } catch { onError?(error) } }
            message = "일시 정지 · 재생하면 멈춘 곳부터 이어져요"
        }
    }
}
