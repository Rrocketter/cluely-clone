# Glass — design

Source brief: `plan.md` (repo root). The user skipped the brainstorming questions and asked to build the brief as written, so every decision below that the brief does not state is marked **(my call)**.

## Intent

A personal, native macOS menu-bar app: a translucent, always-on-top overlay that sees the screen, hears both sides of a call, and streams short AI answers. The overlay must be invisible to screen sharing and screen recording. Single user (the author), single machine (Apple M3 Pro, macOS 26.2).

## Goals (v1)

1. Invisible, non-activating, always-on-top overlay panel, hidden from Dock/Cmd+Tab, over fullscreen apps and all Spaces.
2. Ask-about-screen: screenshot + optional question → streamed answer (Markdown with highlighted code).
3. Live listen: system audio ("them") + mic ("me") → local continuous transcription → rolling labeled transcript → "what should I say" → short speakable answer.
4. Auto mode: detect questions directed at me in "them" speech and pre-generate an answer.
5. Two backends behind one protocol: Claude Messages API (REST, streaming) and the local `claude -p` CLI.
6. Settings persisted across launches; API key in Keychain; launch at login.
7. `make build` / `make run` from a clean clone.

## Non-goals / cut from v1 (YAGNI) **(my call)**

- **Frontmost-window capture.** v1 captures the display the overlay is on (minus the overlay). Window picking adds UI and edge cases; the full display covers the LeetCode/meeting cases.
- **Accessibility permission.** Global hotkeys use Carbon `RegisterEventHotKey`, which needs no Accessibility grant, and that removes one whole permission flow. No third-party hotkey library is needed.
- **Multiple overlay windows.** One panel that grows/shrinks; transcript and answer are sections of it.
- **OpenAI/local-model backends.** Only the protocol seam is built.
- **Adding/deleting prompt presets.** The four presets (Interview, Meeting, Sales call, General) ship built in; their text is editable and one is selected. No custom-preset CRUD.
- **Persisting transcripts or chat history to disk.** Session memory lives in RAM only and is cleared via a "New session" action.
- **Speaker diarization** beyond the source (system audio = them, mic = me).
- **whisper.cpp in the app** unless the M1 spike shows it beats SpeechAnalyzer (see Transcription).

## Anti-goals

- Overlay visible in QuickTime/Zoom/Meet capture: this would be a failure even if everything else works.
- Overlay stealing focus from the app being typed in.
- Silent failure on denied permissions.
- Any network traffic other than the configured model backend; no telemetry.
- Reconfiguring anything after relaunch.

## Constraints and environment findings

- macOS 26.2, arm64. Xcode 16.0 is installed but only ships the macOS 15.0 SDK. The Command Line Tools have **Swift 6.2.3 + macOS 26.2 SDK**. **(my call)** Build with the CLT toolchain (`DEVELOPER_DIR=/Library/Developer/CommandLineTools`, set in the Makefile) so SpeechAnalyzer and other macOS 26 APIs are available. Deployment target macOS 26.0.
- Swift Testing works under CLT only with explicit `-F/-rpath` to `/Library/Developer/CommandLineTools/Library/Developer/Frameworks`. The Makefile `test` target passes these. (XCTest is not available in CLT, so use Swift Testing only.)
- SwiftPM builds the executable; the Makefile assembles `build/Glass.app` (Info.plist, entitlements, ad hoc or self-signed codesign).
- **TCC caveat (my call):** with pure ad hoc signing, macOS may treat every rebuild as a new app and re-ask for Screen Recording/Microphone. The Makefile takes `SIGN_IDENTITY` (default `-`, ad hoc). The README documents creating a local self-signed "Glass Dev" code-signing certificate so grants survive rebuilds.
- No telemetry. Dependencies: system frameworks only (whisper.cpp only if the spike picks it).

## Architecture

SwiftPM package with two targets:

- `GlassCore` (library, no AppKit UI): pure, unit-tested logic: settings model + persistence, hotkey parsing/formatting, transcript buffer + speaker labeling, question detector, backend protocol, SSE parser, `claude -p` stream-json parser, Markdown block parser, prompt assembly, Keychain wrapper.
- `Glass` (executable): AppKit/SwiftUI shell: `AppDelegate`, menu bar item, `OverlayPanel`, SwiftUI views, settings window, hotkey registration, ScreenCaptureKit capture, audio capture, transcription engine, permissions coordinator.
- `GlassCoreTests`: Swift Testing.

### Overlay panel

