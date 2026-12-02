import Foundation
import AVFoundation

/// Menu key sounds: the four home keys (F·G·A·B, left to right) and the minigame stairs.
///
/// These are feedback sounds, not answer input. They never share an engine with the
/// question player, the review player or a minigame: each of those owns its graph and may
/// rebuild or invalidate it while navigating. This player owns a tiny engine of its own,
/// so a navigation right after a tap does not cut the note, and it never stops, pauses
/// or reconfigures anyone else's audio.
///
/// The selected instrument is rendered offline once per voice into short buffers, then
/// the large sound bank is released again. Playing a key is a buffer schedule only.
final class MenuKeySound: @unchecked Sendable {
    static let shared = MenuKeySound()
    static let enabledKey = "sori.menuKeySound"

    /// Home keys from the left: Daily Training, Minigames, Practice, Exam.
    static let homeNotes: [UInt8] = [65, 67, 69, 71]
    /// A stair key plays its own letter. The stairs are labelled C1–D5; they sound two
    /// octaves higher (C3–D7) so the bottom keys are audible on an iPad speaker.
    static func stairNote(letter: String, octave: Int) -> UInt8? {
        let steps = ["C":0,"D":2,"E":4,"F":5,"G":7,"A":9,"B":11]
        guard let step = steps[letter] else { return nil }
        let midi = 12 * (octave + 3) + step
        return (0...127).contains(midi) ? UInt8(midi) : nil
    }
    static var allNotes: [UInt8] {
        let stairs = DrillStairs.stages.compactMap { stairNote(letter: $0.letter, octave: $0.octave) }
        return Array(Set(homeNotes + stairs)).sorted()
    }

    private let queue = DispatchQueue(label: "solfege.menu-key-sound", qos: .userInitiated)
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    // Queue-confined state.
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private var buffers: [UInt8: AVAudioPCMBuffer] = [:]
    private var renderedVoice: String?
    private var resetObserver: NSObjectProtocol?

