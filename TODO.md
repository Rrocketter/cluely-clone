# TODO

- [ ] **QuickTime screen recordings can see the overlay.** Zoom, Google Meet, OBS, and screenshots all hide it (`sharingType = .none`), and so do ScreenCaptureKit and `screencapture -v` in our own tests, but a QuickTime "New Screen Recording" shows it (user report, 2026-10-19, macOS 26.2). Next steps: get a sample recording, find which capture path QuickTime uses, and decide whether to auto-hide during QuickTime recording or document it as a limitation.
