# Implementation status

**Status:** P1 complete. P2 approved and in progress.

## Suggested phases (not yet committed as a schedule)
- [ ] P0 — Resolve blocking TBD decisions and finalise schemas.
- [x] P1 — macOS app shell, build/sign scripts and test harness.
- [ ] P2 — Library scanning, metadata and database. (In progress.)
- [ ] P3 — Audio decoding, local playback and gapless playback.
- [ ] P4 — Browse UI, file browser (UI-011–UI-018), Now Playing and macOS media controls.
- [ ] P5 — Full pass (SHA-256, R128/ReplayGain, groove data), sidecar logs and normalization.
- [ ] P6 — WiiM UPnP server/control point and device volume.
- [ ] P7 — Local recommendations.
- [ ] P8 — Metal vinyl rendering, including depth maps from groove data.
- [ ] P9 — Hardening, privacy/security and packaging.

Do not begin a phase merely because it appears here. Confirm scope and dependencies first.

## Task records

### P1 — App shell, build/sign scripts and test harness
- **Status:** complete (2026-12-23)
- **Requirements:** TECH-001 to TECH-004, TECH-006 to TECH-008, TECH-010, TECH-011. Started: TECH-009, UI-009, AUD-011.
- **Files:** `Package.swift`, `Sources/`, `Resources/Info.plist`, `Scripts/build.sh`, `Scripts/test.sh`, `Tests/MusicaUITests/`
- **Tests:** `Scripts/test.sh` passes (2 unit tests; bundle checks for both configurations).
- **Decisions:** D-033, D-034. No deviations.
- **Manual checks:** run `Scripts/build.sh debug`, then `open build/debug/Musica.app`.
  1. A window titled Musica opens with an empty state. Result (2026-12-23): pass.
  2. The green button enters native fullscreen, and Esc or the green button leaves it. Result (2026-12-23): pass.
  3. Closing the window leaves Musica running in the Dock; clicking its Dock icon reopens a window. Result (2026-12-23): pass.
  4. Cmd-Q quits. Result (2026-12-23): pass.
  5. The app icon shows in Finder and the Dock. Result (2026-12-23): pass.

## Task reporting template
For each task, record:
- Task ID
- Status: planned / in progress / blocked / complete
- Requirement IDs
- Files/modules affected
- Tests added and results
- Decisions or deviations
- Follow-up tasks
