<p align="center">
  <img src="assets/banner.png" alt="NotchBox Banner" width="100%" />
</p>

<p align="center">
  <img src="assets/logo.png" alt="NotchBox Logo" width="88" />
</p>

<h1 align="center">NotchBox</h1>

<p align="center">
  <strong>A sleek, pure-black, minimalist macOS notch toolbox built in native Swift & SwiftUI.</strong><br />
  Zero Electron · Zero telemetry · Runs 100% locally.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-5.9%2B-000000?style=flat-square&logo=swift&logoColor=white" alt="Swift 5.9+" />
  <img src="https://img.shields.io/badge/License-MIT-000000?style=flat-square" alt="MIT License" />
</p>

---

## Overview

**NotchBox** turns the MacBook camera notch (or a virtual top-center notch on external displays) into a fast, monochrome command center with 8 focused tabs, live closed-notch pills, toast notices, a Command Palette (`⌃⌥K`), and a loopback CLI (`notchbox`).

| Tab | What it does |
| --- | --- |
| **Home** | Clock, Open-Meteo weather, world clocks, Spotify & Apple Music now playing + LRCLIB lyrics, Keep Awake, Mic Mute, Camera Mirror, and Screen OCR. |
| **Mail** | Direct Gmail IMAP unread inbox, 2-line readable snippets, `Inbox` / `All Mail` search (`X-GM-RAW`), new-mail notch alerts, Mark Read, Archive, and click-to-open in Gmail. |
| **Shelf** | Persistent drag-and-drop file shelf (with cursor-shake to open), PDF merge, and floating reference image pins. |
| **Clipboard** | Searchable clipboard history, paste stack, snippets, and text transforms (skips password managers by default). |
| **Timer** | Countdown timers, Pomodoro cycles, stopwatch, and procedural ambient audio (Brown Noise, Rain, Wind, 40Hz Focus). |
| **Sound** | Output volume + quick presets, Stereo Balance, Mic Mute + Input Gain, Output/Input/Alert device switching, and savable Sound Profiles. |
| **Calendar** | Direct Google Calendar OAuth 2.0 (PKCE) read-only upcoming meetings (`calendar.events.readonly`), live countdowns, and 1-click Meet/Zoom/Teams join links. |
| **Stats** | Live CPU sparkline, memory, disk, power, **Downloads & Transfers** tracker, and local listening ports with 1-click Open / Stop. |

---

## Screenshots

<p align="center">
  <img src="assets/screenshot-home.png" alt="NotchBox Home Tab" width="49%" />
  <img src="assets/screenshot-mail.png" alt="NotchBox Mail Tab" width="49%" />
</p>
<p align="center">
  <img src="assets/screenshot-sound.png" alt="NotchBox Sound Controls Tab" width="49%" />
  <img src="assets/screenshot-calendar.png" alt="NotchBox Google Calendar Tab" width="49%" />
</p>
<p align="center">
  <img src="assets/screenshot-stats.png" alt="NotchBox Stats Overview" width="49%" />
  <img src="assets/screenshot-transfers.png" alt="NotchBox Transfers View" width="49%" />
</p>

---

## Quick Start

### Requirements
- macOS 14 (Sonoma) or newer (Apple Silicon or Intel)
- Xcode 15+ / Swift 5.9+

### Build & Install
```bash
git clone https://github.com/pthpth/notchbox.git
cd notchbox
zsh scripts/install_app.sh /Applications/NotchBox.app
open /Applications/NotchBox.app
```

`scripts/install_app.sh` builds a Release binary, generates `AppIcon.icns`, packages and ad-hoc signs `/Applications/NotchBox.app`, and installs the `notchbox` CLI to `/opt/homebrew/bin/notchbox`.

### Run Tests
```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

---

## Keyboard Shortcuts & CLI

| Shortcut | Action |
| --- | --- |
| `⌃⌥Space` | Toggle NotchBox |
| `⌃⌥K` | Open Command Palette (calculator, unit converter, emoji, UUID, hashes, tabs) |
| `⌘1` – `⌘8` | Switch tabs when open |
| `⌃⇥` / two-finger swipe | Cycle tabs |
| `Esc` | Close notch |

### Local CLI (`127.0.0.1` only, bearer-token authenticated)
```bash
notchbox health
notchbox open mail
notchbox notify "Build finished" "All 25 tests passed" green
notchbox progress deploy 65 "Deploying"
notchbox timer 25
notchbox run swift test
```

---

## Privacy & Security

- **Session-only secrets (no macOS Keychain, never written to disk):** Gmail App Passwords and Google Calendar OAuth tokens are kept strictly in process memory (`SessionSecretStore`) for the current session and cleared when NotchBox exits.
- **Least-privilege integrations:**
  - **Google Calendar** requests only `https://www.googleapis.com/auth/calendar.events.readonly` using OAuth 2.0 PKCE (`S256`) over a local `127.0.0.1` loopback callback.
  - **Gmail** connects directly to `imap.gmail.com:993` over TLS with a revocable Google App Password.
  - **Transfers** tracks only real, inspectable sources (`~/Downloads` partial `.crdownload`, `.download`, `.part`, `.aria2` files, on-device File Tools jobs, and `notchbox progress` CLI) and never fabricates percentages when total size is unknown.
- **Loopback-only API:** The local HTTP API binds exclusively to `127.0.0.1` with constant-time bearer token verification.

---

## Project Structure

```text
Sources/
  NotchBoxApp/          # macOS app entry point, menu bar item, Edit menu
  NotchBoxCore/
    Core/               # Settings, tabs, SessionSecretStore
    Notch/              # NotchPanel, NotchWindowController, LiveActivity & Notices
    Engines/            # Gmail IMAP, Google Calendar OAuth/API, Transfers, Sound, Media, Stats
    Views/              # MinimalDesign system & tab views
    Automation/         # Local HTTP API, URL scheme router, HotKeys, Command Palette evaluator
  NotchBoxSnap/         # Offscreen SwiftUI snapshot renderer for visual verification
Tests/
  NotchBoxTests/        # XCTest suites (Mail/IMAP, Google Calendar, Transfers, Sound, Panel focus)
scripts/
  install_app.sh        # Release build, app bundle packaging, and CLI installer
```

---

## License

[MIT](LICENSE)