- `NSPanel` subclass, styleMask `[.nonactivatingPanel, .borderless, .fullSizeContentView]`, `level = .statusBar` (raised to `.screenSaver` if needed to sit over fullscreen), `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`, `sharingType = .none`, `isMovableByWindowBackground = true`, `hidesOnDeactivate = false`. `canBecomeKey = true` so the question field can take typing without activating the app (the frontmost app stays frontmost).
- App is `LSUIElement` (menu bar only). The settings window also gets `sharingType = .none` **(my call)**.
- Visual: dark `NSVisualEffectView` (`.hudWindow` material), rounded corners, opacity from settings. Compact bar (~520×56) by default, expands up to ~520×600 when there is a transcript or answer.
- **Known risk:** some recent macOS builds reportedly let ScreenCaptureKit-based capturers ignore `sharingType = .none`. M1 tests this with QuickTime and Zoom. If it fails, stop and present options.

### Hotkeys

Carbon `RegisterEventHotKey`, rebindable, stored as `Hotkey(keyCode, modifiers)` with a parser/formatter for strings like `cmd+shift+space`. Defaults:

| Action | Default |
|---|---|
| Toggle overlay | ⌘⇧Space |
| What should I say | ⌘⇧Return |
| Screenshot + ask | ⌘⇧S |
| Move overlay ←→↑↓ | ⌃⌥ + arrows **(my call)** |

The brief says "arrow keys plus a modifier". **(my call)** Use ⌃⌥ rather than ⌘⇧, because ⌘⇧+arrows is "extend selection" in every text editor, and a global hotkey would hijack it. Also note that ⌘⇧S is "Save As" in many apps; it is kept as the brief asks, but it is rebindable. Duplicate bindings are rejected in settings, and a registration failure (taken by another app) shows inline in settings.

### Screen capture

`SCScreenshotManager.captureImage` on the overlay's display, with an `SCContentFilter` that excludes all windows of our own app (belt and braces on top of `sharingType`). JPEG-encoded, longest side capped at ~1568 px **(my call)**, to stay within model image limits and keep latency down.

### Audio capture

One `SCStream` with `capturesAudio = true` (system audio, excludes own process) and `captureMicrophone = true` (macOS 15+). The two arrive as separate `SCStreamOutputType.audio` / `.microphone` sample buffers. That gives the them/me split without AVAudioEngine. If the mic output turns out unreliable, fall back to `AVAudioEngine` input for mic only. The stream needs a video config; use a minimal one (2×2, 1 fps) and drop the frames.

### Transcription

The brief asks for a spike. Candidates:

1. **SpeechAnalyzer + SpeechTranscriber** (macOS 26, on-device, streaming, volatile + final results, no dependency). The model downloads via `AssetInventory` on first use.
2. **whisper.cpp** (`brew install whisper.cpp`, base.en model), driven by chunking audio every few seconds.

**(my call)** Default bias toward SpeechAnalyzer: no dependency, true streaming with volatile partials (low perceived latency), and Apple-managed models. The M1 spike measures both on the same recorded clip: word error by inspection and end-of-utterance-to-final-text latency. whisper.cpp wins only if SpeechAnalyzer's accuracy is clearly worse. The result gets reported to the user with the reason. The engine sits behind a `TranscriptionEngine` protocol; a settings choice exists only if both ship.

One analyzer instance per source (them, me). Each emits `TranscriptSegment(speaker, text, isFinal, start, end)` into the `TranscriptBuffer`.

### Transcript buffer (unit-tested)

- Keeps final segments plus at most one volatile segment per speaker (a new volatile replaces the previous one; a final replaces its volatile).
- Merges consecutive final segments from the same speaker within 1.5 s into one line **(my call)**.
- `window(lastMinutes:)` returns lines in the last N minutes (default 3 **(my call)**), formatted `them: …` / `me: …` for prompts.
- Caps memory at ~30 minutes.

### Auto mode — question detection (unit-tested)

**(my call)** Pure function over finalized **"them"** lines only:

