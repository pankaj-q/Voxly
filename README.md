<div align="center">

# 🎙️ Voxly

**Private, ultra-fast voice-to-text for macOS — speak anywhere, paste cleanly at your cursor.**

[![Platform](https://img.shields.io/badge/macOS-15.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white)](#platform-support)
[![Architecture](https://img.shields.io/badge/Apple%20Silicon-arm64-4B5563?style=for-the-badge&logo=apple&logoColor=white)](#platform-support)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=for-the-badge&logo=swift&logoColor=white)](#-tech-stack)
[![npm](https://img.shields.io/npm/v/voxly?style=for-the-badge&logo=npm&color=CB3837)](https://www.npmjs.com/package/voxly)
[![License: MIT](https://img.shields.io/badge/License-MIT-2563EB?style=for-the-badge)](LICENSE)

*Inspired by Wispr Flow • Powered by WhisperKit CoreML GPU, Apple Speech, & Hinglish support*  
*Works seamlessly in Claude, ChatGPT, OpenCode, Codex, Cursor, VS Code, Terminal, Arc, Chrome, Slack & Notes.*

[Quick Start](#-quick-start) • [Features](#-features) • [Hinglish Mode](#-bilingual-hinglish--languages) • [CLI Commands](#-cli-reference) • [Permissions](#-first-run-permissions) • [Deployment](#-deploying--versioning)

</div>

---

## ⚡ Quick Start

Install Voxly directly from Terminal — **no Xcode or Swift toolchain required** (`3.7 MB` download, `9.8 MB` installed app):

```bash
npm install -g voxly
voxly
```

Or try it immediately with `npx`:

```bash
npx voxly
```

> Look for the **waveform icon (`〰`)** in your macOS menu bar after launch.

---

## 💻 Platform Support

| Requirement | Status | Notes |
|---|---|---|
| **macOS 15.0+ (Sequoia / Tahoe)** | ✅ Supported | Native SwiftUI + AppKit menu bar app |
| **Apple Silicon (`M1` / `M2` / `M3` / `M4`)** | ✅ Supported | Metal/CoreML GPU acceleration |
| **Windows / Linux** | ❌ Not supported | Uses Apple-native CoreAudio, `CGEvent`, CoreML & `SFSpeechRecognizer` |

---

## ✨ Features

<table>
<tr>
<td width="50%" valign="top">

### 🎹 Instant Global Hotkeys
- Choose **Fn (Globe)**, **Right `⌥`**, **Right `⌘`**, **`⌥Space`**, or **`⌃Space`**
- **Hold to Talk** — hold while speaking, release to transcribe & paste
- **Double-Tap Lock** — double-tap for hands-free dictation (`Esc` cancels)
- **Zero accidental sends** — pastes cleanly into your prompt box; *you* decide when to press Enter

</td>
<td width="50%" valign="top">

### 🧠 Local & Cloud AI Engines
- **WhisperKit (Local CoreML GPU)** — 100% offline & private (`Tiny.en`, `Base`, `Small`, official 4-layer `Large v3 Turbo`)
- **Apple Speech** — built-in macOS recognition with zero extra download
- **Groq & OpenAI Whisper** — optional ultra-fast cloud APIs with your own API key
- **80 Hz HPF + RMS Audio Normalization** — crisp voice capture even over fan/keyboard noise

</td>
</tr>
<tr>
<td width="50%" valign="top">

### ✨ Smart Cleanup & Dictionary
- **Smart Rules (Offline)** — strips filler words (`um`, `uh`, `erm`), fixes spacing/casing, resolves spoken commands (`new line`, `new paragraph`, `scratch that`)
- **Apple Intelligence (`macOS 26+`) & Cloud LLM** — context-aware formatting with built-in prompt-answer protection
- **Custom Dictionary & Voice Snippets** — replace technical terms or expand spoken triggers automatically

</td>
<td width="50%" valign="top">

### 🎨 Floating HUD & Custom Sounds
- **3 Luminous HUD Styles** — **5-Bar FFT Waveform**, **Glowing Orb**, or **Glowing Bar**
- **Per-Action UI Sound Chooser** — 28 bundled **Kenney** interface sounds, macOS system cues, or your own `.wav`/`.mp3`/`.aiff` files
- **Clipboard Safety** — restores your previous clipboard contents automatically after pasting

</td>
</tr>
</table>

---

## 🌏 Bilingual Hinglish & Languages

Speak naturally without switching keyboards or scripts:

| Mode | Behavior |
|---|---|
| **Hinglish** *(English → EN, Hindi → Hinglish)* | Keeps English sentences in clean English and automatically converts spoken Hindi into natural Roman **Hinglish** (with dev/tech loanword support) |
| **Auto-Detect** | Detects spoken language automatically and redirects Urdu/Arabic-script misdetections cleanly to **Hindi** |
| **Explicit Languages** | Dedicated modes for `English (en)`, `Hindi (hi)`, `Spanish (es)`, `French (fr)`, `German (de)` |

---

## 🛠️ CLI Reference

Manage Voxly anytime from your terminal via the `voxly` CLI:

| Command | Action |
|---|---|
| `voxly` *(or `voxly start`)* | Ensures `Voxly.app` is installed/updated and launches it |
| `voxly install [--dir <path>]` | Installs or repairs `Voxly.app` into `/Applications` (or `~/Applications`) |
| `voxly status` | Displays CLI version, app bundle path, build number, and running PID |
| `voxly doctor` | Verifies macOS version, Apple Silicon `arm64`, signature validity & permissions |
| `voxly update` | Upgrades `voxly` to the latest npm release (`npm install -g voxly@latest`) |
| `voxly stop` | Gracefully quits the background Voxly process |
| `voxly uninstall` | Stops Voxly and removes `Voxly.app` from Applications |

---

## 🔐 First-Run Permissions

Open **Voxly → Permissions** from the menu bar icon (`〰`) to grant:

1. **🎙️ Microphone** — captures voice input from your Mac or headset mic.
2. **♿ Accessibility** — sends isolated `⌘V` keystrokes so transcribed text pastes cleanly into any app.
3. **⌨️ Input Monitoring** — detects global `Fn` / `Right ⌥` / `Right ⌘` hotkeys across all apps.

> [!TIP]
> If you use **`Fn` (Globe)** as your hotkey, set **System Settings → Keyboard → *"Press 🌐 key to"* → *Do Nothing*** so macOS doesn't trigger the Emoji picker when holding `Fn`.

---

## 📦 App Size Breakdown

| Component | Size | Required? |
|---|---|---|
| **npm Download (`Voxly.app.tar.gz`)** | `3.5 MB` (`3.7 MB` package) | Yes |
| **Installed App (`/Applications/Voxly.app`)** | `9.8 MB` | Yes |
| **Apple Speech / Groq / OpenAI** | `0 MB` extra | Optional engine |
| **WhisperKit Local Models** | `~75 MB` (`Tiny`) – `1.5 GB` (`Large v3 Turbo`) | Downloaded on demand |

---

## 🚀 Deploying & Versioning

`package.json` is the single source of truth for version numbers across npm, `Info.plist` (`CFBundleShortVersionString` & monotonic `CFBundleVersion`), and the in-app **Check Updates** button.

### Local Build & Self-Tests

```bash
# Run Swift core unit checks (22 checks)
swift run VoxlySelfTest

# Run Node CLI tests (3 tests)
npm run test:cli

# Build, install to /Applications/Voxly.app, and launch locally
./scripts/release.sh
```

### Website Deployment (Vercel)

Static landing & documentation pages live in [`website/`](website/) (`index.html`, `docs.html`, `styles.css`, `app.js`) with [`vercel.json`](vercel.json) pre-configured so Vercel deploys `website/` directly and skips the macOS-only `package.json` install:

```bash
# Deploy directly from CLI (after `npx vercel login`)
npx vercel --prod
```
Or import `github.com/pankaj-q/Voxly` in the Vercel Dashboard with **no extra build settings needed**.

### Publishing Updates (`patch` / `minor` / `major`)

<details>
<summary><b>Option A: Automated Release via GitHub Actions (Recommended)</b></summary>

1. Add `NPM_TOKEN` (a Granular Access Token with **Packages: Read & write** and **Bypass 2FA** enabled) to **GitHub Repo → Settings → Secrets and variables → Actions**.
2. Bump the version, commit, and push a `v*.*.*` tag:
   ```bash
   ./scripts/bump_version.sh minor   # e.g. 1.0.0 -> 1.1.0
   git add -A
   git commit -m "Release v1.1.0"
   git tag v1.1.0
   git push origin HEAD --tags
   ```
   [`.github/workflows/release-npm.yml`](.github/workflows/release-npm.yml) builds `Voxly.app` on `macos-15`, runs all Swift + CLI tests, attaches the tarball to GitHub Releases, and publishes to npm with provenance.

</details>

<details>
<summary><b>Option B: Direct Publish from Your Mac Terminal</b></summary>

```bash
npm login                 # one-time login (requires 2FA or Bypass-2FA token)
npm run release:patch     # bumps patch, tests, builds, packages & publishes
# or: npm run release:minor / npm run release:major
```

For public distribution with an Apple Developer account (optional, `$0` ad-hoc works via npm without quarantine), export before building:
```bash
export VOXLY_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export VOXLY_NOTARIZE_PROFILE="notarytool-profile"
```

</details>

---

## 🧱 Tech Stack

- **Language & UI:** Swift 6.0 • SwiftUI • AppKit (`NSStatusItem`, `NSPanel`) • Metal / Accelerate (`vDSP`)
- **Speech Engines:** [WhisperKit](https://github.com/argmaxinc/WhisperKit) CoreML • Apple `Speech` • Groq / OpenAI Whisper APIs
- **Distribution:** Zero-dependency ESM Node CLI (`node >= 18`) • GitHub Actions CI • npm

---

<div align="center">

Built with ❤️ for fast, private Mac dictation • [MIT License](LICENSE)

</div>
