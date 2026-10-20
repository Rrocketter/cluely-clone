# Build "Glass" (a Cluely-style invisible AI overlay for macOS)

## What I want

A native macOS menu-bar app that works like Cluely. A translucent, always-on-top overlay that can see my screen and hear what is being said, and gives me AI answers in real time. The overlay must be invisible to screen sharing and screen recording, so if I am on Zoom, Google Meet, or a screen-recorded interview, the other side never sees it.

This is a personal project. I am the only user. Call the app "Glass" (working name, I may rename it later). Put it in ~/Developer/glass.

## Core features (v1)

1. Invisible overlay window
   - Floating panel, always on top, stays over fullscreen apps and other Spaces.
   - Excluded from screen capture. Use NSWindow.sharingType = .none so Zoom, Meet, QuickTime, and OBS cannot see it. Verify this actually works on my macOS version by recording the screen in QuickTime during testing.
   - Does not steal focus from the app I am typing in (non-activating panel).
   - Hidden from the Dock and Cmd+Tab (LSUIElement, lives in the menu bar).
   - Global hotkeys. Cmd+Shift+Space toggles show/hide. Cmd+Shift+Enter asks "what should I say next". Cmd+Shift+S takes a screenshot and asks about it. Arrow keys plus a modifier move the window around. Make all of these rebindable in settings.
   - Dark, glassy, minimal UI. Small by default, expands when there is an answer. Markdown rendering for answers, including code blocks with syntax highlighting.

2. Screen understanding
   - Capture the current screen (or the frontmost window) with ScreenCaptureKit, excluding the overlay itself from the capture.
   - "Ask about screen" mode. I type a question (or hit the hotkey with no question) and it sends the screenshot plus my question to the model. Default prompt with no question is "solve or explain what is on screen".

3. Live listen mode
   - Capture system audio (what other people in the call are saying) and my mic, with ScreenCaptureKit audio capture and AVFoundation.
   - Transcribe locally and continuously. Use whisper.cpp with a small or base model, or Apple's SpeechAnalyzer / SFSpeechRecognizer if it is good enough on this machine. Pick whichever gives the best latency-to-accuracy tradeoff after a quick spike, and tell me which you picked and why.
   - Rolling transcript shown in the overlay, with speaker labeled as "them" vs "me" based on which audio source it came from.
   - "What should I say" button and hotkey. Sends the last N minutes of transcript plus an optional screenshot to the model and returns a short, speakable answer. Keep answers short and skimmable, bullet points first, detail below if I expand it.
   - Auto mode toggle. When on, it detects questions directed at me in the transcript and pre-generates an answer without me pressing anything.

4. Model backend
   - Primary backend should be the Claude API via the official Swift or REST interface, model configurable, defaulting to the latest Sonnet-class model. Stream responses token by token into the overlay.
   - Also support running through the local `claude` CLI in headless mode (`claude -p`) as an alternate backend, since I already have Claude Code on this machine and want the option of not paying for a separate API key. Abstract the backend behind a protocol so adding OpenAI or a local model later is one file.
   - A system prompt I can edit in settings, with a few presets. Interview mode, meeting mode, sales call mode, general assistant.
   - Keep a session memory of the current conversation so follow-up questions work.

5. Settings and persistence
   - Settings window with API key (stored in Keychain, never in plaintext), model choice, hotkeys, transcription engine choice, overlay opacity, and the system prompt presets.
   - Every setting must persist across launches. Do not make me reconfigure anything on relaunch.
   - Launch at login toggle.

## Hard constraints

- Native Swift and SwiftUI with AppKit where SwiftUI cannot do the job (the panel window, hotkeys, menu bar item). No Electron. No Tauri. No web view for the main UI.
- Target the macOS version currently on this Mac. Check it with `sw_vers` first. Apple Silicon only is fine.
- Build with Swift Package Manager or an Xcode project you generate with xcodegen or tuist. I want to be able to run `make build` and `make run` from the terminal without opening Xcode. Code signing with an ad hoc identity is fine for v1.
- All permissions (Screen Recording, Microphone, Accessibility for global hotkeys) must be requested at the right moment with a clear in-app explanation, and the app must handle the denied state gracefully instead of crashing or silently doing nothing.
- No telemetry, no network calls except to the model backend I configured.
- Keep dependencies minimal. Prefer system frameworks. whisper.cpp and a hotkey library are acceptable.

## How I want you to work (use Superpowers)

I have the Superpowers plugin installed. Follow its workflow strictly, in this order. Do not skip ahead to writing code.

1. Start with the brainstorming skill. Ask me the questions you actually need answered before designing. Things I expect you to probe on include transcription engine choice, whether the overlay should be one window or several, how "auto mode" should decide a question is directed at me, and how the `claude -p` backend should be structured. Challenge anything in this prompt that you think is a bad idea. Apply YAGNI hard and tell me what you are cutting from v1 and why. Write the design doc to docs/superpowers/specs/ and get my approval before moving on.

2. Then use writing-plans to turn the approved spec into a plan in docs/superpowers/plans/. Break it into small verifiable tasks. Order the plan so the riskiest technical unknowns come first. Specifically, the very first milestone should prove the three things that could kill this project. (a) A floating panel that is truly invisible to QuickTime screen recording and Zoom screen share. (b) ScreenCaptureKit system audio capture actually producing audio on this macOS version. (c) Local transcription running at acceptable latency. If any of those fail, stop and come back to me with options before building anything else.

3. Use using-git-worktrees so the work happens on an isolated branch, and use subagent-driven-development to execute the plan. If subagents are not available, fall back to executing-plans.

4. Use test-driven-development for everything that can be unit tested. Transcript buffering and speaker labeling, the question-detection heuristic for auto mode, the backend protocol and its streaming parser, settings persistence, hotkey parsing. For the parts that cannot be unit tested (window invisibility, audio capture, permissions) write a short manual test checklist in docs/superpowers/ and walk me through it at the end of each milestone.

5. When something breaks, use systematic-debugging. Find the root cause before changing code. Do not patch symptoms, especially around macOS permissions and ScreenCaptureKit, where the real cause is usually an entitlement, an Info.plist key, or a missing TCC grant.

6. After each milestone, use requesting-code-review to get a reviewer pass, then act on the findings with receiving-code-review. Then run verification-before-completion. I want you to actually build and launch the app and confirm the feature works before telling me it is done. Saying "this should work" is not done.

7. Finish with finishing-a-development-branch. Clean commits, a README with install and permission setup steps, and a Makefile.

## Milestones (suggested, adjust in the plan if you have a better order)

- M0. Repo scaffold, Makefile, menu bar app that launches, settings persistence, Keychain storage.
- M1. Risk spike. Invisible panel, system audio capture, local transcription. Prove all three.
- M2. Overlay UI, hotkeys, screenshot capture, ask-about-screen with streaming Claude answers.
- M3. Live listen mode with rolling transcript, speaker labels, and "what should I say".
- M4. Auto mode, system prompt presets, `claude -p` backend, launch at login, polish.

## Definition of done

- I can open Zoom, share my whole screen, press Cmd+Shift+Space, and the person on the other side cannot see the overlay.
- I can have someone ask me a question on a call, press Cmd+Shift+Enter, and get a usable answer in the overlay within a few seconds.
- I can press Cmd+Shift+S on a LeetCode problem and get a worked solution streamed into the overlay.
- Quitting and relaunching the app keeps every setting.
- `make build` and `make run` work from a clean clone after following the README.

Start with brainstorming now. Ask your questions.