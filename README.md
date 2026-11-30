<div align="center">

<img src="docs/flower.png" width="180" alt="Petalpal, a pink flower with two little eyes">

# Petalpal

**A tiny flower that lives in your Mac's menu bar, listens to your meetings, and whispers what to say.**

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-111?logo=apple&logoColor=white)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org)
[![On-device transcription](https://img.shields.io/badge/transcription-on--device-34C759)](#privacy)
[![Powered by Claude](https://img.shields.io/badge/brain-Claude-D97757)](https://claude.com/claude-code)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

</div>

---

You're on a call. Someone asks about a project you only half remember, and three people have been talking for twenty minutes. Petalpal sits in your menu bar, keeps track of everything that's said, knows your project, and quietly shows you an answer you can read out loud.

<p align="center">
  <img src="docs/panel-answers.png" width="270" alt="Suggested answer to a question from the call">
  <img src="docs/panel-alert.png" width="270" alt="Live fact check flagging a false claim">
  <img src="docs/panel-transcript.png" width="270" alt="Live transcript with call and mic lines">
</p>
<p align="center">
  <img src="docs/panel-talk.png" width="270" alt="Talk mode: Petal answering out loud">
</p>

## What it does

| | |
|---|---|
| 💬 **Say this** | When someone asks you something, a short answer you can say appears, grounded in your project's docs and code. It streams in word by word. |
| 🗣️ **Talk to it** | Press **Talk** (⌘T) and just speak. Petal answers out loud, like a conversation: no chat, no typing. It remembers what you said and knows your project. |
| 🎀 **A cute voice** | Free neural voices from [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) (Heart, Bella, Sky…) that run locally, with a Cute pitch setting. Falls back to Apple voices. |
| 🟢 **Live Assist** | Click the flower. It answers every question the moment it's asked, shows the newest answer large, and can read it into your headphones. |
| ↩️ **Catch me up** | Zoned out? One click gives you a summary of the last few minutes and anything that was asked of you. |
| ✅ **Live fact check** | Every 20 seconds, numbers, dates and claims are checked against the web and your project. The flower turns red when something's off. |
| 📷 **Screenshots** | One click (⇧⌘S) captures the meeting screen, without Petalpal's own panel, and pins it into the transcript at that moment. |
| 🎥 **Record the meeting** | Records the whole screen with call audio and your mic in one `.mov`. |
| 📝 **Never forget a meeting** | Every meeting gets its own folder in `~/Documents/Petalpal` with `transcript.md`, `screenshots/` and `recording.mov`. |
| 📂 **Knows your projects** | Auto-detects git repos and projects on your Mac. Pick one when the call starts and add your own notes. |
| 📞 **Any call, any device** | Hears any app on the Mac (Google Meet in the browser, Zoom, Teams, Slack, FaceTime) through system audio, *and* a call on your phone through the mic. Both sides are transcribed. |
| 🌸 **A little friend** | An animated 3D flower that works while it thinks, turns red on bad facts, and reacts when you poke it. 17 other bots are in the menu if you'd rather. |

## How it works

```mermaid
flowchart LR
    A[🎧 Call audio<br/>ScreenCaptureKit] --> T[Apple SpeechAnalyzer<br/><i>on-device</i>]
    B[🎙️ Microphone<br/>AVAudioEngine] --> T
    T --> L[Live transcript]
    P[📂 Project folder<br/>+ your notes] --> C
    L --> C[Claude<br/>via the Claude Code CLI]
    C --> S[💬 Say this]
    C --> F[✅ Fact check<br/>+ web search]
    C --> U[↩️ Catch-up]
```

- **Audio never leaves your Mac.** Apple's on-device `SpeechAnalyzer` transcribes both streams locally.
- **No API key.** Petalpal uses the [Claude Code](https://claude.com/claude-code) CLI you're already signed in to, running `claude -p` in the background with only read-only tools (`Read`, `Grep`, `Glob`, `WebSearch`).
- **Project context** is your notes plus the folder's file tree, README and docs. Claude can also search the folder when it needs a detail.

## Requirements

- macOS 26 or newer (for `SpeechAnalyzer` and Liquid Glass-era SwiftUI)
- Xcode 26 / Swift 6.2 toolchain
- [Claude Code](https://claude.com/claude-code), signed in: `claude auth login`

## Install

```bash
git clone https://github.com/Manavarya09/petalpal.git
cd petalpal
./build-app.sh --open
```

The flower appears in your menu bar. To keep it, drag `Petalpal.app` into `/Applications`.

**Optional: the cute Kokoro voice** (free, about 200 MB, runs on your Mac):

```bash
./scripts/setup-kokoro.sh
```

Or click `…` → Voice → **Set Up Kokoro Voices** in the app. It needs [uv](https://docs.astral.sh/uv/) or Python 3.10–3.13.

On first **Start**, macOS asks for:

1. **Microphone**: to hear you and the room.
2. **Screen & System Audio Recording**: to hear the call playing on your Mac. Turn it on in System Settings → Privacy & Security, then reopen Petalpal.
3. A one-time download of Apple's speech model (about a minute).

You only grant these once. `build-app.sh` signs the app with a private certificate it makes on your Mac (kept in `~/Library/Application Support/Petalpal`), so macOS remembers your answers when you rebuild.

## Using it

1. Click the flower in the menu bar → **Start**.
2. Pick the project the call is about. Petalpal lists the projects it found on your Mac, or choose **General meeting**.
3. Keep the panel open, or click **Keep on Top** in the `…` menu to float it over your call.
4. Read the answers, press **Catch Up** (⌘K) when you drift, **Answer** (⌘↩) to ask for help now, or type a question at the bottom.
5. Click the flower for **Live Assist**. Turn on **Read Answers Aloud** in the `…` menu if you're wearing headphones.
6. Press 📷 for a screenshot or ⏺ to record the meeting.
7. No meeting? Press **Talk** and chat with Petal out loud. Press Esc or **End** to stop.
8. Press **Stop**. The meeting folder in `~/Documents/Petalpal` holds the transcript with screenshots inline, the answers, the fact checks and the recording.

Manage projects from the project name in the header or `…` → **Projects…**. Found projects have a ＋ to add them. Remove one with − or by right-clicking it. Change the folder Petalpal scans from the **Found** section's menu.

## Privacy

| Stays on your Mac | Sent to Claude (through your Claude Code login) |
|---|---|
| All audio | Transcript text |
| Speech recognition | Your project notes, file tree, README and docs |
| Screenshots and recordings | Files Claude chooses to read from the project folder |
| Saved transcripts | |

Recording laws differ by place. In many places, everyone on a call has to agree to being recorded or transcribed, so tell people you're using it.

## Status

**v0.1, early.** It builds and the UI works. Known rough edges:

- With laptop speakers, the mic also picks up the call, so lines can show up twice. Headphones fix it, and you need them for Read Answers Aloud too.
- Each answer takes a few seconds because the Claude CLI starts up on every request.
- English-first. It uses your Mac's locale when Apple supports it.
- Talk mode doesn't listen while Petal is speaking, so you can't interrupt it mid-sentence yet.
- Siri voices can't be used by apps outside Apple's own. Use Kokoro or an Apple Premium voice (System Settings → Accessibility → Spoken Content).

## Project layout

```
Sources/Petalpal/
  PetalpalApp.swift   menu bar app, floating window, README image renderer
  Views.swift         panel, lists, project picker and editor
  AppState.swift      meeting session: transcript, answers, catch-up, fact check
  Audio.swift         mic + system audio capture, on-device transcription
  Capture.swift       screenshots and full-meeting recording (ScreenCaptureKit)
  VoiceChat.swift     Talk mode: listen, take turns, answer out loud; voice settings
  Speaker.swift       speaks with Kokoro (local server) or Apple voices, in order
scripts/
  setup-kokoro.sh     installs the free Kokoro voice (venv + 88 MB model)
  kokoro_server.py    tiny local server Petalpal starts for Kokoro
  Brain.swift         runs Claude through the local Claude Code CLI
  Projects.swift      projects, context building, project auto-detect
Sources/BotAvatarsKit/   vendored avatar library (MIT), patched for macOS
```

Regenerate the screenshots with `swift build && .build/debug/Petalpal --snapshot docs`. They use demo data only.
Run the tests with `swift test`, or `PETALPAL_LIVE=1 swift test` to include a real streamed reply from Claude.

## Credits

- Bot avatars: [BotAvatarsKit](https://github.com/Jakubantalik/Libraries.dev) by Jakub Antalik (MIT), vendored with two small macOS patches marked `Petalpal patch`.
- Transcription: Apple's `SpeechAnalyzer`. Audio: `ScreenCaptureKit` and `AVAudioEngine`.
- Brain: [Claude](https://claude.com) through Claude Code.
- Voice: [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) by hexgrad (Apache-2.0), run with [kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx) (MIT). The model is downloaded by the setup script, not included in this repo.

## License

[MIT](LICENSE)
