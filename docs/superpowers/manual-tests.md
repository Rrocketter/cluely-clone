# Glass manual tests

## M0: Scaffold

- [ ] `make run` launches Glass; a half-filled circle icon appears in the menu bar.
- [ ] No Dock icon and no app window appear (LSUIElement).
- [ ] Clicking the icon shows a menu: "Glass 0.1.0" (greyed out), separator, "Quit Glass".
- [ ] "Quit Glass" (or Cmd-Q while the menu is open) quits the app; icon disappears.
- [ ] `make logs` shows "Glass 0.1.0 launched" on startup.

## M1: Overlay panel spike

Launch with `make run` (since Task 10 the overlay shows at launch; the spike's `--debug-show-panel` / Debug > Show test panel are gone).

- [ ] (a) QuickTime > New Screen Recording (full screen) with the panel visible: the recording does not show the panel.
  Result:
- [ ] (b) `screencapture -x /tmp/shot.png`: the panel is absent.
  Result:
- [ ] (c) Zoom/Meet share entire screen (check from a second device or the share preview): the panel is not visible.
  Result:
- [ ] (d) Click into TextEdit, then click the panel: TextEdit stays the active app (menu bar still says TextEdit).
  Result:
- [ ] (e) Fullscreen Safari + another Space: the panel stays visible.
  Result:

## M1: Audio capture spike (Task 5)

Launch with `make run ARGS="--debug-audio-probe"` (or Debug > Audio probe (10 s)). Play a YouTube video and talk for the 10 s. Watch `make logs`.

(The audio probe and its Debug menu were removed in Task 15; live listen covers the same ground, see M3.)

- [ ] (a) Without Screen Recording granted: log shows "screen recording not granted", status menu first item shows a message with an "Open System Settings…" item, no crash or alert.
  Result:
- [ ] (b) With permissions granted: `probe summary them` meanRMS/maxRMS > 0.01 while the video plays.
  Result:
- [ ] (c) `probe summary me` maxRMS rises while speaking; neither source is silent throughout.
  Result:
- [ ] (d) Mic denied: probe continues with system audio only and logs "microphone not granted".
  Result:

## M2: Overlay UI (Task 10)

Launch with `make run`. The overlay shows at launch, top-center of the main screen (or where you last left it). Menu: "Show/Hide Glass", "New session".

- [ ] (a) Compact bar ~520×56: grip, "Ask about your screen…" field, greyed-out mic toggle (disabled), grey status dot.
  Result:
- [ ] (b) Click into TextEdit, then click the overlay field and type: text goes into the field, and the menu bar still says TextEdit (Glass never activates).
  Result:
- [ ] (c) No API key: type a question + Return → panel expands with an "API key needed" card and an "Open Settings" button, dot orange; the typed question stays in the field.
  Result:
- [ ] (d) With an API key and Screen Recording granted: type "Write two-sum in Swift with a short explanation" + Return (sent with a screenshot) → the field clears, panel expands with animation (max 600 pt, then scrolls), dot blue while streaming then green; headings/bullets render; inline `code`/**bold** render.
  Result:
- [ ] (e) Content after the first `---` is hidden behind "More ▾"; clicking it reveals the detail ("Less ▴" collapses again). A new ask starts collapsed.
  Result:
- [ ] (f) Code block: monospaced, keywords/strings/comments/numbers coloured, language label; "Copy" puts the exact code on the clipboard (paste in TextEdit) and shows "Copied" briefly.
  Result:
- [ ] (g) Ask again while an answer is streaming → the old partial stays above the new answer, dimmed and collapsed to one line with an "interrupted" badge; its disclosure chevron expands/collapses the full partial. It disappears when the new answer finishes, and on "New session". ("auto" badge arrives with M3 auto mode.)
  Result:
- [ ] (h) Opacity: the panel is slightly translucent (settings default overlayOpacity 0.92; window alpha 0.92 in the window list). (Settings UI for it arrives in Task 13.)
  Result:
- [ ] (i) Drag the panel by its grip to a new spot, quit, `make run` again → it reopens at the same spot (clamped on-screen if that display is gone).
  Result:
- [ ] (j) Escape (with the field focused or the panel key) hides the overlay; menu "Show/Hide Glass" brings it back with the answer intact.
  Result:
- [ ] (k) "New session" clears the answer and collapses the panel to the bar. After 20 asks in one session a "Long session — start fresh?" hint with a "New session" button appears.
  Result:
- [ ] (l) Screen recording / `screencapture -x` still excludes the panel (sharingType .none unchanged).
  Result:

### Task 11: Global hotkeys

- [ ] (q) Focus TextEdit, press ⌘⇧Space: overlay appears, the menu bar still says TextEdit, and you can type into the overlay field immediately. Press ⌘⇧Space again: overlay hides and typing goes back to TextEdit. Menu "Show/Hide Glass" behaves the same.
  Result:
- [ ] (m) ⌃⌥←/→/↑/↓ move the panel by 40 pt steps (also from another focused app); position persists after relaunch.
  Result:
- [ ] (n) ⌘⇧←/→ in TextEdit still select text (not hijacked by Glass).
  Result:
- [ ] (o) ⌘⇧S shows the overlay (see Task 12 for the ask flow); ⌘⇧Return asks what to say (see Task 16). After ⌘⇧S (and ⌘⇧Return) while typing in TextEdit, typing still goes to TextEdit and the menu bar still says TextEdit.
  Result:
- [ ] (p) If another app owns a combo, launch shows a "Some shortcuts aren't available" card naming the action and shortcut. No Accessibility prompt appears for hotkeys.
  Result:

### Task 12: Screenshot ask-about-screen

- [ ] (r) With an API key set (after Task 13), open a LeetCode problem and press ⌘⇧S: a worked solution streams in within a few seconds. After ⌘⇧S, typing still goes to TextEdit (the overlay never takes focus). Typing a question in the overlay field first then ⌘⇧S (or Return in the field) sends it with the screenshot.
  Result:
- [ ] (s) `make run ARGS="--debug-save-shot"`, press ⌘⇧S, then inspect `/tmp/glass-shot.jpg`: the Glass overlay is absent; longest side <= 1568 px (log shows size and byte count).
  Result:
- [ ] (t) No API key in Keychain: ⌘⇧S shows the "API key needed" card; nothing is captured or sent.
  Result:
- [ ] (u) Screen Recording revoked for Glass: ⌘⇧S shows "Screen Recording needed" with an "Open System Settings" button that opens the Screen Recording pane.
  Result:
- [ ] (u2) A "Request failed" card (e.g. 401 invalid key, or offline) has an × button: it collapses the panel to the bar; the next ask still continues the same session (earlier turns are remembered).
  Result:

### Task 13: Settings window

- [ ] (v) Menu "Settings…" (or ⌘, with the menu open) opens a window titled "Glass Settings" with General / Hotkeys / Listen tabs; closing it returns Glass to menu-bar only (no Dock icon). Reopening reuses one window.
  Result:
- [ ] (v2) Focus TextEdit, open Settings, close it: TextEdit is active again (menu bar says TextEdit) and typing goes to TextEdit, not the overlay field. The overlay stays visible. ⌘Q while Settings is open does not quit Glass (use the status-bar menu's "Quit Glass").
  Result:
- [ ] (w) Change every setting (model, effort, opacity, hotkeys, transcript minutes, both toggles), quit, relaunch: all retained. Opacity slider changes the overlay live.
  Result:
- [ ] (x) Paste an API key (with trailing newline) and press Return: "Saved ✓", then "Key stored" + "Remove key" (the key is never shown). Asks (⌘⇧S) work. "Remove key" then ⌘⇧S shows "API key needed" with an "Open Settings" button that opens the window. A 401 "Invalid API key" failure card also offers "Open Settings".
  Result:
- [ ] (y) Hotkeys: click a row, press a new combo: toggle works immediately with the new combo and the old one no longer fires. Escape cancels. A plain key (or shift-only) shows an inline error. Reusing another action's combo shows "Already used by …" inline. A combo owned by another app shows an inline registration error. "Restore defaults" restores all. Rebinding to a combo owned by another app keeps the previous combo working and shows the inline error ("… Kept ⌘⇧…"). Start recording a row, then click another app: recording stops and the global hotkeys work again.
  Result:
- [ ] (z) Backend "Claude CLI" is disabled (coming soon); Launch at login is disabled; empty model field reverts to claude-sonnet-5-5 on commit.
  Result:
- [ ] (aa) Settings window is hidden from screen share / `screencapture -x`.
  Result:

## M3: Live listen (Task 15)

Start/stop listening with the mic button in the overlay bar or the menu item "Start Listening" / "Stop Listening". `make run ARGS="--debug-listen"` starts listening at launch and logs recognized text (public) under category `listen`; add `--debug-listen-stop-after 30` to stop automatically. Watch with `make logs` or `/usr/bin/log show --last 2m --info --predicate 'subsystem == "com.rrocketter.glass"'`. Use headphones on real calls: with speakers, the mic can pick up their voice and transcribe it as "me".

- [ ] (a) Play a YouTube interview clip and press the mic button: the overlay expands, the mic icon turns red, "them" lines appear on the left (gray) within about 1 s of each phrase; in-progress words are dimmed and firm up when final. Typing focus stays in the app you were in (when started from the menu).
  Result:
- [ ] (b) Speak: "me" lines appear on the right (blue). Only the last ~8 lines show; a long monologue shows its newest words with a leading "…".
  Result:
- [ ] (c) Memory: listen for 10 minutes with a clip playing. Activity Monitor shows Glass under 300 MB and roughly flat (not climbing minute over minute).
  Result:
- [ ] (d) Stop listening (mic button or menu): the macOS recording indicator (menu bar purple/orange dot and Control Center entry for Glass) disappears within a second or two. The transcript stays visible until "New session", which clears it.
  Result:
- [ ] (e) Microphone denied (System Settings › Privacy › Microphone, Glass off): start listening → "them" still transcribes, and a banner "Mic off — only their side is transcribed" with "Open System Settings" (opens the Microphone pane) shows while listening.
  Result:
- [ ] (f) Screen Recording revoked: start listening → "Screen Recording needed" card with "Open System Settings"; nothing starts (no recording indicator).
  Result:
- [ ] (g) First use on a Mac without the speech model (or a new English locale): a "Downloading speech model" card with a progress bar shows, and transcription starts when it finishes. (On this dev Mac the model was already present; registration took ~1 s and no card showed.)
  Result:
- [ ] (h) Zoom/Teams call: their voice transcribes as "them" and yours as "me"; the overlay (with transcript) is not visible in the screen share.
  Result:

### Task 16: What should I say

`make run ARGS="--debug-listen --debug-say-after 14"` starts listening and fires the say flow once after 14 s (no hotkey needed).

- [ ] (a) Play a clip where someone asks a question, press ⌘⇧Return (or the speech-bubble button in the bar): a usable bullet answer streams in within a few seconds. The overlay never takes focus.
  Result: via `--debug-say-after` with `say -v Samantha "So tell me, what's your experience with distributed systems?"`: transcript "them: So tell me, what's your experience with distributed systems?" captured (66 chars); full bullet answer in 3.6 s (empty resume, so it used [placeholders] and a closing note). Hotkey and button not pressed by hand.
- [ ] (b) Press it with nothing heard (fresh launch, no listening): card "Nothing heard yet" / "Start Listen first.".
  Result:
- [ ] (c) Settings: turn on "Include screenshot in What should I say", press ⌘⇧Return: still answers; with Screen Recording revoked it answers from the transcript alone.
  Result:

### Task 17: Auto mode

Turn on Settings › Listen › Auto mode, or the "Auto" chip in the overlay bar (the two stay in sync). The chip is blue when on. Auto answers are marked "auto" and the overlay never takes focus. `make run ARGS="--debug-listen"` starts listening at launch.

- [ ] (a) Auto on, listening, play `say -v Samantha "So, can you walk me through a project you're proud of?"`: one answer starts about 1.2 s after the speech ends (log: `auto: question detected`, then `say: ... auto: true`).
  Result: observed ~1.3 s after the final transcript line; the first trigger after launch then waited ~5.8 s before the `say:` line (first Keychain read of the session), a second question 50 s later started within 15 ms.
- [ ] (b) Play `say -v Samantha "That sounds great."`: nothing fires.
  Result: no auto log lines.
- [ ] (c) Ask the same question again within 20 s, or a different one: no second trigger until 20 s have passed since the last one; the same question is never repeated.
  Result: not run by hand (covered by unit tests).
- [ ] (d) Press the Auto chip with Settings open: the Settings toggle follows after reopening Settings; toggling in Settings moves the chip. Stopping listening or turning auto off stops the 0.25 s timer (logs `auto mode off`).
  Result:
- [ ] (e) While a ⌘⇧Return or screenshot answer is still streaming, a detected question does not replace it. With no API key or nothing heard, auto stays silent (no cards).
  Result:
