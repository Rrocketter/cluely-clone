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
