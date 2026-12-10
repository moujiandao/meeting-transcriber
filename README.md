# Meeting Transcriber

Local, privacy-first meeting recorder and transcriber for macOS (Apple Silicon). Records your microphone (**Me**) and system audio (**Them**) separately in the background during Zoom calls, browser meetings, and screen shares, then saves clean Markdown transcripts locally on your Mac.

## Quick Download & Install (`.dmg`)

1. **[Download MeetingTranscriber.dmg (Latest Release)](https://github.com/moujiandao/meeting-transcriber/releases/latest/download/MeetingTranscriber.dmg)** *(direct download; or browse all versions on the [Releases page](https://github.com/moujiandao/meeting-transcriber/releases))*.
2. Open `MeetingTranscriber.dmg` and drag **Meeting Transcriber.app** into your **Applications** folder.
3. Launch **Meeting Transcriber**, open **Settings > Models**, and download at least one local transcription model (recommended: **Parakeet Unified EN 0.6B**).
4. Click **Start Recording** (or press `⌃⌥R`) and allow **Microphone** and **System Audio Recording** when macOS prompts you.

> **First-launch note:** If macOS warns that the app is from an unidentified developer, right-click **Meeting Transcriber.app** in Applications and choose **Open** (or allow it in **System Settings > Privacy & Security**).

## Requirements

- macOS 14.2 or later (Core Audio Process Taps)
- Apple Silicon (`arm64`: M1, M2, M3, M4)

## Features

- **Background recording built for meetings:** Uses native Core Audio HAL `IOProc`s and a global `CATapDescription` process tap (no `ScreenCaptureKit`, no virtual audio drivers, no bots joining your calls). Continues recording cleanly across Zoom calls, screen shares, and speaker/headphone switches.
- **Preserves AirPods & Bluetooth audio quality:** When **System Default** is selected for Input, Meeting Transcriber automatically prefers your built-in or wired microphone whenever Bluetooth headphones are active so macOS does not degrade headphone playback to mono hands-free mode.
- **Separate `Me` / `Them` Markdown transcripts:** Transcribes Input and Output tracks after you click Stop (keeping CPU/GPU free during calls), removes overlapping speaker bleed, merges turns chronologically, and autosaves Markdown with YAML frontmatter.
- **Independent Input & Output CoreML models:** Download, manage, and assign Apple Neural Engine models directly in **Settings > Models**:
  - `Parakeet Unified EN 0.6B` (English, fast)
  - `Parakeet TDT 0.6B v2` (English, high accuracy)
  - `Parakeet TDT 0.6B v3` (25 European languages)
  - `Canary 1B v2` (multilingual transcription & translation)
- **Silent global hotkeys & menu bar indicator:** Start and stop recording from any app using `⌃⌥R` (customizable in **Settings > Hotkeys**) without popping the window back up. The menu bar displays `财` while recording is active.
- **History, folders & custom filenames:** Browse saved transcripts in **History**, rename recordings, organize them into folders, and customize your save folder and filename template in **Settings > Storage** (default: `transcript{seq}_{YYYY-MM-DD}.md`, supporting `{seq}`, `{YYYY-MM-DD}`, `{HHmm}`, and `{title}`).

## Building from Source

Requires macOS 14.2+ and Apple Command Line Tools (`xcode-select --install`; full Xcode is not required):

```bash
# Run unit tests
swift test

# Build release .app and drag-and-drop .dmg in dist/
./scripts/build-dmg.sh
```

The built app and disk image are output to `dist/Meeting Transcriber.app` and `dist/MeetingTranscriber.dmg`.
