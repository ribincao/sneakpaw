import AVFoundation
import os

/// Synthesizes the purr and the key sounds. There are no audio files.
final class CatSound {
    private struct Voice { var age: Float = 0, pitch: Float, body: Float, decay: Float, level: Float, click: Float }
    private struct State {
        var purr: Float = 0, breath: Float = 0
        var voices: [Voice] = []
    }
    private let shared = OSAllocatedUnfairLock(initialState: State())
    private let engine = AVAudioEngine()
    private var ready = false
    private var quietSince = Date()
    var finish = KeyboardStyle.buttermilk
    var enabled = UserDefaults.standard.bool(forKey: "sounds") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "sounds")
            if !enabled { engine.pause(); shared.withLock { $0 = State() } }
        }
    }

    func purr(_ level: Float, breath: Float) {
        guard enabled else { return }
        shared.withLock { $0.purr = level; $0.breath = breath }
        if level > 0.05 { wake() }
        // Release the audio device when the cat has nothing to say.
        if engine.isRunning && Date().timeIntervalSince(quietSince) > 4 { engine.pause() }
    }

    func tap(_ code: UInt16, _ force: Float) {
        guard enabled else { return }
        // Pitch, hollow body, decay and click for each keyboard's material.
        let tone: (Float, Float, Float, Float)
        switch finish {
        case .buttermilk: tone = (310, 0.8, 70, 0.35)
        case .graphite: tone = (420, 0.5, 95, 0.6)
        case .sakura: tone = (380, 0.7, 80, 0.3)
        case .matcha: tone = (640, 0.75, 48, 0.3)
        case .glacier: tone = (980, 0.7, 40, 0.45)
        case .retro: tone = (260, 0.45, 110, 1.0)
        case .walnut: tone = (210, 1.0, 58, 0.25)
        }
        let wide: Float = code == 49 || code == 36 ? 0.72 : 1
        let drift = 0.94 + 0.12*Float(code%11)/10
        play(Voice(pitch: tone.0*wide*drift, body: tone.1, decay: tone.2, level: 0.20*force, click: tone.3))
    }

    func thud() {
        guard enabled else { return }
        play(Voice(pitch: 92, body: 1.3, decay: 22, level: 0.45, click: 0.5))
    }

    private func play(_ voice: Voice) {
        shared.withLock { if $0.voices.count < 12 { $0.voices.append(voice) } }
        wake()
    }

    private func wake() {
        quietSince = Date()
        guard !engine.isRunning else { return }
        if !ready {
            ready = true
            let rate = Float(engine.outputNode.outputFormat(forBus: 0).sampleRate)
            guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1) else { return }
            let fill = Self.synthesizer(rate: rate, shared)
            let source = AVAudioSourceNode(format: format) { _, _, count, list in
                let buffers = UnsafeMutableAudioBufferListPointer(list)
                fill(buffers[0].mData!.assumingMemoryBound(to: Float.self), Int(count))
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
        }
        try? engine.start()
    }

    private static func synthesizer(rate: Float, _ shared: OSAllocatedUnfairLock<State>) -> (UnsafeMutablePointer<Float>, Int) -> Void {
        var level: Float = 0, breath: Float = 0, phase: Float = 0
        var low: Float = 0, lower: Float = 0, warm: Float = 0
        var seed: UInt32 = 0x2545F491
        func noise() -> Float {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Float(Int32(bitPattern: seed))/Float(Int32.max)
        }
        return { out, count in
            let state = shared.withLock { s -> State in
                let copy = s
                for i in s.voices.indices { s.voices[i].age += Float(count)/rate }
                s.voices.removeAll { $0.age*$0.decay > 9 }
                return copy
            }
            for n in 0..<count {
                level += (state.purr - level)*2.5/rate
                breath += (state.breath - breath)*8/rate
                // A purr is a train of soft bursts, about 25 a second, lower while breathing in.
                phase += (24.5 - 2.4*breath)/rate
                if phase >= 1 { phase -= 1 }
                let burst = exp(-phase*5.5)*(1 - exp(-phase*60))
                low += (noise() - low)*(2 * .pi*420/rate)
                lower += (low - lower)*(2 * .pi*300/rate)
                let throat = lower*7*burst + 0.35*sin(2 * .pi*phase*3)*burst
                warm += (throat - warm)*(2 * .pi*900/rate)
                var sample = warm*level*0.32*(0.72 + 0.28*breath)
                for v in state.voices {
                    let t = v.age + Float(n)/rate, w = 2 * .pi*v.pitch*t
                    let ring = sin(w)*v.body + 0.45*sin(w*2.41)*exp(-t*v.decay*0.8) + 0.2*sin(w*4.13)*exp(-t*v.decay*2)
                    sample += v.level*(ring*exp(-t*v.decay) + v.click*noise()*exp(-t*700))
                }
                out[n] = tanh(sample)
            }
        }
    }

    /// Render without a device so the film tool can measure the sound.
    static func render(seconds: Float, purr: Float) -> [Float] {
        let rate: Float = 48000, sound = CatSound(), fill = synthesizer(rate: rate, sound.shared)
        var samples = [Float](repeating: 0, count: Int(seconds*rate)), at = 0
        while at < samples.count {
            let count = min(480, samples.count - at), t = Float(at)/rate
            sound.shared.withLock { $0.purr = purr; $0.breath = sin(t*2) }
            samples.withUnsafeMutableBufferPointer { fill($0.baseAddress! + at, count) }
            at += count
        }
        return samples
    }
}
