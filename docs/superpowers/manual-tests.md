# Glass manual tests

## M0: Scaffold

- [ ] `make run` launches Glass; a half-filled circle icon appears in the menu bar.
- [ ] No Dock icon and no app window appear (LSUIElement).
- [ ] Clicking the icon shows a menu: "Glass 0.1.0" (greyed out), separator, "Quit Glass".
- [ ] "Quit Glass" (or Cmd-Q while the menu is open) quits the app; icon disappears.
- [ ] `make logs` shows "Glass 0.1.0 launched" on startup.
