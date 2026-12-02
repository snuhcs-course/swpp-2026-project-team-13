import Foundation
import AVFoundation

// Shared by iPad playback and the macOS offline audio regression check.
final class PianoAudioGraph {
    private(set) var engine = AVAudioEngine()
    private(set) var piano = AVAudioUnitSampler()
    private(set) var click = AVAudioUnitSampler()
    private var outputGain: Float = 1

    // Quiescing I/O before sequence edits is essential. Ease the mixer down
    // before pausing instead of cutting a non-zero piano waveform. This bounded
    // 12 ms transition has no callbacks/tasks that can stop a newer request.
    func fadeBeforePause() {
        guard engine.isRunning, !engine.isInManualRenderingMode else { return }
        let initial = engine.mainMixerNode.outputVolume
        guard initial > 0 else { return }
        for step in 1...6 {
            engine.mainMixerNode.outputVolume = initial * Float(6-step)/6
            Thread.sleep(forTimeInterval:0.002)
        }
    }
    func restoreOutputGain() { engine.mainMixerNode.outputVolume = outputGain }
    // This owner covers sampler-only players too, not just sequenced playback.
    // Quiesce callbacks before any of the attached node properties are released.
    deinit { engine.stop() }

    func rebuild(bank: URL, program: UInt8, bankMSB: UInt8, bankLSB: UInt8,
                 clickURL: URL?, gain: Float, offlineFormat: AVAudioFormat? = nil) throws {
        engine.stop()
        engine = AVAudioEngine()
        piano = AVAudioUnitSampler()
        click = AVAudioUnitSampler()
        engine.attach(piano)
        engine.attach(click)
        engine.connect(piano,to:engine.mainMixerNode,format:nil)
        engine.connect(click,to:engine.mainMixerNode,format:nil)
        try load(bank,label:"피아노") {
            try piano.loadSoundBankInstrument(at:bank,program:program,bankMSB:bankMSB,bankLSB:bankLSB)
        }
        if let clickURL {
            try load(clickURL,label:"예비박") { try click.loadAudioFiles(at:[clickURL]) }
        }
        outputGain = gain
        restoreOutputGain()
        if let offlineFormat {
            try engine.enableManualRenderingMode(.offline,format:offlineFormat,maximumFrameCount:4096)
        }
        engine.prepare()
    }
    private func load(_ file:URL,label:String,operation:() throws -> Void) throws {
        do { try operation() }
        catch {
            let cause=error as NSError
            throw NSError(domain:"Solfege.AudioGraph",code:cause.code,userInfo:[
                NSLocalizedDescriptionKey:"\(label) 음원을 불러오지 못했습니다. \(file.lastPathComponent) (\(cause.domain) \(cause.code))",
                NSUnderlyingErrorKey:cause
            ])
        }
    }

}
