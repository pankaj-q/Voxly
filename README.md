# Voxly (macOS Voice-to-Text)

A native Swift macOS menu-bar dictation app inspired by Wispr Flow. Speak in any application (OpenCode, Codex, ChatGPT, Claude, terminals, browsers, or editors) and insert clean text right at your cursor.

## Platform Support

- **macOS Only (Apple Silicon `arm64`, macOS 15.0 Sequoia or newer)**
- **Windows / Linux are NOT supported**, because Voxly is built directly on Apple-native frameworks (`AppKit`, `SwiftUI`, `AVFoundation`, `CoreAudio`, `ApplicationServices` accessibility/paste events, `WhisperKit` CoreML GPU acceleration, Apple `Speech`, and macOS `FoundationModels`).

## Install & Run via npm (End Users)

```bash
# Install globally on macOS (extracts Voxly.app into /Applications or ~/Applications)
npm install -g voxly

# Launch Voxly in the menu bar
voxly
```

Or run directly without permanent global install:

```bash
npx voxly
```

### CLI Commands

```bash
voxly              # Ensure Voxly.app is installed/updated and launch it
voxly status       # Show installed bundle path, app version, and running PID
voxly doctor       # Check macOS version, Apple Silicon arch, signature & permissions
voxly update       # Upgrade to the latest version published on npm
voxly stop         # Quit the running Voxly background app
voxly uninstall    # Stop Voxly and remove Voxly.app from Applications
```

## Features

- **Global Hotkey (`Fn`, Right `⌥`, Right `⌘`, `⌥Space`, or `⌃Space`)**:
  - **Hold to Talk**: hold key to record, release to transcribe & paste into the active app (never types mid-speech; never sends without your Enter key).
  - **Double-Tap Lock**: double-tap the hotkey for hands-free dictation; tap once more to finish (`Esc` to cancel).
- **Glowing Recording HUD**: choose **5-Bar Waveform**, **Glowing Orb**, or **Glowing Bar**.
- **Customizable UI & Cue Sounds**: per-action sound customization with bundled Kenney sounds, macOS sounds, or your own audio files.
- **Multiple Speech-to-Text Engines**:
  - **WhisperKit (Local CoreML GPU)** — private, offline Apple Silicon transcription (`Tiny.en`, `Base.en`, `Base`, `Small.en`, `Small`, **Official 4-layer `Large v3 Turbo`**).
  - **Apple Speech (Built-in)** — zero-download macOS dictation option.
  - **Groq / OpenAI Whisper API** — optional cloud transcription with your own API key.
- **Hinglish Support**: speak English or Hindi naturally — English stays English, and Hindi avoids Urdu script and converts cleanly to Roman Hinglish (or Devanagari Hindi in Auto mode).
- **Smart Formatting, Dictionary & Snippets**: offline filler removal, spoken formatting (`new line`, `scratch that`), optional Apple Intelligence / Cloud LLM cleanup with prompt-answer protection, custom word replacements, and voice snippets.

## First-Run macOS Permissions

Open **Voxly → Permissions** (from the menu bar icon) to grant:
1. **Microphone** — capture audio.
2. **Accessibility** — auto-paste (`⌘V`) into OpenCode, Codex, ChatGPT, Claude, and any active app.
3. **Input Monitoring** — detect global `Fn` / `Right ⌥` / `Right ⌘` hotkeys across all apps.

> **Tip for `Fn` (Globe) key:** In **System Settings → Keyboard**, set *"Press 🌐 key to"* → **Do Nothing** so macOS doesn't pop up the Emoji picker when holding `Fn`.

---

## Deploying & Versioning (Maintainer Workflow)

`package.json` is the **single source of truth** for the app version (`CFBundleShortVersionString`, monotonic `CFBundleVersion`, npm package version, and in-app update checker).

### First-Time Publish Setup

1. Authenticate with npm (one-time):
   ```bash
   npm login
   ```
2. Build, test, package `prebuilt/Voxly.app.tar.gz`, and publish `v1.0.0`:
   ```bash
   ./scripts/deploy_npm.sh
   ```

> **Note on Apple Signing & Gatekeeper:** By default `build_app.sh` uses ad-hoc signing (`codesign --sign -`). For frictionless public downloads across external Macs without macOS Gatekeeper warnings (and so Accessibility permissions persist across updates), set:
> ```bash
> export VOXLY_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
> export VOXLY_NOTARIZE_PROFILE="notarytool-profile"   # optional xcrun notarytool profile
> ```

### Shipping Updates After Adding New Features

Whenever you implement new features or bug fixes in Swift/UI:

```bash
# Option A: One command to bump version (patch / minor / major / 1.2.0), test, build, package & publish:
npm run release:patch    # 1.0.0 -> 1.0.1
npm run release:minor    # 1.0.0 -> 1.1.0
npm run release:major    # 1.0.0 -> 2.0.0

# Option B: Step-by-step control
./scripts/bump_version.sh minor   # bumps package.json version (1.0.0 -> 1.1.0)
./scripts/package_npm.sh          # runs VoxlySelfTest + CLI tests + release build + tar + dry-run
npm publish --access public       # publishes new version to npm
```

Users can then upgrade via `npm install -g voxly@latest`, `voxly update`, or the in-app **Check Updates** button.

### Local Build & Tests Only

```bash
swift run VoxlySelfTest     # Run Swift core unit checks
npm run test:cli            # Run Node CLI tests
./scripts/release.sh        # Rebuild & launch /Applications/Voxly.app locally
```
