import Foundation
import Synchronization

/// Normalized biquad coefficients (a0 == 1).
struct Coeffs: Equatable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    /// RBJ Audio EQ Cookbook.
    init(_ band: Band, sampleRate fs: Double) {
        let f = min(max(band.freq, 10), fs * 0.45)
        let A = pow(10, band.gain / 40)
        let w = 2 * .pi * f / fs, cw = cos(w)
        let alpha = sin(w) / (2 * max(band.q, 0.05))
        var b0, b1, b2, a0, a1, a2: Double
        switch band.type {
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw); b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s; a1 = -2 * ((A - 1) + (A + 1) * cw); a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw); b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s; a1 = 2 * ((A - 1) - (A + 1) * cw); a2 = (A + 1) - (A - 1) * cw - s
        case .lowCut: // high-pass
            b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .highCut: // low-pass
            b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        }
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0; self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    /// Magnitude in dB at `freq`. Used by the curve view and tests.
    func magnitudeDB(at freq: Double, sampleRate fs: Double) -> Double {
        let w = 2 * .pi * freq / fs
        let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/// Realtime stereo EQ for one audio stream.
/// Main thread writes coefficients into the inactive bank and flips `active`;
/// the IO thread reads the active bank once per buffer. No locks, no allocations.
final class EQChain: @unchecked Sendable {
    static let maxBands = 32
    private static let bankSize = 2 + maxBands * 5 // [count, preamp, coeffs...]

    private let banks = UnsafeMutablePointer<Float>.allocate(capacity: 2 * bankSize)
    private let state = UnsafeMutablePointer<Float>.allocate(capacity: maxBands * 4)
    private let active = Atomic<Int>(0)

    init() {
        banks.initialize(repeating: 0, count: 2 * Self.bankSize)
        banks[1] = 1; banks[Self.bankSize + 1] = 1
        state.initialize(repeating: 0, count: Self.maxBands * 4)
    }

    deinit { banks.deallocate(); state.deallocate() }

    // ponytail: two banks; a second update landing inside one IO buffer can tear that one buffer.
    // Harmless for slider drags. Upgrade to a 3-bank handshake if anyone ever hears it.
    func update(_ profile: Profile, sampleRate: Double, volume: Double = 1) {
        let next = 1 - active.load(ordering: .acquiring)
        let bank = banks + next * Self.bankSize
        let bands = profile.bands.filter(\.isActive).prefix(Self.maxBands)
        bank[0] = Float(bands.count)
        bank[1] = Float(pow(10, profile.preamp / 20) * volume)
        for (i, band) in bands.enumerated() {
            let c = Coeffs(band, sampleRate: sampleRate), p = bank + 2 + i * 5
            p[0] = Float(c.b0); p[1] = Float(c.b1); p[2] = Float(c.b2); p[3] = Float(c.a1); p[4] = Float(c.a2)
        }
        active.store(next, ordering: .releasing)
    }

    /// Filters interleaved stereo `input` and adds it into `out` (interleaved, `outCh` channels).
    func process(_ input: UnsafePointer<Float>, frames: Int, into out: UnsafeMutablePointer<Float>, outCh: Int) {
        let bank = banks + active.load(ordering: .acquiring) * Self.bankSize
        let n = Int(bank[0]), pre = bank[1], coef = bank + 2
        for f in 0..<frames {
            var l = input[2 * f] * pre, r = input[2 * f + 1] * pre
            for b in 0..<n {
                let c = coef + b * 5, s = state + b * 4
                let yl = c[0] * l + s[0]
                s[0] = c[1] * l - c[3] * yl + s[1]; s[1] = c[2] * l - c[4] * yl; l = yl
                let yr = c[0] * r + s[2]
                s[2] = c[1] * r - c[3] * yr + s[3]; s[3] = c[2] * r - c[4] * yr; r = yr
            }
            if outCh == 1 { out[f] += 0.5 * (l + r) } else { out[f * outCh] += l; out[f * outCh + 1] += r }
        }
    }
}

/// Last stage before the speakers: boost, balance, then a peak limiter so boosted audio never clips.
/// Also keeps a ring of what's playing for the spectrum analyzer. One per engine, survives rebuilds.
final class Master: @unchecked Sendable {
    private let gainL = Atomic<UInt32>(Float(1).bitPattern), gainR = Atomic<UInt32>(Float(1).bitPattern)
    private var env: Float = 1 // limiter gain, IO thread only
    /// How hard the limiter pulled down in the last buffer, 0 = not at all. Read by the UI.
    let reduction = Atomic<UInt32>(0)
    let reverb = Reverb()

    static let ringSize = 8192
    let ring = UnsafeMutablePointer<Float>.allocate(capacity: ringSize)
    let written = Atomic<Int>(0)
    private(set) var sampleRate = 48000.0

    init() { ring.initialize(repeating: 0, count: Self.ringSize) }
    deinit { ring.deallocate() }

    func update(boostDB: Double, balance: Double, sampleRate: Double) {
        let g = Float(pow(10, boostDB / 20))
        // Constant level in the centre; turning toward one side fades the other out.
        gainL.store((g * Float(min(1, 1 - balance))).bitPattern, ordering: .relaxed)
        gainR.store((g * Float(min(1, 1 + balance))).bitPattern, ordering: .relaxed)
        self.sampleRate = sampleRate
    }

    /// IO thread. `out` is interleaved with `ch` channels.
    func process(_ out: UnsafeMutablePointer<Float>, frames: Int, ch: Int) {
        reverb.process(out, frames: frames, ch: ch)
        let gl = Float(bitPattern: gainL.load(ordering: .relaxed)), gr = Float(bitPattern: gainR.load(ordering: .relaxed))
        let ceiling: Float = 0.97, release: Float = 0.0005 // ~40 ms back to unity at 48 kHz
        var w = written.load(ordering: .relaxed), minEnv: Float = 1
        for f in 0..<frames {
            let i = f * ch
            var l = out[i] * gl, r = ch > 1 ? out[i + 1] * gr : l
            // Instant attack (never lets a peak through), slow release (no pumping on short peaks).
            let peak = max(abs(l), abs(r))
            let limit = peak > ceiling ? ceiling / peak : 1
            env = min(env + (1 - env) * release, limit) // drops instantly to the limit, recovers slowly
            l *= env; r *= env
            minEnv = min(minEnv, env)
            out[i] = l; if ch > 1 { out[i + 1] = r }
            ring[w & (Self.ringSize - 1)] = 0.5 * (l + r); w &+= 1
        }
        written.store(w, ordering: .releasing)
        reduction.store((1 - minEnv).bitPattern, ordering: .relaxed)
    }
}

/// Room reverb (the classic Freeverb design: 8 damped comb filters into 4 all-passes per side).
/// Parameters are atomics written by the main thread; buffers are sized once for up to 192 kHz.
final class Reverb: @unchecked Sendable {
    private static let combTune = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617], allTune = [556, 441, 341, 225]
    private static let spread = 23, maxScale = 192000.0 / 44100
    private static let slot = Int(Double(1617 + 23) * maxScale) + 1
    private let buf = UnsafeMutablePointer<Float>.allocate(capacity: 24 * Reverb.slot) // 16 combs + 8 all-passes
    private let len = UnsafeMutablePointer<Int>.allocate(capacity: 24)
    private let idx = UnsafeMutablePointer<Int>.allocate(capacity: 24)
    private let store = UnsafeMutablePointer<Float>.allocate(capacity: 16)
    private let feedback = Atomic<UInt32>(0), damp = Atomic<UInt32>(0), wet = Atomic<UInt32>(0)
    private var rate = 0.0

    init() {
        buf.initialize(repeating: 0, count: 24 * Self.slot); idx.initialize(repeating: 0, count: 24)
        len.initialize(repeating: 1, count: 24); store.initialize(repeating: 0, count: 16)
    }
    deinit { buf.deallocate(); len.deallocate(); idx.deallocate(); store.deallocate() }

    /// `room` and `damping` 0...1; `mix` 0 = off ... 1 = all reverb.
    func update(room: Double, damping: Double, mix: Double, sampleRate: Double) {
        if sampleRate != rate { // ponytail: lengths change under a running IO thread; the index clamp keeps it safe, one glitch on rate change
            rate = sampleRate
            let k = min(sampleRate / 44100, Self.maxScale)
            for i in 0..<8 {
                len[i] = max(1, Int(Double(Self.combTune[i]) * k)); len[8 + i] = max(1, Int(Double(Self.combTune[i] + Self.spread) * k))
            }
            for i in 0..<4 {
                len[16 + i] = max(1, Int(Double(Self.allTune[i]) * k)); len[20 + i] = max(1, Int(Double(Self.allTune[i] + Self.spread) * k))
            }
        }
        feedback.store(Float(0.7 + 0.28 * room).bitPattern, ordering: .relaxed)
        damp.store(Float(0.4 * damping).bitPattern, ordering: .relaxed)
        wet.store(Float(mix).bitPattern, ordering: .relaxed)
    }

    var isOn: Bool { Float(bitPattern: wet.load(ordering: .relaxed)) > 0 }

    /// IO thread. Mixes reverb into interleaved `out` in place.
    func process(_ out: UnsafeMutablePointer<Float>, frames: Int, ch: Int) {
        let mix = Float(bitPattern: wet.load(ordering: .relaxed))
        guard mix > 0 else { return }
        let fb = Float(bitPattern: feedback.load(ordering: .relaxed)), d = Float(bitPattern: damp.load(ordering: .relaxed))
        // Equal-power-ish crossfade so turning it up doesn't just make things louder.
        let dry = 1 - 0.5 * mix, wetGain = mix * 3 // Freeverb's wet scale, tamed
        for f in 0..<frames {
            let i = f * ch
            let l = out[i], r = ch > 1 ? out[i + 1] : l
            let input = (l + r) * 0.015
            var accL: Float = 0, accR: Float = 0
            for c in 0..<16 {
                let b = buf + c * Self.slot
                if idx[c] >= len[c] { idx[c] = 0 }
                let y = b[idx[c]]
                store[c] = y * (1 - d) + store[c] * d
                b[idx[c]] = input + store[c] * fb
                idx[c] += 1
                if c < 8 { accL += y } else { accR += y }
            }
            for a in 16..<24 {
                let b = buf + a * Self.slot
                if idx[a] >= len[a] { idx[a] = 0 }
                let bo = b[idx[a]], x = a < 20 ? accL : accR
                b[idx[a]] = x + bo * 0.5
                idx[a] += 1
                if a < 20 { accL = bo - x } else { accR = bo - x }
            }
            out[i] = l * dry + accL * wetGain
            if ch > 1 { out[i + 1] = r * dry + accR * wetGain }
        }
    }
}
