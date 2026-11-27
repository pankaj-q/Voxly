# WhisperFlow (Personal macOS Voice-to-Text)

A native Swift macOS menu-bar dictation app inspired by Wispr Flow. Speak in any application (OpenCode, Codex, ChatGPT, Claude, terminals, browsers, or editors) and insert clean text right at your cursor.

## Features

- **Global Hotkey (`Fn`, Right `⌥`, Right `⌘`, `⌥Space`, or `⌃Space`)**:
  - **Hold to Talk**: hold key to record, release to transcribe & paste into the active app.
  - **Double-Tap Lock**: double-tap the hotkey for hands-free dictation; tap once more to finish (`Esc` to cancel).
- **Glowing Rectangular Recording HUD**: dark glass rounded-rectangle HUD with a glowing pulsing microphone icon and animated equalizer bars while recording.
- **Press & Release Sound Cues**: audible chime when you press the shortcut key and when you release it.
- **Multiple Speech-to-Text Engines**:
  - **WhisperKit (Local CoreML GPU)** — private, offline Apple Silicon transcription (`Tiny.en`, `Base.en`, `Base`, `Small.en`, `Small`, `Large-v3-Turbo`).
  - **Apple Speech (Built-in)** — zero-download macOS dictation option.
  - **Groq / OpenAI Whisper API** — optional cloud transcription with your own API key.
- **Smart Formatting, Dictionary & Snippets**:
  - Offline rule cleanup (removes fillers like *um/uh*, collapses stutters, cleans punctuation).
  - Optional **Apple Intelligence** (`FoundationModels` on macOS 26+) or **Cloud LLM** polish.
  - Custom word replacements & voice snippets.
- **Universal Paste**: snapshots your clipboard, pastes via isolated `.privateState` `⌘V` into any app, and restores your previous clipboard automatically.

## Build, Release & Run

```bash
# Build release .app bundle into ./dist/WhisperFlow.app
./scripts/build_app.sh

# Build, install into /Applications/WhisperFlow.app, and launch
./scripts/release.sh
```

Launch anytime via Spotlight (`⌘Space` → **WhisperFlow**), or enable **Launch WhisperFlow automatically at Mac login** in **Shortcuts & Audio**.

## First-Run macOS Permissions

Open **WhisperFlow → Permissions** (from the menu bar icon) to grant:
1. **Microphone** — capture audio.
2. **Accessibility** — auto-paste (`⌘V`) into OpenCode, Codex, ChatGPT, Claude, and any active app.
3. **Input Monitoring** — detect global `Fn` / `Right Option` hotkeys across all apps.

> **Tip for `Fn` (Globe) key:** In **System Settings → Keyboard**, set *"Press 🌐 key to"* → **Do Nothing** so macOS doesn't pop up the Emoji picker when holding `Fn`.

## Self-Test

```bash
swift run WhisperFlowSelfTest --test-whisper
```
