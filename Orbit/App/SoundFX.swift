import AVFoundation
import Foundation

/// ORBIT's sound design, v3 (2026-11-28): "HUD", the futuristic identity for ORBIT 2.0 (obsidian chrome).
/// Every sound is synthesized on the phone at launch (no files, no licenses), in stereo, from sci-fi interface
/// ingredients: phase-continuous pitch-swept chirps, soft-square data blips, saw oscillators through a resonant
/// state-variable filter (chargers and zaps), ring modulation (metallic shimmer), sub drops (weight), bit-crush
/// (digital grit), and a darkening stereo ping-pong echo (space). Played with AVAudioPlayer (the same player Rose's
/// voice uses; a second AVAudioEngine fought her microphone). Settings -> "Sound effects" turns it off ("fx").
final class SoundFX {
    static let shared = SoundFX()
    enum Cue: CaseIterable {
        case intro                                     // first: built first, the cold-launch film needs it at once
        case tap, tick, whoosh, swell, vault, coin, chimeUp, chimeDown, bell, power, success, stop
        case visionOn, scan, detect, lock, click, grab, drop, think, done, error, capture, palette
    }

    private var sounds: [Cue: Data] = [:]
    private var playing: [AVAudioPlayer] = []
    private let queue = DispatchQueue(label: "orbit.fx")
    private var lastTick = Date.distantPast
    private var held = false                   // the mic is live: effects stay quiet so they don't reach it
    private static let rate: Double = 44_100

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "fx") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "fx") }
    }

    private init() {
        // every cue builds in parallel (make() touches no shared state); the intro first and at the highest priority
        for c in Cue.allCases {
            let qos: DispatchQoS.QoSClass = c == .intro ? .userInteractive : .utility
            DispatchQueue.global(qos: qos).async {
                let st = self.make(c)
                let data: Data = SoundFX.wav(st.0, st.1)
                self.queue.async { self.sounds[c] = data }
            }
        }
    }

    /// Call once at launch: builds the sounds in the background so the first tap is instant.
    func warm() {}

    /// The mic is about to listen: silence every effect until release().
    func holdForMic() {
        queue.sync {
            held = true
            for p in playing { p.stop() }
            playing.removeAll()
        }
    }

    /// Listening is over: effects can play again.
    func release() { queue.async { self.held = false } }

    func play(_ c: Cue, volume: Float = 1, pitch: Float = 1) {
        guard Self.enabled else { return }
        if c == .tick || c == .click || c == .detect {     // rapid UI cues stay crisp, never a buzz
            let now = Date()
            guard now.timeIntervalSince(lastTick) > 0.04 else { return }
            lastTick = now
        }
        queue.async { self.start(c, volume: volume, pitch: pitch, tries: 12) }
    }

    /// Runs on the fx queue. A cue still being built (right at launch) is retried every 50 ms for a moment.
    private func start(_ c: Cue, volume: Float, pitch: Float, tries: Int) {
        guard !held else { return }
        guard let d = sounds[c] else {
            if tries > 0 {
                queue.asyncAfter(deadline: .now() + 0.05) { self.start(c, volume: volume, pitch: pitch, tries: tries - 1) }
            }
            return
        }
        guard let p = try? AVAudioPlayer(data: d) else { return }
        playing.removeAll { !$0.isPlaying }
        if playing.count > 6 { playing.first?.stop(); playing.removeFirst() }
        p.volume = volume * 0.9
        if pitch != 1 { p.enableRate = true; p.rate = pitch }
        p.play()
        playing.append(p)
    }

    // MARK: - WAV (16-bit stereo, interleaved)

    private static func wav(_ l: [Float], _ r: [Float]) -> Data {
        let n: Int = min(l.count, r.count)
        var d = Data()
        d.reserveCapacity(44 + n * 4)
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 4)); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(2); u32(44_100); u32(176_400); u16(4); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 4))
        var pcm = [Int16](repeating: 0, count: n * 2)
        for i in 0..<n {
            pcm[i * 2] = Int16(max(-1, min(1, l[i])) * 32_000)
            pcm[i * 2 + 1] = Int16(max(-1, min(1, r[i])) * 32_000)
        }
        pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return d
    }

    // MARK: - Ingredients

    private struct Noise {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        mutating func next() -> Double {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            return Double(seed % 20_000) / 10_000.0 - 1.0
        }
    }

    /// Phase-continuous oscillator: its frequency can change every sample (sweeps) without clicks.
    private struct Osc {
        var phase: Double = 0
        mutating func step(_ f: Double) -> Double {
            phase += 2.0 * Double.pi * f / SoundFX.rate
            if phase > 2.0 * Double.pi { phase -= 2.0 * Double.pi }
            return phase
        }
    }

    /// Resonant state-variable filter (Chamberlin, run twice per sample so high cutoffs stay stable).
    private struct SVF {
        var low: Double = 0
        var band: Double = 0
        mutating func run(_ x: Double, cutoff: Double, q: Double) -> (lp: Double, bp: Double, hp: Double) {
            let fc: Double = min(max(cutoff, 20), 9_000)
            let f: Double = 2.0 * sin(Double.pi * fc / (2.0 * SoundFX.rate))
            let damp: Double = 1.0 / max(0.5, q)
            var high: Double = 0
            for _ in 0..<2 {
                low += f * band
                high = x - low - damp * band
                band += f * high
            }
            return (low, band, high)
        }
    }

    private func env(_ t: Double, a: Double, d: Double) -> Double {
        if t < 0 { return 0 }
        return t < a ? t / a : exp(-(t - a) / d)
    }

    /// 0 outside [a, b], 1 inside, with 2 ms ramps (gates that don't click).
    private func gate(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let r: Double = 0.002
        if t < a || t > b { return 0 }
        return min(1, min((t - a) / r, (b - t) / r))
    }

    /// Soft square: tanh-shaped sine (hard 1 = round, 4 = buzzy).
    private func pulse(_ ph: Double, _ hard: Double = 2.5) -> Double { tanh(hard * sin(ph)) / tanh(hard) }

    /// A band-limited saw (10 harmonics): bright, never fizzy.
    private func saw(_ ph: Double) -> Double {
        var v: Double = 0
        for n in 1...10 {
            let k: Double = Double(n)
            v += sin(k * ph) / k
        }
        return v * 0.55
    }

    /// Phase of an exponential chirp f0 -> f1 over dur, then holding f1: click-free sweeps with no state.
    private func chirpPhase(_ t: Double, _ f0: Double, _ f1: Double, _ dur: Double) -> Double {
        let r: Double = f1 / f0
        if abs(r - 1) < 1e-6 { return 2.0 * Double.pi * f0 * t }
        let lr: Double = log(r)
        let tc: Double = min(t, dur)
        let base: Double = 2.0 * Double.pi * f0 * dur / lr * (pow(r, tc / dur) - 1.0)
        let tail: Double = t > dur ? 2.0 * Double.pi * f1 * (t - dur) : 0
        return base + tail
    }

    /// A digital blip: a soft-square tone with a tiny pitch drop on its attack (the "tech" edge).
    private func blip(_ t: Double, _ f: Double, len: Double, hard: Double = 2.5) -> Double {
        guard t >= 0, t < len * 7 else { return 0 }
        let bend: Double = 1.0 + 0.05 * exp(-t / 0.004)
        let ph: Double = 2.0 * Double.pi * f * bend * t
        return pulse(ph, hard) * env(t, a: 0.0012, d: len)
    }

    private func ring(_ t: Double, _ a: Double, _ b: Double) -> Double {
        sin(2.0 * Double.pi * a * t) * sin(2.0 * Double.pi * b * t)
    }

    private func crush(_ x: Double, bits: Double) -> Double {
        let s: Double = pow(2.0, bits)
        return (x * s).rounded() / s
    }

    /// Renders `secs` of stereo audio from a per-sample function returning (left, right).
    private func render(_ secs: Double, _ fill: (Double) -> (Double, Double)) -> ([Float], [Float]) {
        let n: Int = Int(secs * SoundFX.rate)
        var l = [Float](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t: Double = Double(i) / SoundFX.rate
            let s = fill(t)
            l[i] = Float(s.0)
            r[i] = Float(s.1)
        }
        return (l, r)
    }

    /// Stereo ping-pong echo: the mono sum bounces right, left, right..., each repeat quieter and darker.
    private func pingPong(_ st: ([Float], [Float]), delay: Double, feedback: Float, mix: Float,
                          repeats: Int = 4) -> ([Float], [Float]) {
        let d: Int = max(1, Int(delay * SoundFX.rate))
        let n: Int = st.0.count
        let total: Int = n + d * repeats
        var l: [Float] = st.0 + [Float](repeating: 0, count: total - n)
        var r: [Float] = st.1 + [Float](repeating: 0, count: total - n)
        var echo = [Float](repeating: 0, count: n)
        for i in 0..<n { echo[i] = (st.0[i] + st.1[i]) * 0.5 }
        var gain: Float = mix
        for k in 1...max(1, repeats) {
            var lp: Float = 0
            for i in 0..<n {
                lp += 0.5 * (echo[i] - lp)
                echo[i] = lp
            }
            let off: Int = d * k
            if k % 2 == 1 {
                for i in 0..<n { r[i + off] += echo[i] * gain }
            } else {
                for i in 0..<n { l[i + off] += echo[i] * gain }
            }
            gain *= feedback
        }
        return (l, r)
    }

    /// A short Schroeder room (4 damped combs + 2 all-passes per side, offset for width). No normalizing here.
    private func room(_ dry: ([Float], [Float]), wet: Float, size: Double = 0.8) -> ([Float], [Float]) {
        func side(_ x: [Float], _ offset: Int) -> [Float] {
            let n: Int = x.count
            let combs: [Int] = [1557, 1617, 1491, 1422].map { Int(Double($0 + offset) * size) }
            var out = [Float](repeating: 0, count: n)
            for d in combs {
                var buf = [Float](repeating: 0, count: max(1, d))
                var idx = 0
                var lp: Float = 0
                for i in 0..<n {
                    let y: Float = buf[idx]
                    lp = y * 0.55 + lp * 0.45
                    buf[idx] = x[i] + lp * 0.78
                    out[i] += y
                    idx += 1
                    if idx >= d { idx = 0 }
                }
            }
            for d in [225 + offset / 3, 556 + offset / 2] {
                var buf = [Float](repeating: 0, count: max(1, d))
                var idx = 0
                for i in 0..<n {
                    let b: Float = buf[idx]
                    let v: Float = out[i]
                    buf[idx] = v + b * 0.5
                    out[i] = -v * 0.5 + b
                    idx += 1
                    if idx >= d { idx = 0 }
                }
            }
            return out
        }
        let wl = side(dry.0, 0)
        let wr = side(dry.1, 23)
        var l = dry.0
        var r = dry.1
        for i in 0..<l.count {
            l[i] += wl[i] * wet * 0.2
            r[i] += wr[i] * wet * 0.2
        }
        return (l, r)
    }

    /// Scales to the cue's loudness, soft-clips and fades the last 4 ms (no click at the end).
    private func finish(_ st: ([Float], [Float]), peak target: Float) -> ([Float], [Float]) {
        var l = st.0
        var r = st.1
        var peak: Float = 0.0001
        for i in 0..<l.count { peak = max(peak, abs(l[i]), abs(r[i])) }
        let k: Double = Double(target / peak)
        let norm: Double = tanh(1.15)
        for i in 0..<l.count {
            l[i] = Float(tanh(Double(l[i]) * k * 1.15) / norm)
            r[i] = Float(tanh(Double(r[i]) * k * 1.15) / norm)
        }
        let fade: Int = min(l.count, Int(0.004 * SoundFX.rate))
        for j in 0..<fade {
            let i: Int = l.count - 1 - j
            let g: Float = Float(j) / Float(max(1, fade))
            l[i] *= g
            r[i] *= g
        }
        return (l, r)
    }

    // MARK: - The sounds

    private func make(_ c: Cue) -> ([Float], [Float]) {
        var nz = Noise()
        var f1 = SVF()
        var f2 = SVF()
        switch c {
        case .intro:        // the cold-launch film (synced to intro.mp4): a deep riser, the ignition at 1.53 s (frame 93):
                            // sub boom, crack and a bright chord with sparks, then the wordmark's two-note chime at 2.35 s
            let ign: Double = 92.0 / 60.0
            var osc = Osc()
            var rng = Noise(seed: 0x0B17_1A7E_C0FF_EE01)
            let sparkScale: [Double] = [2_093, 2_349.3, 2_637, 3_136, 3_520, 4_186]
            var sparks: [(Double, Double, Double)] = []
            for _ in 0..<14 {
                let at: Double = ign + 0.15 + (rng.next() * 0.5 + 0.5) * 1.9
                let f: Double = sparkScale[Int((rng.next() * 0.5 + 0.5) * 5.99)]
                let pan: Double = rng.next() * 0.5 + 0.5
                sparks.append((at, f, pan))
            }
            let dry = render(4.3) { t in
                let k: Double = min(1, t / ign)
                let pre: Double = t < ign ? 1 : exp(-(t - ign) / 0.05)
                let sub: Double = sin(self.chirpPhase(t, 32, 50, ign)) * k * k * 0.55 * pre
                let n: Double = nz.next()
                let airCut: Double = 180 * pow(14.0, k)
                let air: Double = f1.run(n, cutoff: airCut, q: 1.8).bp * k * k * 0.5 * pre
                let ck: Double = min(1, max(0, (t - (ign - 0.6)) / 0.6))
                let src: Double = self.saw(osc.step(110 + 330 * ck * ck))
                let chargeF: Double = f2.run(src, cutoff: 200 * pow(20.0, ck), q: 6).lp
                let charge: Double = t < ign ? chargeF * ck * ck * 0.35 : 0
                let ht: Double = t - ign
                let boom: Double = sin(self.chirpPhase(ht, 120, 34, 0.5)) * self.env(ht, a: 0.004, d: 0.75) * 0.95
                let crack: Double = (ht >= 0 && ht < 0.03) ? n * (1 - ht / 0.03) * 0.5 : 0
                let c1: Double = self.blip(ht, 880, len: 1.1, hard: 1.4)
                let c2: Double = self.blip(ht, 1_318.5, len: 1.0, hard: 1.4) * 0.8
                let c3: Double = self.blip(ht, 1_760, len: 0.9, hard: 1.2) * 0.6
                let c4: Double = sin(2.0 * Double.pi * 2_637 * ht) * self.env(ht, a: 0.003, d: 0.7) * 0.4
                let shine: Double = self.ring(t, 3_520, 233) * self.env(ht, a: 0.02, d: 0.5) * 0.12
                let chord: Double = (c1 + c2 + c3 + c4) * 0.16 + shine
                let wt: Double = t - 2.35
                let w1: Double = self.blip(wt, 1_568, len: 0.12, hard: 1.4)
                let w2: Double = self.blip(wt - 0.09, 2_349.3, len: 0.2, hard: 1.4)
                let chime: Double = (w1 + w2) * 0.11
                let base: Double = sub + boom + crack
                var l: Double = base + air * 0.9 + charge + chord * 0.95 + chime
                var r: Double = base + air + charge * 0.9 + chord + chime * 0.9
                for (at, f, pan) in sparks {
                    let v: Double = self.blip(t - at, f, len: 0.02, hard: 1.6) * 0.05
                    l += v * (1 - pan)
                    r += v * pan
                }
                return (l, r)
            }
            let spaced = room(dry, wet: 0.45, size: 1.0)
            return finish(pingPong(spaced, delay: 0.14, feedback: 0.45, mix: 0.25, repeats: 4), peak: 0.85)

        case .tap:          // a glass HUD touch: a 20 ms upward chirp on a crisp transient, one faint echo
            let dry = render(0.09) { t in
                let a: Double = self.env(t, a: 0.001, d: 0.018)
                let tone: Double = sin(self.chirpPhase(t, 1_900, 3_400, 0.02)) * a * 0.5
                let n: Double = nz.next()
                let hp: Double = f1.run(n, cutoff: 7_000, q: 0.7).hp
                let click: Double = t < 0.0025 ? hp * 0.5 : 0
                return (tone + click, tone * 0.9 + click)
            }
            return finish(pingPong(dry, delay: 0.045, feedback: 0.35, mix: 0.18, repeats: 2), peak: 0.32)

        case .tick:         // a micro data blip
            let dry = render(0.04) { t in
                let v: Double = self.blip(t, 4_186, len: 0.006, hard: 1.5) * 0.5
                return (v, v)
            }
            return finish(dry, peak: 0.2)

        case .click:        // digital-mechanical click: two transients and a blip
            let dry = render(0.06) { t in
                let n: Double = nz.next()
                let hp: Double = f1.run(n, cutoff: 6_000, q: 0.8).hp
                let g: Double = self.gate(t, 0, 0.0018) + self.gate(t, 0.009, 0.0108)
                let b: Double = self.blip(t - 0.009, 2_794, len: 0.008, hard: 2.0) * 0.35
                return (hp * g * 0.6 + b, hp * g * 0.5 + b)
            }
            return finish(dry, peak: 0.26)

        case .detect:       // target found: two rising blips with a metallic ring
            let dry = render(0.16) { t in
                let b1: Double = self.blip(t, 2_349.3, len: 0.018, hard: 2.0)
                let b2: Double = self.blip(t - 0.045, 3_520, len: 0.03, hard: 2.0)
                let rv: Double = self.ring(t, 3_520, 1_247) * self.env(t - 0.045, a: 0.002, d: 0.03) * 0.3
                let hi: Double = b2 + rv
                return (b1 * 0.4 + hi * 0.3, b1 * 0.3 + hi * 0.4)
            }
            return finish(pingPong(dry, delay: 0.06, feedback: 0.4, mix: 0.25, repeats: 3), peak: 0.3)

        case .whoosh:       // a hologram swipe: a resonant noise sweep left to right over a laser undertone
            let secs: Double = 0.42
            let dry = render(secs) { t in
                let k: Double = t / secs
                let cut: Double = 350 * pow(18.0, k)
                let shape: Double = sin(Double.pi * k)
                let n: Double = nz.next()
                let l: Double = f1.run(n, cutoff: cut, q: 3.5).bp * shape * (1.0 - 0.7 * k)
                let r: Double = f2.run(n, cutoff: cut * 1.04, q: 3.5).bp * shape * (0.3 + 0.7 * k)
                let laser: Double = sin(self.chirpPhase(t, 220, 1_760, secs)) * shape * 0.08
                return (l * 0.5 + laser, r * 0.5 + laser)
            }
            return finish(dry, peak: 0.36)

        case .palette:      // a HUD panel opens: a quick rise into a three-blip readout
            let notes: [Double] = [2_637, 3_136, 3_951]
            let dry = render(0.3) { t in
                let ra: Double = self.env(t, a: 0.004, d: 0.05)
                let rise: Double = sin(self.chirpPhase(t, 600, 2_400, 0.07)) * ra * 0.35
                var data: Double = 0
                for (i, f) in notes.enumerated() {
                    data += self.blip(t - 0.07 - Double(i) * 0.03, f, len: 0.012, hard: 2.2) * 0.22
                }
                return (rise + data, rise * 0.9 + data)
            }
            return finish(pingPong(dry, delay: 0.07, feedback: 0.4, mix: 0.22, repeats: 3), peak: 0.36)

        case .swell, .visionOn:   // power-up: a charging resonant riser, then the lock-in hit (optics ping for Vision)
            let charge: Double = c == .swell ? 0.75 : 0.85
            let top: Double = c == .visionOn ? 1_760 : 1_318.5
            var osc = Osc()
            let dry = render(charge + 0.9) { t in
                let k: Double = min(1, t / charge)
                let src: Double = self.saw(osc.step(70 + 160 * k * k))
                let filt: Double = f1.run(src, cutoff: 180 * pow(30.0, k), q: 4 + 6 * k).lp
                let trem: Double = 0.6 + 0.4 * sin(2.0 * Double.pi * (5 + 40 * k * k) * t)
                let riseA: Double = t < charge ? k * k : exp(-(t - charge) / 0.03)
                let riser: Double = filt * trem * riseA * 0.45
                let ht: Double = t - charge
                let sub: Double = sin(self.chirpPhase(ht, 90, 38, 0.25)) * self.env(ht, a: 0.003, d: 0.32) * 0.7
                let c1: Double = self.pulse(2.0 * Double.pi * 880 * ht, 2.0)
                let c2: Double = self.pulse(2.0 * Double.pi * top * ht, 2.0) * 0.8
                let c3: Double = sin(2.0 * Double.pi * 2_637 * ht) * 0.4
                let hit: Double = ht >= 0 ? (c1 + c2 + c3) * self.env(ht, a: 0.002, d: 0.22) * 0.16 : 0
                return (riser + sub + hit, riser * 0.92 + sub + hit)
            }
            let spaced = room(dry, wet: 0.35)
            return finish(pingPong(spaced, delay: 0.11, feedback: 0.45, mix: 0.3, repeats: 4), peak: 0.78)

        case .scan:         // a scanner: a pulsing beam sweep with data blips scattered across the stereo field
            let secs: Double = 0.95
            var rng = Noise(seed: 0x51ED_2701_9A3C_77B1)
            let scale: [Double] = [1_760, 2_093, 2_349.3, 2_637, 3_136, 3_520]
            var blips: [(Double, Double, Double)] = []
            for i in 0..<9 {
                let at: Double = 0.06 + Double(i) * 0.085 + rng.next() * 0.02
                let f: Double = scale[Int(abs(rng.next()) * 5.99)]
                let pan: Double = 0.5 + 0.5 * rng.next()
                blips.append((at, f, pan))
            }
            let dry = render(secs) { t in
                let shape: Double = sin(Double.pi * min(1, t / secs))
                let pulseA: Double = 0.55 + 0.45 * sin(2.0 * Double.pi * 22 * t)
                let beam: Double = sin(self.chirpPhase(t, 700, 2_800, 0.8)) * shape * pulseA * 0.12
                var l: Double = beam
                var r: Double = beam
                for (at, f, pan) in blips {
                    let v: Double = self.blip(t - at, f, len: 0.012, hard: 2.0) * 0.16
                    l += v * (1 - pan)
                    r += v * pan
                }
                return (l, r)
            }
            return finish(pingPong(dry, delay: 0.08, feedback: 0.4, mix: 0.22, repeats: 3), peak: 0.4)

        case .lock:         // target lock: a triple beep that resolves into a held two-tone and a thump
            let dry = render(0.42) { t in
                let b1: Double = self.blip(t, 2_217, len: 0.012)
                let b2: Double = self.blip(t - 0.05, 2_217, len: 0.012)
                let b3: Double = self.blip(t - 0.1, 2_217, len: 0.012)
                let ht: Double = t - 0.15
                let h1: Double = self.pulse(2.0 * Double.pi * 1_661 * ht, 1.8)
                let h2: Double = self.pulse(2.0 * Double.pi * 2_489 * ht, 1.8) * 0.7
                let held: Double = ht > 0 ? (h1 + h2) * self.env(ht, a: 0.003, d: 0.09) : 0
                let thump: Double = sin(self.chirpPhase(ht, 140, 50, 0.08)) * self.env(ht, a: 0.002, d: 0.07) * 0.8
                let v: Double = (b1 + b2 + b3) * 0.22 + held * 0.2 + thump
                return (v, v)
            }
            return finish(pingPong(dry, delay: 0.075, feedback: 0.35, mix: 0.2, repeats: 3), peak: 0.42)

        case .grab:         // tractor beam: a resonant upward zap
            var osc = Osc()
            let dry = render(0.16) { t in
                let k: Double = min(1, t / 0.1)
                let src: Double = self.saw(osc.step(180 + 260 * k))
                let filt: Double = f1.run(src, cutoff: 400 * pow(9.0, k), q: 7).lp
                let v: Double = filt * self.env(t, a: 0.004, d: 0.06) * 0.5
                return (v * 0.9, v)
            }
            return finish(dry, peak: 0.34)

        case .drop:         // materialize: a falling zap onto a sub thump
            var osc = Osc()
            let dry = render(0.32) { t in
                let k: Double = min(1, t / 0.09)
                let src: Double = self.saw(osc.step(440 - 260 * k))
                let filt: Double = f1.run(src, cutoff: 3_600 * pow(0.12, k), q: 6).lp
                let zap: Double = filt * self.env(t, a: 0.003, d: 0.05) * 0.45
                let tt: Double = t - 0.07
                let thump: Double = sin(self.chirpPhase(tt, 120, 45, 0.1)) * self.env(tt, a: 0.003, d: 0.09) * 0.8
                return (zap + thump, zap * 0.9 + thump)
            }
            return finish(dry, peak: 0.46)

        case .think:        // processing: a breathing filtered drone with soft data rain
            let secs: Double = 1.9
            var rng = Noise(seed: 0x7A11_0F33_C0DE_5EED)
            let scale: [Double] = [1_567.98, 1_760, 2_093, 2_349.3, 2_637, 3_136]
            var rain: [(Double, Double, Double)] = []
            for _ in 0..<16 {
                let at: Double = 0.15 + (rng.next() * 0.5 + 0.5) * 1.5
                let f: Double = scale[Int((rng.next() * 0.5 + 0.5) * 5.99)]
                let pan: Double = rng.next() * 0.5 + 0.5
                rain.append((at, f, pan))
            }
            var oa = Osc()
            var ob = Osc()
            let dry = render(secs) { t in
                let fadeOut: Double = t > 1.5 ? exp(-(t - 1.5) / 0.12) : 1
                let a: Double = min(1, t / 0.4) * fadeOut
                let cut: Double = 500 + 900 * (0.5 + 0.5 * sin(2.0 * Double.pi * 0.8 * t))
                let s1: Double = self.saw(oa.step(110))
                let s2: Double = self.saw(ob.step(110.6))
                let drone: Double = f1.run((s1 + s2) * 0.5, cutoff: cut, q: 2.5).lp
                let breath: Double = 0.75 + 0.25 * sin(2.0 * Double.pi * 1.6 * t)
                var l: Double = drone * breath * a * 0.22
                var r: Double = l
                for (at, f, pan) in rain {
                    let v: Double = self.blip(t - at, f, len: 0.01, hard: 1.6) * 0.06 * a
                    l += v * (1 - pan)
                    r += v * pan
                }
                return (l, r)
            }
            return finish(pingPong(dry, delay: 0.09, feedback: 0.45, mix: 0.25, repeats: 4), peak: 0.3)

        case .done, .success:     // complete: a two-note digital rise (three, plus a sparkle, for success)
            let isSuccess: Bool = c == .success
            let dry = render(0.6) { t in
                let n1: Double = self.blip(t, 1_046.5, len: 0.07, hard: 1.8) * 0.3
                let n2: Double = self.blip(t - 0.075, 1_568, len: 0.12, hard: 1.8) * 0.3
                var top: Double = 0
                if isSuccess {
                    let st: Double = t - 0.15
                    top = self.blip(st, 2_093, len: 0.16, hard: 1.4) * 0.22
                    top += sin(self.chirpPhase(st, 3_000, 6_000, 0.05)) * self.env(st, a: 0.002, d: 0.03) * 0.08
                }
                let shimmer: Double = self.ring(t, 3_136, 47) * self.env(t - 0.075, a: 0.01, d: 0.12) * 0.05
                return (n1 + n2 * 0.85 + top + shimmer, n1 * 0.85 + n2 + top + shimmer)
            }
            let spaced = room(dry, wet: 0.25)
            return finish(pingPong(spaced, delay: 0.085, feedback: 0.42, mix: 0.28, repeats: 4),
                          peak: isSuccess ? 0.6 : 0.5)

        case .bell:         // Rose answers: an incoming-transmission ring-mod shimmer resolving to a digital triad
            let dry = render(0.9) { t in
                let ringA: Double = self.env(t, a: 0.004, d: 0.09) * 0.25
                let shine: Double = sin(self.chirpPhase(t, 900, 1_320, 0.08)) * sin(2.0 * Double.pi * 587 * t)
                let c1: Double = self.blip(t - 0.06, 659.25, len: 0.35, hard: 1.2)
                let c2: Double = self.blip(t - 0.09, 987.77, len: 0.3, hard: 1.2) * 0.8
                let c3: Double = self.blip(t - 0.12, 1_318.5, len: 0.25, hard: 1.2) * 0.6
                let chord: Double = (c1 + c2 + c3) * 0.14
                return (shine * ringA + chord, shine * ringA * 0.8 + chord)
            }
            let spaced = room(dry, wet: 0.3)
            return finish(pingPong(spaced, delay: 0.12, feedback: 0.4, mix: 0.25, repeats: 3), peak: 0.5)

        case .chimeUp, .chimeDown:   // the mic opens (rising double chirp) / closes (falling)
            let up: Bool = c == .chimeUp
            let a0: Double = up ? 1_200 : 3_600
            let b1: Double = up ? 3_600 : 1_200
            let dry = render(0.26) { t in
                let p1: Double = sin(self.chirpPhase(t, a0, 2_400, 0.035)) * self.env(t, a: 0.002, d: 0.03)
                let t2: Double = t - 0.06
                let p2: Double = sin(self.chirpPhase(t2, 2_400, b1, 0.04)) * self.env(t2, a: 0.002, d: 0.045)
                let v: Double = (p1 + p2) * 0.3
                return (v, v)
            }
            return finish(pingPong(dry, delay: 0.055, feedback: 0.35, mix: 0.2, repeats: 2), peak: 0.38)

        case .power:        // energy charge, then discharge: resonant riser, zap, sub boom
            var osc = Osc()
            let charge: Double = 0.42
            let dry = render(1.0) { t in
                let k: Double = min(1, t / charge)
                let src: Double = self.saw(osc.step(90 + 220 * k))
                let filt: Double = f1.run(src, cutoff: 300 * pow(16.0, k), q: 5 + 8 * k).lp
                let riseA: Double = t < charge ? k * k : exp(-(t - charge) / 0.02)
                let riser: Double = filt * riseA * 0.4
                let ht: Double = t - charge
                let zap: Double = sin(self.chirpPhase(ht, 3_200, 180, 0.12)) * self.env(ht, a: 0.001, d: 0.07) * 0.3
                let boom: Double = sin(self.chirpPhase(ht, 110, 36, 0.3)) * self.env(ht, a: 0.003, d: 0.35) * 0.8
                return (riser + zap + boom, riser * 0.9 + zap + boom)
            }
            return finish(pingPong(dry, delay: 0.1, feedback: 0.4, mix: 0.25, repeats: 3), peak: 0.75)

        case .stop:         // power down: a falling sweep with a bit-crushed tail
            let dry = render(0.22) { t in
                let ph: Double = self.chirpPhase(t, 1_200, 140, 0.15)
                let raw: Double = self.pulse(ph, 2.0) * self.env(t, a: 0.002, d: 0.06)
                let v: Double = self.crush(raw, bits: 4 + 6 * exp(-t / 0.05)) * 0.4
                return (v, v)
            }
            return finish(dry, peak: 0.4)

        case .error:        // denied: two low crushed buzzes and a glitch stutter
            let dry = render(0.36) { t in
                let g1: Double = self.gate(t, 0, 0.09)
                let g2: Double = self.gate(t, 0.13, 0.24)
                let f: Double = t < 0.11 ? 196 : 174.6
                let buzz: Double = self.pulse(2.0 * Double.pi * f * t, 4.0) * (g1 + g2)
                let chop: Double = sin(2.0 * Double.pi * 70 * t) > 0 ? 1 : 0
                let stutter: Double = self.gate(t, 0.25, 0.31) * chop
                let tail: Double = self.pulse(2.0 * Double.pi * 174.6 * t, 4.0) * stutter * 0.5
                let v: Double = self.crush((buzz + tail) * 0.3, bits: 5)
                return (v, v * 0.95)
            }
            return finish(dry, peak: 0.42)

        case .capture:      // digital shutter: a crisp click, a flash whine, a stereo ping
            let dry = render(0.32) { t in
                let n: Double = nz.next()
                let hp1: Double = f1.run(n, cutoff: 5_000, q: 0.7).hp
                let hp2: Double = f2.run(n, cutoff: 4_000, q: 0.7).hp
                let click: Double = hp1 * self.gate(t, 0, 0.003) * 0.7
                let click2: Double = hp2 * self.gate(t, 0.035, 0.038) * 0.5
                let whine: Double = sin(self.chirpPhase(t, 6_200, 2_800, 0.06)) * self.env(t, a: 0.002, d: 0.035) * 0.12
                let ping: Double = self.blip(t - 0.04, 2_637, len: 0.05, hard: 1.4) * 0.2
                return (click + click2 + whine + ping, click * 0.9 + click2 + whine + ping)
            }
            return finish(pingPong(dry, delay: 0.06, feedback: 0.3, mix: 0.2, repeats: 2), peak: 0.45)

        case .vault:        // secure open: three servo clunks, a hydraulic hiss, a bright confirm
            let dry = render(1.1) { t in
                var clunks: Double = 0
                for i in 0..<3 {
                    let ct: Double = t - Double(i) * 0.09
                    clunks += sin(self.chirpPhase(ct, 160, 55, 0.05)) * self.env(ct, a: 0.002, d: 0.045) * 0.5
                }
                let n: Double = nz.next()
                let hk: Double = max(0, t - 0.27)
                let hissF: Double = f1.run(n, cutoff: 5_500 * exp(-hk * 3), q: 1.4).bp
                let hiss: Double = t > 0.27 ? hissF * self.env(hk, a: 0.02, d: 0.25) * 0.35 : 0
                let cf: Double = t - 0.55
                let k1: Double = self.blip(cf, 1_318.5, len: 0.15, hard: 1.6)
                let k2: Double = self.blip(cf, 1_975.5, len: 0.15, hard: 1.6) * 0.8
                let confirm: Double = (k1 + k2) * 0.16
                return (clunks + hiss + confirm, clunks + hiss * 0.9 + confirm)
            }
            let spaced = room(dry, wet: 0.3)
            return finish(pingPong(spaced, delay: 0.1, feedback: 0.4, mix: 0.22, repeats: 3), peak: 0.6)

        case .coin:         // credits: a fast ascending blip arpeggio counting up across the stereo field
            let notes: [Double] = [1_567.98, 2_093, 2_349.3, 2_637, 3_136, 4_186]
            let dry = render(0.7) { t in
                var l: Double = 0
                var r: Double = 0
                for (i, f) in notes.enumerated() {
                    let v: Double = self.blip(t - Double(i) * 0.04, f, len: 0.035, hard: 1.8) * 0.16
                    let pan: Double = Double(i) / 5.0
                    l += v * (1.0 - 0.6 * pan)
                    r += v * (0.4 + 0.6 * pan)
                }
                return (l, r)
            }
            return finish(pingPong(dry, delay: 0.07, feedback: 0.4, mix: 0.22, repeats: 3), peak: 0.45)
        }
    }
}