- A line is a candidate if it ends with `?`, **or** starts with an interrogative/imperative opener (`what, why, how, when, where, which, who, can you, could you, would you, do you, did you, have you, are you, tell me, walk me through, describe, explain, talk about, give me an example`), **and** has at least 4 words.
- Ignore if "me" spoke after it (I'm already answering), or if it duplicates (normalized) the last triggered question.
- Cooldown of 20 s between auto-triggers.
- Wait 1.2 s of "them" silence after the final segment before firing, so a multi-sentence question completes.

Fires the same "what should I say" flow. The UI marks the answer "auto".

### Backends

```swift
protocol ModelBackend: Sendable {
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<String, Error>  // text deltas
}
struct ModelRequest { system: String; messages: [ChatMessage]; model: String; maxTokens: Int }
struct ChatMessage { role: .user/.assistant; parts: [.text(String) | .imageJPEG(Data)] }
```

- **ClaudeAPIBackend:** `URLSession.bytes` POST to `https://api.anthropic.com/v1/messages` with `stream: true`, headers `x-api-key`, `anthropic-version: 2023-06-01`, `anthropic-beta: server-side-fallback-2026-07-01,thinking-binding-controls-2026-08-01`. Body: `model` (default **`claude-sonnet-5-5`**, the current Sonnet; configurable), `max_tokens: 16000`, `thinking: {type: "adaptive", block_binding: {prefix_mismatch_behavior: "drop_block"}}`, `output_config: {effort: <setting, default "low">}` **(my call: low effort for latency, since answers are short)**, `fallbacks: "default"` (server-side refusal fallback, per the claude-api skill's default for Sonnet 5.5), `system`, `messages`. Images are sent as `{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":…}}` before the text block. An `SSEParser` (unit-tested) turns the event stream into `text` deltas and, separately, **accumulates the full assistant content blocks** (text, plus thinking blocks with their `signature`) so they can be replayed unchanged. It surfaces `error` events, HTTP errors, and `stop_reason: "refusal"` as readable messages.
- **ClaudeCLIBackend:** spawns `claude -p --output-format stream-json --input-format stream-json --verbose --include-partial-messages` with the system prompt passed via the CLI's system-prompt flag and tools disabled. Each request writes one stream-json user message (text + base64 image blocks) to stdin and parses text deltas from stdout (parser unit-tested on recorded fixtures). Conversation memory comes from `--resume <session_id>` (captured from the init event) **(my call)**. Exact flags are verified against `claude --help` (v2.1.304) when implemented. The `claude` binary path is configurable, defaulting to the one resolved at first run (`~/.local/bin/claude`).
- **Session memory:** `ChatSession` holds the message list **append-only**. Current models bind thinking blocks to the exact prior conversation, so earlier turns (including images) are never edited or stripped, and the system prompt is frozen for the life of a session. Changing preset or pressing "New session" starts a fresh session. To cap cost, the overlay suggests "New session" once a session reaches 20 turns **(my call)**. `drop_block` is the safety net if a mismatch slips through.

### Prompts

Four presets with editable text; the selected one is the system prompt. A shared suffix enforces the format: "Answer short and skimmable: 2–4 bullet points first, then `---`, then optional detail." The overlay shows the bullets and collapses the content after `---` behind "More" (the expand behavior from the brief).

- Ask-about-screen with an empty question → "Solve or explain what is on screen."
- What-should-I-say → the transcript window + optional screenshot (setting, default off **(my call)**, since it costs latency) + "Give me what to say next, in first person, speakable."

### Markdown rendering (unit-tested parser)

Small block parser: headings, bullets, numbered lists, paragraphs, fenced code (with language), `---`. Inline formatting via `AttributedString(markdown:, options: .inlineOnlyPreservingWhitespace)`. Code blocks: monospaced, a regex-based highlighter for keywords/strings/comments/numbers covering Swift/Python/JS/Java/C++/Go **(my call)**, plus a copy button. No dependency.

### Settings (unit-tested persistence)

A `Settings` Codable struct stored as JSON in `UserDefaults` under one key, with defaults for missing fields so older data still decodes. Fields: backend kind, model, CLI path, hotkeys, transcription engine (if two ship), overlay opacity, preset texts, selected preset, transcript window minutes, include-screenshot-in-say, auto mode, launch at login, and overlay frame. The API key lives in Keychain (`kSecClassGenericPassword`, service `com.rrocketter.glass`), never in defaults. Launch at login uses `SMAppService.mainApp`.

### Permissions

A `PermissionsCoordinator` checks before each feature and requests at the moment of use:

- **Screen Recording** (screenshot, and system audio via SCK): preflight `CGPreflightScreenCaptureAccess`. If not granted, the overlay shows an explanation card with "Open System Settings" (deep link to Privacy › Screen Recording) and a "relaunch needed" note.
- **Microphone** (live listen "me"): `AVCaptureDevice.requestAccess(for: .audio)`. If denied, listen runs with "them" only and shows a banner.
- **Speech/transcription assets**: SpeechAnalyzer asset download progress is shown in the overlay.

Each failure lands as a visible card, never a crash or a no-op.

## Milestones

- **M0** Scaffold: Package, Makefile (build/run/test/clean/install), Info.plist, entitlements, menu bar app that launches, Settings persistence + Keychain (TDD).
- **M1** Risk spike: (a) invisible panel verified with QuickTime + Zoom share; (b) SCK system audio produces non-silent buffers; (c) transcription latency spike + engine choice. **Stop and report if any fails.**
- **M2** Overlay UI, hotkeys, screenshot ask-about-screen, Claude API streaming, Markdown.
- **M3** Live listen: transcript buffer, labels, what-should-I-say.
- **M4** Auto mode, presets, `claude -p` backend, launch at login, polish, README.

Manual test checklists for untestable parts go in `docs/superpowers/manual-tests.md`.

## Left to the builder

Exact panel sizes/padding, colors, animation, highlighter token lists, SSE/stream-json fixture contents, file layout inside targets.
