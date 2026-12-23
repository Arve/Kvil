# Implementation status

**Status:** P1 complete. P2 implemented, awaiting manual checks. No later phase is approved yet.

## Suggested phases (not yet committed as a schedule)
- [ ] P0 — Resolve blocking TBD decisions and finalise schemas.
- [x] P1 — macOS app shell, build/sign scripts and test harness.
- [ ] P2 — Library scanning, metadata and database. (Implemented; manual checks pending, see below.)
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

### P2 — Library scanning, metadata and database
- **Status:** in progress (manual checks not verified)
- **Requirements:** LIB-001 to LIB-007, LIB-012, LIB-013, META-001 to META-006, META-011 to META-016, UI-014, UI-016 to UI-018, PERF-001 to PERF-003.
- **Partly:**
  - LIB-008: folder checks exist; browsing calls them from P4.
  - LIB-010, LIB-011: filters exist in the library; the controls come with browsing in P4.
  - UI-012, META-002: overrides and corrections are stored and applied; editing them comes in P4.
  - LIB-007: moves are logged; no notification.
- **Files:** `Sources/MusicaLibrary/`, `Sources/MusicaUI/`, `Tests/MusicaLibraryTests/`, `Tests/MusicaUITests/`, `Tests/Fixtures/Audio/`
- **Tests:** `Scripts/test.sh`. 100,000 synthetic database tracks are covered; an 8 TB library is not.
- **Decisions:** D-035 to D-037.
- **Manual checks:** run `Scripts/build.sh debug`, then `open build/debug/Musica.app`.
  1. Add a real music folder. Progress shows, the window stays responsive, and the counts look right. Result: not verified.
  2. Suggested albums make sense, and Yes and No remove a suggestion for good. Result: not verified.
  3. Quit during a scan and reopen. The scan continues. Result: not verified.
  4. Copy an album into the folder in Finder. The counts update without a rescan. Result: not verified.
  5. Add a folder on an external drive, then eject the drive. The folder shows as offline, and recovers when reconnected. Result: not verified.
  6. Add a folder on a network share. It scans, and Rescan finds changes made from another computer. Result: not verified.

## Task reporting template
For each task, record:
- Task ID
- Status: planned / in progress / blocked / complete
- Requirement IDs
- Files/modules affected
- Tests added and results
- Decisions or deviations
- Follow-up tasks
