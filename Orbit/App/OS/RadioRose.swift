import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - ORBIT 3.0 #48 Radio Rose: a short morning show for the AirPods.
// The PC makes it every morning at 06:15 (jarvisx/orbit_radio.py): Rose and Max go through this week's real numbers,
// today's first three calls and why, and one sales lesson. Every number in the script is checked against the real
// data on the PC first. It keeps playing with the phone locked, and the AirPods stem works: press = play/pause,
// double-press = next part, triple-press = back a part. Tap any line to play from there.

struct RadioLine: Identifiable, Equatable {
    let id: Int
    let host: String
    let text: String
    let start: Double          // seconds into the show; -1 when the PC didn't time it
}

struct RadioShow: Equatable {
    let date: String
    let title: String
    let file: String
    let seconds: Double
    let source: String
    let made: String
    let lines: [RadioLine]

    init?(_ d: [String: Any]) {
        guard let file = d["file"] as? String, !file.isEmpty, let date = d["date"] as? String else { return nil }
        self.date = date
        self.file = file
        title = d["title"] as? String ?? "Radio Rose"
        seconds = (d["seconds"] as? NSNumber)?.doubleValue ?? 0
        source = d["source"] as? String ?? ""
        made = d["made"] as? String ?? ""
        let raw = d["lines"] as? [[String: Any]] ?? []
        lines = raw.enumerated().map { pair in
            RadioLine(id: pair.offset, host: pair.element["host"] as? String ?? "",
                      text: pair.element["text"] as? String ?? "",
                      start: (pair.element["start"] as? NSNumber)?.doubleValue ?? -1)
        }
    }

    /// The PC timed every line, so the screen can follow along and jump between parts.
    var timed: Bool { lines.count > 1 && lines.allSatisfy { $0.start >= 0 } }
}

