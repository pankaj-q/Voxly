<div align="center">

# 🎙️ Voxly

**Private, ultra-fast voice-to-text for macOS & Windows — speak anywhere, paste cleanly at your cursor.**

[![macOS](https://img.shields.io/badge/macOS-15.0%2B%20(arm64)-000000?style=for-the-badge&logo=apple&logoColor=white)](#platform-support)
[![Windows](https://img.shields.io/badge/Windows-10%2F11%20(x64%20%26%20ARM64)-0078D4?style=for-the-badge&logo=windows&logoColor=white)](#platform-support)
[![Tech](https://img.shields.io/badge/Swift%206%20%2B%20Rust-Tauri%20v2-F05138?style=for-the-badge&logo=rust&logoColor=white)](#-tech-stack)
[![npm](https://img.shields.io/npm/v/voxly?style=for-the-badge&logo=npm&color=CB3837)](https://www.npmjs.com/package/voxly)
[![License: MIT](https://img.shields.io/badge/License-MIT-2563EB?style=for-the-badge)](LICENSE)

*Inspired by Wispr Flow • Native Swift + CoreML on macOS • Rust + Win32 + Tauri v2 on Windows • Bilingual Hinglish*  
*Works seamlessly in Claude, ChatGPT, OpenCode, Codex, Cursor, VS Code, Terminal, PowerShell, Arc, Chrome, Slack & Notes.*

[Quick Start](#-quick-start) • [Features](#-features) • [Hinglish Mode](#-bilingual-hinglish--languages) • [CLI Commands](#-cli-reference) • [Permissions](#-first-run-permissions) • [Deployment](#-deploying--versioning)

</div>

> [!NOTE]
> **What's New in v1.1.5:** GGML header + exact-size model integrity checks (`lmgg` validation + automatic repair of corrupted downloads), fast 5-bit `Large v3 Turbo Q5` (~574 MB, ~3× faster on Windows CPU) with warm `whisper-server`, distinct **Waveform / Glowing Orb / Pulse Bar** Windows HUD styles, and reliable hotkey synchronization (`Ctrl+Space`, `Right Alt` swallow, zero sticky modifiers).

---

## ⚡ Quick Start

### Install on macOS (Apple Silicon `arm64`)
```bash
npm install -g voxly
voxly
```
1. Look for the **waveform icon (`〰`)** in your macOS menu bar → **Open Voxly → Permissions**.
2. Grant **Microphone**, **Accessibility**, and **Input Monitoring** (`Fn` / `Right ⌥` / `Right ⌘`).
3. Download a local **WhisperKit CoreML** model or select Apple Speech / Groq / OpenAI.

### Install on Windows 10 / 11 (`x64` & `ARM64`)
```powershell
npm install -g voxly
voxly
```
1. Voxly opens from your system tray (`%LOCALAPPDATA%\Voxly\app\Voxly.exe`).
2. Check **Permissions** in the sidebar (Microphone privacy + active `WH_KEYBOARD_LL` hotkey hook).
3. In **Engine & Models**, click **Download** on any local Whisper model (`Tiny.en`–`Large v3 Turbo`) or use **Windows Speech** / **Groq Whisper** / **OpenAI**.
4. Hold **`Ctrl + Space`** (default on Windows) or choose **`Right Alt` / `F9`** in **Shortcuts & Audio**.

Or run without installing globally on either OS: `npx voxly`.

---

## 💻 Platform Support

| Requirement | Status | Notes |
|---|---|---|
| **macOS 15.0+ (`arm64`)** | ✅ Supported | Native SwiftUI + AppKit + CoreML GPU |
| **Windows 10 / 11 (`x64`)** | ✅ Supported | Native Rust + Win32 (`WASAPI`, `WH_KEYBOARD_LL`, `SendInput`) + Tauri v2 |
| **Windows 10 / 11 (`ARM64`)** | ✅ Supported | Native ARM64 Windows binary (Snapdragon / Copilot+ PCs) |
| **Linux** | ❌ Not supported | Gracefully exits on install with clear platform message |

### Cryptographic Verification & Secret Storage

- **Ed25519 Signed Release Manifests:** Both npm installs and in-app updates download binaries from pinned `https://github.com/pankaj-q/Voxly/releases/download/v<version>/` assets verified against an embedded Ed25519 public key (`voxly-ed25519-v1`) + `SHA-256` checksum + zip-slip/symlink rejection.
- **OS Key Storage:** API keys are stored in **macOS Keychain** on Mac and **Windows DPAPI** (`CryptProtectData`) on Windows.

---

## ✨ Features

<table>
<tr>
<td width="50%" valign="top">

### 🎹 Instant Global Hotkeys
- **macOS:** **Fn (Globe)**, **Right `⌥`**, **Right `⌘`**, **`⌥Space`**, or **`⌃Space`**
- **Windows:** **`Ctrl + Space`**, **Right `Alt`**, **Right `Ctrl`**, **`Alt + Space`**, **`F8`**, or **`F9`**
- **Hold to Talk** — hold while speaking, release to transcribe & paste
- **Double-Tap Lock** — double-tap for hands-free dictation (`Esc` cancels anytime)
- **Zero accidental sends** — pastes cleanly into your prompt box; *you* decide when to press Enter

</td>
<td width="50%" valign="top">

### 🧠 Local & Cloud AI Engines
- **WhisperKit (macOS CoreML GPU) & Warm `whisper-server` (Windows)** — 100% offline & private (`Tiny.en`, `Base`, `Small`, `Large v3 Turbo` — Q5 `~574 MB` on Windows, CoreML on macOS) with pre-warmed mic capture and resumable `Range` + GGML-verified downloads
- **Built-in OS Engines** — Apple Speech (macOS) & Windows Speech (`System.Speech`)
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

### 🎨 Floating HUD & Cross-OS Sounds
- **3 Luminous HUD Styles** — **5-Bar FFT Waveform**, **Glowing Orb**, or **Pulse Bar**
- **Unified 43-Sound Library (macOS & Windows)** — **`Bottle`** default press/release cue, all **14 macOS sounds** (`Basso`–`Tink`), all **28 Kenney SFX**, plus `None (Silent)` (and custom audio files on macOS)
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

Manage Voxly anytime from your terminal or PowerShell via the `voxly` CLI:

| Command | Action |
|---|---|
| `voxly` *(or `voxly start`)* | Ensures `Voxly.app` (macOS) or `Voxly.exe` (Windows) is installed/updated and launches it |
| `voxly install [--dir <path>] [--force]` | Installs or repairs Voxly into `/Applications` (macOS) or `%LOCALAPPDATA%\Voxly\app` (Windows) |
| `voxly status` | Displays CLI version, installed app path, version, and running PID |
| `voxly doctor` | Checks OS/architecture compatibility, Ed25519/binary integrity, and permissions |
| `voxly update` | Upgrades `voxly` to the latest npm release (`npm install -g voxly@latest`) |
| `voxly stop` | Gracefully quits the running Voxly background app |
| `voxly uninstall` | Stops Voxly and removes the installed application binary |

---

## 🔐 First-Run Permissions

### macOS (`Voxly → Permissions`)
Open the menu bar waveform icon (`〰`) → **Open Voxly → Permissions** to grant:
1. **🎙️ Microphone** — captures voice input from your Mac or headset mic.
2. **♿ Accessibility** — sends isolated `⌘V` keystrokes so transcribed text pastes cleanly into any app.
3. **⌨️ Input Monitoring** — detects global `Fn` / `Right ⌥` / `Right ⌘` hotkeys across all apps.

> [!TIP]
> If you use **`Fn` (Globe)** on macOS, set **System Settings → Keyboard → *"Press 🌐 key to"* → *Do Nothing*** so macOS doesn't open the Emoji picker when holding `Fn`.

### Windows (`Permissions` tab)
1. **🎙️ Microphone Privacy** — verify microphone access is allowed in **Windows Privacy Settings** (1-click shortcut inside Voxly).
2. **⌨️ Global Hotkey Hook (`WH_KEYBOARD_LL`)** — runs automatically without extra UAC setup; click **Restart Global Hook** if a third-party utility interrupts it.
3. **📋 Clipboard Paste (`SendInput`)** — pastes cleanly into active apps (note: elevated Admin windows may require copying from clipboard or running at matching privilege).

---

## 📦 App Size Breakdown

| Component | macOS | Windows (`x64` / `ARM64`) | Required? |
|---|---|---|---|
| **npm CLI Package** | Lightweight CLI (`manifest.json` + Ed25519 verifier) | Lightweight CLI (`manifest.json` + Ed25519 verifier) | Yes |
| **Downloaded App Archive** | `Voxly-macos-arm64.tar.gz` (`~3.5 MB`) | `Voxly-windows-x64.zip` / `arm64.zip` | Downloaded once via signed manifest |
| **Built-in Speech / Groq / OpenAI** | `0 MB` extra | `0 MB` extra | Optional engine |
| **Local Whisper Models** | `~75 MB` (`Tiny`) – `~1.5 GB` (`Large v3 Turbo` CoreML) | `~75 MB` (`Tiny`) – `~574 MB` (`Large v3 Turbo Q5`) | Downloaded on demand |

---

## 🚀 Deploying & Versioning

`package.json` is the single source of truth for version numbers across npm, macOS `Info.plist` (`CFBundleShortVersionString` & monotonic `CFBundleVersion`), Windows (`windows/Cargo.toml`, `windows/app/tauri.conf.json`, `windows/app/ui/index.html`), `website/`, and in-app **Check Updates**.

### Local Build & Self-Tests

```bash
# Run Swift core unit checks (26 checks, macOS)
swift run VoxlySelfTest

# Run Rust workspace tests (Windows)
cargo test --manifest-path windows/Cargo.toml --workspace --lib

# Run Node CLI & cross-OS spec tests
npm run test:cli
npm run test:spec

# Build, install to /Applications/Voxly.app, and launch locally (macOS)
./scripts/release.sh
```

### Website Deployment (Vercel)

Static landing & documentation pages live in [`website/`](website/) (`index.html`, `docs.html`, `styles.css`, `app.js`) with [`vercel.json`](vercel.json) pre-configured so Vercel deploys `website/` directly and skips binary package install:

```bash
# Deploy directly from CLI (after `npx vercel login`)
npx vercel --prod
```
Or import `github.com/pankaj-q/Voxly` in the Vercel Dashboard with **no extra build settings needed**.

### Publishing Updates (`patch` / `minor` / `major`)

<details>
<summary><b>Option A: Automated Release via GitHub Actions (Recommended)</b></summary>

1. Add `NPM_TOKEN` (Granular Access Token with **Packages: Read & write** and **Bypass 2FA**) and `VOXLY_MANIFEST_SIGNING_KEY` (Ed25519 PKCS#8 private key from `.env.signing.local`) to **GitHub Repo → Settings → Secrets and variables → Actions**.
2. Bump the version, commit, and push a `v*.*.*` tag:
   ```bash
   ./scripts/bump_version.sh minor   # e.g. 1.0.4 -> 1.1.0
   git add -A
   git commit -m "Release v1.1.0"
   git tag v1.1.0
   git push origin HEAD --tags
   ```
   [`.github/workflows/release-npm.yml`](.github/workflows/release-npm.yml) builds macOS (`macos-15`) + Windows (`x64` & `ARM64` on `windows-latest`), runs all Swift/Cargo/Node tests, Ed25519-signs `manifest.json`, uploads all archives to GitHub Releases, and publishes the lightweight `voxly` package to npm.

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

- **macOS App:** Swift 6.0 • SwiftUI • AppKit (`NSStatusItem`, `NSPanel`) • Metal / Accelerate (`vDSP`) • CoreML / [WhisperKit](https://github.com/argmaxinc/WhisperKit)
- **Windows App:** Rust • Tauri v2 (WebView2) • Win32 (`WASAPI`, `WH_KEYBOARD_LL`, `SendInput`, `UpdateLayeredWindow`, DPAPI) • `whisper.cpp` (`whisper-server` / `whisper-cli`)
- **Cloud & Distribution:** Groq / OpenAI Whisper APIs • Zero-dependency ESM Node CLI (`node >= 18`) • Ed25519 Signed Manifests • GitHub Actions CI • npm

---

<div align="center">

Built with ❤️ for fast, private macOS & Windows dictation • *Turn Your Voice Into Productivity.* • [MIT License](LICENSE)

</div>
