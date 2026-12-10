import Accelerate
import AVFoundation
import Synchronization

/// Spectrum of what's playing, read from the master ring on the main thread (~30 fps while visible).
@MainActor
final class Spectrum {
    static let log2n = 12, size = 1 << log2n
    static let points = 120, minF = 20.0, maxF = 20000.0, floor: Float = -90
    let master: Master
    private let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2))!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    private(set) var levels = [Float](repeating: floor, count: points)
    private var last = 0

    init(master: Master) { self.master = master }

    /// dB (0 = full scale) at `points` log-spaced frequencies; falls back slowly like a meter.
    func update() -> [Float] {
        let w = master.written.load(ordering: .acquiring)
        defer { last = w }
        guard w != last else { // nothing new (silence or stopped): let it fall
            levels = levels.map { max(Self.floor, $0 - 1.5) }; return levels
        }
        let n = Self.size, ring = master.ring, mask = Master.ringSize - 1
        // ponytail: reads while the IO thread writes; a torn frame is one frame of display. Fine for a meter.
        var x = (0..<n).map { ring[(w - n + $0) & mask] }
        vDSP.multiply(x, window, result: &x)
        var re = [Float](repeating: 0, count: n / 2), im = re, power = re
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                x.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2)) }
                vDSP_fft_zrip(setup, &split, 1, vDSP_Length(Self.log2n), FFTDirection(FFT_FORWARD))
                split.imagp[0] = 0 // packed Nyquist
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(n / 2))
            }
        }
        let norm = 20 * log10(Float(n) / 2), binHz = master.sampleRate / Double(n)
        for i in 0..<Self.points {
            let lo = Self.freq(Double(i) - 0.5), hi = Self.freq(Double(i) + 0.5)
            let a = max(1, Int(lo / binHz)), b = min(n / 2 - 1, max(a, Int(hi / binHz)))
            let p = power[a...b].max() ?? 0
            let db = max(Self.floor, 10 * log10(max(p, 1e-12)) - norm)
            levels[i] = db > levels[i] ? db : max(db, levels[i] - 1.5) // fast rise, ~45 dB/s fall
        }
        return levels
    }

    static func freq(_ point: Double) -> Double { minF * pow(maxF / minF, point / Double(points - 1)) }
}

/// A plain sine at -20 dBFS, so you can hear what a frequency sounds like. Not equalized (our own
/// process is excluded from capture), so it's an honest reference.
@MainActor
final class Tone {
    static let shared = Tone()
    private let engine = AVAudioEngine()
    private let state = ToneState()
    private var node: AVAudioSourceNode?
    private(set) var playing: Double?

    func play(_ freq: Double) {
        state.freq.store(freq.bitPattern, ordering: .relaxed)
        state.target.store(Float(0.1).bitPattern, ordering: .relaxed)
        playing = freq
        if node == nil {
            let fs = engine.outputNode.outputFormat(forBus: 0).sampleRate
            let format = AVAudioFormat(standardFormatWithSampleRate: fs, channels: 2)!
            let st = state
            let n = AVAudioSourceNode(format: format) { _, _, frames, abl in
                st.render(UnsafeMutableAudioBufferListPointer(abl), frames: Int(frames), fs: fs); return noErr
            }
            engine.attach(n); engine.connect(n, to: engine.mainMixerNode, format: format)
            node = n
        }
        if !engine.isRunning { try? engine.start() }
    }

    func stop() {
        state.target.store(0, ordering: .relaxed) // fades out in the render block; no click
        playing = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in if playing == nil { engine.stop() } }
    }
}

private final class ToneState: @unchecked Sendable {
    let freq = Atomic<UInt64>(Double(440).bitPattern)
    let target = Atomic<UInt32>(0)
    private var phase = 0.0, amp: Float = 0

    func render(_ bufs: UnsafeMutableAudioBufferListPointer, frames: Int, fs: Double) {
        let step = 2 * .pi * Double(bitPattern: freq.load(ordering: .relaxed)) / fs
        let goal = Float(bitPattern: target.load(ordering: .relaxed))
        for f in 0..<frames {
            amp += (goal - amp) * 0.002 // ~10 ms fade
            let v = amp * Float(sin(phase))
            phase += step; if phase > 2 * .pi { phase -= 2 * .pi }
            for b in bufs { b.mData?.assumingMemoryBound(to: Float.self)[f] = v }
        }
    }
}