    private init() {
        // After a media-services reset every engine object is stale. Rebuild on next use.
        resetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
            self?.queue.async { self?.engine = nil; self?.players = [] }
        }
    }

    static var enabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }
    static var selectedVoice: String {
        if let saved = UserDefaults.standard.string(forKey: "sori.voice") { return saved }
        let choices: InstrumentChoices? = try? Bundled.decode("instruments")
        return choices?.defaultVoice ?? "grand-piano"
    }

    /// Renders the selected voice ahead of the first tap. Cheap when already rendered.
    func prepare() {
        guard Self.enabled else { return }
        let voice = Self.selectedVoice
        queue.async { [self] in _ = renderIfNeeded(voice) }
    }

    /// Plays one menu note. Silent, never throwing, when audio is unavailable.
    func play(_ note: UInt8) {
        guard Self.enabled else { return }
        let voice = Self.selectedVoice
        queue.async { [self] in
            // Never sound late: a tap before the voice is ready only starts preparing it.
            guard renderedVoice == voice, !buffers.isEmpty else { _ = renderIfNeeded(voice); return }
            guard let buffer = buffers[note], let player = startedPlayer() else { return }
            player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !player.isPlaying { player.play() }
        }
    }

    // MARK: Queue-confined

    private func renderIfNeeded(_ voice: String) -> Bool {
        if renderedVoice == voice, !buffers.isEmpty { return true }
        buffers = [:]; renderedVoice = nil
        do {
            buffers = try render(voice: voice, notes: Self.allNotes)
            renderedVoice = voice
            return true
        } catch {
            return false
        }
    }

    private func render(voice: String, notes: [UInt8]) throws -> [UInt8: AVAudioPCMBuffer] {
        let sound = try MenuVoice(id: voice)
        let graph = PianoAudioGraph()
        try graph.rebuild(bank: sound.url, program: sound.program, bankMSB: sound.msb, bankLSB: sound.lsb,
                          clickURL: nil, gain: sound.gain, offlineFormat: format)
        try graph.engine.start()
        defer { graph.engine.stop() }
        let rate = format.sampleRate
        let held = AVAudioFrameCount(rate * 0.42), tail = AVAudioFrameCount(rate * 0.38)
        let gap = AVAudioFrameCount(rate * 0.6)
        let scratch = AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat, frameCapacity: 1024)!
        var result: [UInt8: AVAudioPCMBuffer] = [:]
        for note in notes {
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: held + tail) else { continue }
            graph.piano.startNote(note, withVelocity: sound.velocity, onChannel: 0)
            try renderInto(out, frames: held, graph: graph, scratch: scratch)
            graph.piano.stopNote(note, onChannel: 0)
            try renderInto(out, frames: held + tail, graph: graph, scratch: scratch)
            fadeOut(out, frames: AVAudioFrameCount(rate * 0.08))
            result[note] = out
            // Let the release ring out unheard so it never leaks into the next buffer.
            try discard(gap, graph: graph, scratch: scratch)
        }
        return result
    }

    private func renderInto(_ out: AVAudioPCMBuffer, frames target: AVAudioFrameCount,
                            graph: PianoAudioGraph, scratch: AVAudioPCMBuffer) throws {
        while out.frameLength < target {
            let count = min(scratch.frameCapacity, target - out.frameLength)
            guard try graph.engine.renderOffline(count, to: scratch) == .success else { throw MenuSoundError.render }
            for channel in 0..<Int(format.channelCount) {
                let source = scratch.floatChannelData![min(channel, Int(scratch.format.channelCount) - 1)]
                (out.floatChannelData![channel] + Int(out.frameLength)).update(from: source, count: Int(scratch.frameLength))
            }
            out.frameLength += scratch.frameLength
        }
    }
    private func discard(_ frames: AVAudioFrameCount, graph: PianoAudioGraph, scratch: AVAudioPCMBuffer) throws {
        var left = frames
        while left > 0 {
            let count = min(scratch.frameCapacity, left)
            guard try graph.engine.renderOffline(count, to: scratch) == .success else { throw MenuSoundError.render }
            left -= min(left, max(1, scratch.frameLength))
        }
    }
    private func fadeOut(_ buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) {
        let length = Int(buffer.frameLength), fade = min(Int(frames), length)
        guard fade > 0 else { return }
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = buffer.floatChannelData![channel]
            for i in 0..<fade { samples[length - fade + i] *= Float(fade - i) / Float(fade) }
        }
    }

    /// A running engine with two voices, so a quick second tap does not chop the first.
    private func startedPlayer() -> AVAudioPlayerNode? {
        do {
            let session = AVAudioSession.sharedInstance()
            // Every player in the app uses .playback. Never deactivate the session here:
            // that would silence question or game audio that is still running.
            if session.category != .playback { try session.setCategory(.playback, mode: .default, options: []) }
            try session.setActive(true)
            if engine == nil {
                let engine = AVAudioEngine()
                players = (0..<2).map { _ in AVAudioPlayerNode() }
                for player in players {
                    engine.attach(player)
                    engine.connect(player, to: engine.mainMixerNode, format: format)
                    player.volume = 0.7
                }
                engine.prepare()
                self.engine = engine
            }
            guard let engine else { return nil }
            // An interruption or route change stops this engine; restart it on demand.
            if !engine.isRunning { try engine.start() }
            let player = players[nextPlayer % players.count]
            nextPlayer += 1
            return player
        } catch {
            engine = nil; players = []
            return nil
        }
    }
}

private enum MenuSoundError: Error { case render, unavailable }

/// The same bank, program and gain the question player uses for this voice.
private struct MenuVoice {
    var url: URL, program: UInt8, msb: UInt8, lsb: UInt8, gain: Float, velocity: UInt8
    init(id: String) throws {
        if id == "grand-piano" {
            let piano = try ClassicalPiano.load()
            url = piano.url; program = piano.program; msb = piano.bankMsb; lsb = piano.bankLsb
            gain = pow(10, piano.gainDb / 20); velocity = piano.noteVelocity
        } else {
            struct Bank: Decodable { var sha256: String; var sizeBytes: Int }
            let choices: InstrumentChoices = try Bundled.decode("instruments")
            let bank: Bank = try Bundled.decode("instrument-bank")
            guard let choice = choices.voices.first(where: { $0.id == id }),
                  let resource = Bundle.main.url(forResource: "GeneralUser-GS", withExtension: "sf2") else { throw MenuSoundError.unavailable }
            let bytes = try Data(contentsOf: resource, options: .mappedIfSafe)
            guard bytes.count == bank.sizeBytes, bytes.sha256 == bank.sha256 else { throw MenuSoundError.unavailable }
            url = resource; program = choice.program; msb = 121; lsb = 0
            gain = pow(10, choice.gainDb / 20); velocity = 80
        }
    }
}
