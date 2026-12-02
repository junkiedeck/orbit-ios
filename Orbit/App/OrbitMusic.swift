import AVFoundation
import Foundation

/// ORBIT's theme (Rose's "Motivation" track, served by the PC at /api/orbit/theme with a beat map at
/// /api/orbit/theme.json). Downloaded once, cached, then played in segments: the intro, the drop for wins, a sting.
final class OrbitMusic: NSObject, AVAudioPlayerDelegate {
    static let shared = OrbitMusic()

    struct BeatMap: Decodable {
        let duration: Double
        let bpm: Double
        let beats: [Double]
        let downbeats: [Double]
        let hits: [Double]
        let drop: Double
        let energy: [Double]
    }

    private(set) var map: BeatMap?
    private var player: AVAudioPlayer?
    private var fadeTimer: Timer?
    private var stopAt: TimeInterval = 0
    private var loading = false

    private var dir: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }
    private var audioFile: URL { dir.appendingPathComponent("orbit-theme.m4a") }
    private var mapFile: URL { dir.appendingPathComponent("orbit-theme.json") }

    var isPlaying: Bool { player?.isPlaying ?? false }
    var currentTime: TimeInterval { player?.currentTime ?? 0 }
    var ready: Bool { FileManager.default.fileExists(atPath: audioFile.path) }

    /// Loudness 0-1 at a point in the song (10 Hz curve); 0 when unknown.
    func energy(at t: TimeInterval) -> Double {
        guard let e = map?.energy, !e.isEmpty, t.isFinite, t >= 0 else { return 0 }
        return e[min(e.count - 1, Int(t * 10))]
    }

    /// Fetch the theme and its beat map from Rose's PC once (quietly does nothing offline or unpaired).
    func prepare() {
        if map == nil, let d = try? Data(contentsOf: mapFile) { map = try? JSONDecoder().decode(BeatMap.self, from: d) }
        guard !loading, !(ready && map != nil) else { return }
        loading = true
        Task {
            defer { loading = false }
            if !ready, let a = await fetch("/api/orbit/theme"), a.count > 10_000 { try? a.write(to: audioFile) }
            if map == nil, let m = await fetch("/api/orbit/theme.json"), let b = try? JSONDecoder().decode(BeatMap.self, from: m) {
                try? m.write(to: mapFile)
                map = b
            }
        }
    }

    private func fetch(_ path: String) async -> Data? {
        guard let base = RoseStore.baseURL, let key = RoseStore.key, let url = URL(string: base + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue(key, forHTTPHeaderField: "X-Device")
        guard let res = try? await URLSession.shared.data(for: r), (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return res.0
    }

    // MARK: segments

    /// The opening (ORBIT HOLO, 2026-11-28): the new holo intro is silent, so the old theme never plays here any more.
    /// Kept for older callers; it only makes sure the theme is cached for wins and stings. `loud` is ignored.
    func playIntro(loud: Bool = false) { prepare() }

    /// A win (YES, a sale, money landing): the drop and the bars after it.
    func win() { play(from: max(0, (map?.drop ?? 3.0) - 0.4), to: (map?.drop ?? 3.0) + 6.5, fadeIn: 0.05, volume: 1.0, loud: false) }

    /// A short hit for level-ups.
    func sting() {
        let h = map?.hits.first(where: { $0 > 5 }) ?? 7.3
        play(from: max(0, h - 0.15), to: h + 1.8, fadeIn: 0.02, volume: 0.8, loud: false)
    }

    func stop(fade: TimeInterval = 0.6) {
        guard let p = player, p.isPlaying else { return }
        stopAt = p.currentTime + fade
        startFadeWatch()
    }

    private func play(from: TimeInterval, to: TimeInterval, fadeIn: TimeInterval, volume: Float, loud: Bool) {
        prepare()
        let s = AVAudioSession.sharedInstance()
        guard ready, s.category != .playAndRecord else { return }   // never over Rose's live mic
        do {
            try s.setCategory(loud ? .playback : .ambient, mode: .default, options: loud ? [] : [.mixWithOthers])
            try s.setActive(true)
            let p = try AVAudioPlayer(contentsOf: audioFile)
            p.delegate = self
            p.currentTime = min(from, max(0, p.duration - 1))
            p.volume = 0
            p.prepareToPlay()
            p.play()
            p.setVolume(volume, fadeDuration: fadeIn)
            player?.stop()
            player = p
            stopAt = min(to, p.duration)
            startFadeWatch()
        } catch {
            player = nil
        }
    }

    /// Fades out and stops at `stopAt` (checked 10x a second).
    private func startFadeWatch() {
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self, let p = self.player else { t.invalidate(); return }
            let left = self.stopAt - p.currentTime
            if left <= 0 || !p.isPlaying {
                p.stop()
                t.invalidate()
                self.release()
            } else if left < 1.2 {
                p.volume = Float(max(0, left / 1.2)) * p.volume
            }
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        fadeTimer?.invalidate()
        release()
    }

    /// Hand the audio back so other apps' music resumes (skipped if Rose's mic took over meanwhile).
    private func release() {
        let s = AVAudioSession.sharedInstance()
        guard s.category != .playAndRecord else { return }
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }
}