final class RadioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = RadioPlayer()

    enum Phase: Equatable {
        case idle, loading, ready, playing, paused, empty, making, failed(String)
    }

    @Published private(set) var show: RadioShow?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var elapsed: Double = 0
    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var remoteReady = false
    private var resumeAfterInterruption = false

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification,
                       object: nil)
        nc.addObserver(self, selector: #selector(routeChanged(_:)), name: AVAudioSession.routeChangeNotification,
                       object: nil)
    }

    var duration: Double { player?.duration ?? show?.seconds ?? 0 }
    var isPlaying: Bool { phase == .playing }
    var canPlay: Bool { player != nil && (phase == .ready || phase == .playing || phase == .paused) }

    /// The line being read right now (nil before the first one, or when the show isn't timed).
    var current: Int? {
        guard let s = show, s.timed else { return nil }
        return s.lines.lastIndex(where: { $0.start <= elapsed + 0.15 })
    }

    // MARK: loading

    /// Today's show from the PC: its script, then its audio (kept in Caches until a newer show replaces it).
    @MainActor
    func load() async {
        if phase == .loading || phase == .playing || phase == .paused { return }
        phase = .loading
        do {
            let meta = try await RoseAPI.json("/api/orbit/radio", timeout: 15)
            let making = meta["making"] as? Bool ?? false
            guard meta["ready"] as? Bool == true, let s = RadioShow(meta) else {
                show = nil
                if making {
                    await waitForFresh(after: "")
                } else {
                    phase = .empty
                }
                return
            }
            show = s
            try prepare(try await file(for: s))
            phase = .ready
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't load the show.")
        }
    }

    /// "Make a fresh one": the PC writes and records a new show now (a few minutes); the screen waits for it.
    @MainActor
    func makeFresh() async {
        let before = show?.made ?? ""
        stop()
        phase = .making
        BugTrail.add("radio: make a fresh one")
        do {
            _ = try await RoseAPI.json("/api/orbit/radio", body: [:], timeout: 15)
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't reach the PC.")
            return
        }
        await waitForFresh(after: before)
    }

    @MainActor
    private func waitForFresh(after: String) async {
        phase = .making
        for _ in 0..<60 {                                         // up to 8 minutes
            do {
                try await Task.sleep(nanoseconds: 8_000_000_000)
            } catch {
                return                                            // the screen closed
            }
            guard let meta = try? await RoseAPI.json("/api/orbit/radio", timeout: 15) else { continue }
            if meta["making"] as? Bool == true { continue }
            if meta["ready"] as? Bool == true, let s = RadioShow(meta), s.made != after {
                show = s
                do {
                    try prepare(try await file(for: s))
                    phase = .ready
                } catch {
                    phase = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't load the new show.")
                }
                return
            }
            phase = .failed("The PC couldn't make a new show just now. Try again in a minute.")
            return
        }
        phase = .failed("The new show is taking too long. Try again in a few minutes.")
    }

    private func file(for s: RadioShow) async throws -> URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("radio", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = s.made.replacingOccurrences(of: ":", with: "-")
        let f = dir.appendingPathComponent("\(s.date)_\(stamp).m4a")
        if let size = (try? fm.attributesOfItem(atPath: f.path))?[.size] as? NSNumber, size.intValue > 10_000 {
            return f
        }
        let data = try await RoseAPI.data("/api/orbit/radio.m4a", timeout: 90)
        for old in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: old)
        }
        try data.write(to: f, options: .atomic)
        return f
    }

    private func prepare(_ url: URL) throws {
        let p = try AVAudioPlayer(contentsOf: url)
        p.delegate = self
        p.prepareToPlay()
        player = p
        elapsed = 0
    }

    // MARK: playing

    func play() {
        guard let p = player else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        guard p.play() else {
            phase = .failed("The phone couldn't play the show. Try again.")
            return
        }
        phase = .playing
        resumeAfterInterruption = false
        BugTrail.add("radio: play at \(Int(p.currentTime)) s")
        startTicker()
        setUpRemote()
        updateNowPlaying()
    }

    func pause() {
        guard let p = player, phase == .playing else { return }
        p.pause()
        phase = .paused
        elapsed = p.currentTime
        stopTicker()
        updateNowPlaying()
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func seek(to t: Double) {
        guard let p = player else { return }
        p.currentTime = max(0, min(t, max(0, p.duration - 0.2)))
        elapsed = p.currentTime
        updateNowPlaying()
    }

    /// A part ahead (+1) or back (-1). Back, more than 3 s into a part, starts that part again.
    func jump(_ dir: Int) {
        guard player != nil else { return }
        guard let s = show, s.timed else {
            seek(to: elapsed + Double(dir) * 15)
            return
        }
        let now = player?.currentTime ?? elapsed
        let i = s.lines.lastIndex(where: { $0.start <= now + 0.15 }) ?? 0
        var target = i + dir
        if dir < 0, now - s.lines[i].start > 3 { target = i }
        if target >= s.lines.count { return }
        seek(to: s.lines[max(0, target)].start)
    }

    /// The screen closed: stop, and give the audio back to whatever was playing before.
    func stop() {
        let had = player != nil
        stopTicker()
        player?.stop()
        player = nil
        elapsed = 0
        resumeAfterInterruption = false
        if phase == .ready || phase == .playing || phase == .paused { phase = .idle }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        if had {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.stopTicker()
            player.currentTime = 0
            self.elapsed = 0
            if self.phase == .playing { self.phase = .ready }
            self.updateNowPlaying()
            BugTrail.add("radio: finished")
        }
    }

    // A phone call or Siri pauses the show; it carries on after if iOS says so. AirPods out = pause.
    @objc private func interrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        DispatchQueue.main.async {
            if type == .began {
                guard self.phase == .playing else { return }
                self.pause()
                self.resumeAfterInterruption = true
            } else if self.resumeAfterInterruption {
                self.resumeAfterInterruption = false
                if AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) { self.play() }
            }
        }
    }

    @objc private func routeChanged(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { self.pause() }
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let p = self.player else { return }
            self.elapsed = p.currentTime
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: Lock Screen and AirPods

    private func setUpRemote() {
        guard !remoteReady else { return }
        remoteReady = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            guard let self, self.player != nil else { return .noActionableNowPlayingItem }
            self.play()
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            guard let self, self.player != nil else { return .noActionableNowPlayingItem }
            self.pause()
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.player != nil else { return .noActionableNowPlayingItem }
            self.toggle()
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.player != nil else { return .noActionableNowPlayingItem }
            self.jump(1)
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.player != nil else { return .noActionableNowPlayingItem }
            self.jump(-1)
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let self, self.player != nil, let e = e as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self.seek(to: e.positionTime)
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let p = player, let s = show else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = s.title
        info[MPMediaItemPropertyArtist] = "Rose and Max"
        info[MPMediaItemPropertyAlbumTitle] = "ORBIT"
        info[MPMediaItemPropertyPlaybackDuration] = p.duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = p.currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = p.isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

struct RadioRoseView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var radio = RadioPlayer.shared
    @State private var fresh: UUID?
    @State private var scrub: Double?

    var body: some View {
        ZStack {
            ChromeStill(name: "home_bg")
                .ignoresSafeArea()
            Color.black.opacity(0.62)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                header
                deck
                transcript
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .preferredColorScheme(.dark)
        .task { await radio.load() }
        .task(id: fresh) {
            guard fresh != nil else { return }
            await radio.makeFresh()
        }
        .onDisappear { radio.stop() }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                ChromeCaps("Radio Rose")
                Text(title)
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer()
            ChromeCircleButton(icon: "xmark", label: "Close") { dismiss() }
        }
        .padding(.top, 6)
    }

    private var title: String {
        guard let s = radio.show else { return "Your morning show" }
        return s.title.replacingOccurrences(of: "Radio Rose · ", with: "")
    }

    // MARK: the deck: status, position, buttons

    private var deck: some View {
        VStack(alignment: .leading, spacing: 14) {
            status
            progress
            HStack(spacing: 26) {
                Spacer()
                ChromeCircleButton(icon: "backward.end", label: "Back a part", size: 46) { radio.jump(-1) }
                ChromeCircleButton(icon: radio.isPlaying ? "pause.fill" : "play.fill",
                                   label: radio.isPlaying ? "Pause" : "Play", size: 72) { radio.toggle() }
                ChromeCircleButton(icon: "forward.end", label: "Next part", size: 46) { radio.jump(1) }
                Spacer()
            }
            .disabled(!radio.canPlay)
            .opacity(radio.canPlay ? 1 : 0.4)
            HStack(alignment: .center, spacing: 10) {
                Text(sourceNote)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.chromeText3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                ChromePill(title: radio.phase == .making ? "Making…" : "Make a fresh one",
                           trailing: "arrow.clockwise", height: 32, fontSize: 13) { fresh = UUID() }
                    .disabled(busy)
                    .opacity(busy ? 0.5 : 1)
            }
        }
        .padding(16)
        .chromeGlass(radius: 24)
    }

    private var busy: Bool {
        radio.phase == .making || radio.phase == .loading
    }

    @ViewBuilder
    private var status: some View {
        switch radio.phase {
        case .idle, .loading:
            note("Tuning in…", Color.chromeText2)
        case .making:
            note("Rose and Max are putting today's show together. About 3 minutes.", Color.chromeIce)
        case .empty:
            note("No show yet today. One is made every morning at 6:15, or tap Make a fresh one.", Color.chromeText2)
        case .failed(let why):
            note(why, Color.chromeWarm)
        case .ready, .playing, .paused:
            EmptyView()
        }
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var progress: some View {
        let total = max(radio.duration, 1)
        let shown = scrub ?? radio.elapsed
        let spoken: String = clock(shown) + " of " + clock(radio.duration)
        return VStack(spacing: 6) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                    Capsule()
                        .fill(Color.chromeIce)
                        .frame(width: max(6, w * CGFloat(min(1, max(0, shown / total)))))
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in scrub = Double(max(0, min(1, v.location.x / w))) * total }
                        .onEnded { _ in
                            if let s = scrub { radio.seek(to: s) }
                            scrub = nil
                        }
                )
            }
            .frame(height: 28)
            HStack {
                Text(clock(shown))
                Spacer()
                Text(clock(radio.duration))
            }
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.chromeText2)
        }
        .disabled(!radio.canPlay)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Show position")
        .accessibilityValue(spoken)
    }

    private var sourceNote: String {
        guard let s = radio.show else { return "" }
        switch s.source {
        case "local model": return "Written by the AI on your PC. Every number checked against your real data."
        case "plain": return "Plain script today: the AI's draft didn't pass the number check."
        default: return ""
        }
    }

    // MARK: the script, following along

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(radio.show?.lines ?? []) { line in
                        lineRow(line)
                            .id(line.id)
                    }
                }
                .padding(.bottom, 48)
            }
            .onChange(of: radio.current) { _, i in
                guard let i else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }

    private func lineRow(_ line: RadioLine) -> some View {
        let now = radio.current == line.id
        let timed = radio.show?.timed ?? false
        let hint: String = timed ? "Plays the show from this line" : ""
        return Button {
            Haptics.select()
            radio.seek(to: line.start)
            if !radio.isPlaying { radio.play() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(line.host == "max" ? "MAX" : "ROSE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(line.host == "max" ? Color.chromeWarm : Color.chromeIce)
                Text(line.text)
                    .font(.system(size: 17, weight: now ? .regular : .light))
                    .foregroundStyle(Color.white.opacity(now ? 0.98 : 0.55))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!timed || !radio.canPlay)
        .accessibilityHint(hint)
    }

    private func clock(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
