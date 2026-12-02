# ORBIT for iPhone

A native SwiftUI + SceneKit app. Rose's portal on the PC is its backend. Plans and design docs live in a private repo.

## Screens (v0.1)
- **Launch sequence:** equations fly in from deep space, the planet forms inside them, and it turns to Roseburg.
- **Globe home:** NASA Black Marble night lights (public domain, via the three-globe npm example assets), fresnel atmosphere, a 30° grid, orbiting equations, a gold home beacon and pulsing lead markers (pipeline towns). Drag to turn, pinch to zoom, tap a spot to send Scout there.
- **Scout / city zoom:** `/api/studio/nearby` gives businesses with coordinates. Each gets an Opportunity Score (`Biz.rate`), and the pins drop in best first.
- **Business card:** score ring and reasons, plus Call, Build their site (`/api/studio/quick`), Add to pipeline (asks Rose via `/api/siri`) and Go (Apple Maps).
- **Pipeline:** `/api/pipeline?all=1` shown as a stage flow, then the hot leads first.
- **Rose:** the same voice screen as the Rose app (copied: VoiceView, Orb, SoundFX, Shaders.metal).

## Build and install
1. Push to `main`. GitHub Actions (`.github/workflows/build.yml`) builds `Orbit.ipa` (unsigned).
2. `python -I tools/orbit_ios.py install` downloads it, signs it with the saved Apple ID (plumesign) and installs it over the cable or Wi-Fi sync.
3. `python -I tools/orbit_ios.py pair` creates a device key and shows a QR code. Scan it with the iPhone Camera.
4. `python -I tools/orbit_ios.py resign` renews the 7-day signature.

## Shared code
`RoseAPI.swift`, `RoseStore.swift` (Keychain service `com.umpquawebworks.orbit`, accepts `orbit://pair`), `VoiceView.swift`, `Orb.swift`, `SoundFX.swift` and `Shaders.metal` are copies from `biz/_tools/rose-ios`. Port fixes by hand.

## ORBIT OS (1.0, 2026-11-27)
The personal intelligence layer from Ethan's master directive. The perfected plan is `docs/ORBIT-1.0.md`, the contract is `docs/OS-API.md`, and the status is `docs/STATUS.md`.
- **Foundation (`Orbit/App/OS/`):**
  - `OrbitOS.swift`: the typed client for `/api/orbit/*`. Lenient decoding, so a server change can't crash a screen.
  - `Truth.swift`: truth badges, claim rows, the activity trail and action buttons (level 2 always asks first).
  - `OrbitSpeech.swift`: LiveSpeech (on-device, command or continuous, shows the AirPods route) and OrbitVoice (Rose's voice from the PC, iPhone voice fallback).
  - `Hands.swift`: phone actions with no PC (apps, Shortcuts, reminders, calendar, timers, torch, brightness, calls/texts you send yourself) plus Remote Hands through Rose's PC.
- **Screens:** Core, Command Palette, Capture, Missions, Memory, Briefing (Reality Engine), Decisions (Black Box) and Co-Pilot (consent-gated, Oregon ORS 165.540).
- **Vision (`Orbit/App/Vision/`):**
  - Live camera with Apple's YOLOv3-tiny (`Orbit/Resources/Models`, 80 object types, on-device), tracking and OCR.
  - Scan, Read, Guide, BIZ and Track modes. BIZ matches a storefront sign to a nearby business or lead.
  - Hand gestures (pinch to click, pinch-drag, palm for the radial menu, fist to dismiss), voice commands, and intelligence cards with truth labels.
- **Home:** CORE and VISION beside the wordmark, pull down on the HUD for ORBIT COMMAND, and CAPTURE/MISSIONS in the dock.
- **Links:** `orbit://vision|core|palette|capture|missions|copilot|briefing`.
- **Siri / Action button:** "Open ORBIT Vision", "Ask ORBIT", and Capture/Core intents in Shortcuts.
- **Backend:** `~/jarvis/jarvisx/orbit_os.py`, routed in `portal.py`, with tests in `~/jarvis/tests/test_orbit_os.py`.

## ORBIT Desk (Windows)
`desktop/`: a PySide6 window over the portal at `http://127.0.0.1:8098/orbit/`, which serves this PC only. It has its own device key in Credential Manager.
Views: Core, Missions, the 3D knowledge map, the Vision feed of phone scans, Earth, Briefing, Decisions and Memory, plus Ctrl+K for the command palette.
Launch it with `desktop/ORBIT Desk.cmd`, or create the desktop shortcut with `python desktop/make_shortcut.py`.
Pushes that only touch `desktop/`, `docs/` or `*.md` don't start an iOS build.

## Canary builds
Push feature files to the `canary` branch and run `gh workflow run build.yml --ref canary` to compile-check them without touching main.
`tools/orbit_ios.py` installs **main** builds only, so a canary build with stand-in screens never reaches the phone.
## Third-party files
- `Orbit/Resources/Models/YOLOv3TinyInt8LUT.mlmodel`: YOLOv3-tiny, from Apple's Core ML model gallery.
- `SpatialModels/DepthAnythingV2SmallF16P6.mlpackage`: Depth Anything V2 Small (Apache-2.0), from Apple's Core ML model gallery.
- `desktop/web/vendor/`: three.js (MIT). `desktop/web/assets/fonts/`: Cascadia Mono (SIL Open Font License 1.1).
- Earth textures in `Orbit/Resources`: NASA Blue Marble and Black Marble (public domain).

Everything else in this repository is not open source: all rights reserved.
