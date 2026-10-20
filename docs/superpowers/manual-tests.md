# Glass manual tests

## M0: Scaffold

- [ ] `make run` launches Glass; a half-filled circle icon appears in the menu bar.
- [ ] No Dock icon and no app window appear (LSUIElement).
- [ ] Clicking the icon shows a menu: "Glass 0.1.0" (greyed out), separator, "Quit Glass".
- [ ] "Quit Glass" (or Cmd-Q while the menu is open) quits the app; icon disappears.
- [ ] `make logs` shows "Glass 0.1.0 launched" on startup.

## M1: Overlay panel spike

Launch with `make run ARGS="--debug-show-panel"` (or Debug > Show test panel).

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

- [ ] (a) Without Screen Recording granted: log shows "screen recording not granted", status menu first item shows a message with an "Open System Settings…" item, no crash or alert.
  Result:
- [ ] (b) With permissions granted: `probe summary them` meanRMS/maxRMS > 0.01 while the video plays.
  Result:
- [ ] (c) `probe summary me` maxRMS rises while speaking; neither source is silent throughout.
  Result:
- [ ] (d) Mic denied: probe continues with system audio only and logs "microphone not granted".
  Result:
