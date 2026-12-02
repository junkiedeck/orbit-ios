import SwiftUI
import UIKit

// MARK: - SETTINGS (ORBIT 2.0): pairing, sounds and voice, the FPS meter, about.

struct ShellSettings: View {
    @EnvironmentObject var model: OrbitModel
    @ObservedObject private var data = ShellHomeData.shared
    @AppStorage("fx") private var soundEffects = true                  // SoundFX.enabled
    @AppStorage("orbitSpeak") private var voiceReplies = true          // OrbitVoice.enabled
    @AppStorage("orbitFPS") private var fpsMeter = false               // HoloFPS reads it at launch
    @AppStorage("orbitIntroOn") private var introOn = true             // ShellIntroPrefs: the launch film
    @State private var confirmRepair = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                header
                pairing
                toggles
                introSection
                about
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 124)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task { await data.refresh() }
        .alert("Re-pair ORBIT?", isPresented: $confirmRepair) {
            Button("Re-pair", role: .destructive) { repair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("ORBIT forgets this PC's key. On the PC, double-click Pair ORBIT and scan the new code.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Settings")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.chromeText)
            Text("ORBIT 2.0")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.chromeText2)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: pairing

    private var pairing: some View {
        let online: Bool? = data.online
        let state: String = online == nil ? "Checking…" : (online == true ? "Online" : "Offline")
        let dot: Color = online == true ? Color.chromeOnline : (online == false ? Color.chromeWarm : Color.white.opacity(0.35))
        let host: String = RoseStore.host ?? "Not paired"
        return VStack(alignment: .leading, spacing: 0) {
            ChromeCaps("Rose's PC")
                .padding(.horizontal, 16)
                .padding(.top, 14)
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .frame(width: 40, height: 40)
                    .chromeInsetCircle()
                VStack(alignment: .leading, spacing: 3) {
                    Text(host)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.chromeText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        ChromeDot(color: dot, size: 6)
                        Text(state)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.chromeText2)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    Haptics.tap()
                    Task { await data.recheck() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ChromePress())
                .accessibilityLabel("Check Rose's PC again")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityElement(children: .contain)
            divider
            Button {
                Haptics.tap()
                confirmRepair = true
            } label: {
                HStack {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 15, weight: .light))
                    Text("Re-pair with the PC")
                        .font(.system(size: 14.5))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.chromeText3)
                }
                .foregroundStyle(Color.chromeText)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChromePress())
            .accessibilityLabel("Re-pair with Rose's PC")
        }
        .chromeGlass(radius: 22)
    }

    // MARK: toggles

    private var toggles: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChromeCaps("Sound & voice")
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)
            toggleRow("Sound effects", "speaker.wave.2", "Chirps, sweeps and taps", $soundEffects)
            divider
            toggleRow("Voice replies", "waveform", "Rose speaks her answers", $voiceReplies)
            divider
            toggleRow("FPS meter", "speedometer", fpsMeter ? "Turns off at the next launch" : "Frame rate in the corner",
                      $fpsMeter)
        }
        .padding(.bottom, 4)
        .chromeGlass(radius: 22)
        .onChange(of: soundEffects) { _, on in
            if on { SoundFX.shared.play(.done, volume: 0.6) }
        }
        .onChange(of: fpsMeter) { _, on in
            if on { OrbitFPSOverlay.installIfNeeded() }
        }
    }

    private func toggleRow(_ title: String, _ icon: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Color.chromeText)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.chromeText)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.chromeText2)
                }
            }
        }
        .tint(Color.chromeIce)
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }

    // MARK: intro

    private var introSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChromeCaps("Intro")
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 4)
            toggleRow("Intro film", "film", introOn ? "Plays every time ORBIT starts" : "Off: ORBIT opens straight to Home",
                      $introOn)
            divider
            Button {
                Haptics.tap()
                NotificationCenter.default.post(name: .orbitReplayIntro, object: nil)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle")
                        .font(.system(size: 15, weight: .light))
                        .foregroundStyle(Color.chromeText)
                        .frame(width: 24)
                    Text("Play the intro now")
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.chromeText)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.chromeText3)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChromePress())
            .accessibilityHint("Plays the ORBIT intro film again")
        }
        .padding(.bottom, 4)
        .chromeGlass(radius: 22)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }

    // MARK: about

    private var about: some View {
        let info: [String: Any] = Bundle.main.infoDictionary ?? [:]
        let version: String = info["CFBundleShortVersionString"] as? String ?? "–"
        let build: String = info["CFBundleVersion"] as? String ?? "–"
        return VStack(alignment: .leading, spacing: 10) {
            ChromeCaps("About")
            HStack(spacing: 12) {
                ChromeLogo(size: 30)
                    .frame(width: 40, height: 40)
                    .chromeInsetCircle()
                VStack(alignment: .leading, spacing: 3) {
                    Text("ORBIT 2.0 · Obsidian Chrome")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.chromeText)
                    Text("Version \(version) (\(build))")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(Color.chromeText2)
                }
            }
            Text("Your personal intelligence OS. Rose's brain, voice and Lens run on your PC; ORBIT is the glass you hold.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.chromeText2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chromeGlass(radius: 22)
        .accessibilityElement(children: .combine)
    }

    private func repair() {
        RoseStore.reset()
        model.paired = false            // OrbitApp shows the pairing screen
    }
}
