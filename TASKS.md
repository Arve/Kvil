# Implementation status

**Status:** P1 complete. P3 complete, with two checks deferred. P2 implemented, with manual checks open. No later phase is approved yet.

## Suggested phases (not yet committed as a schedule)
- [ ] P0 — Resolve blocking TBD decisions and finalise schemas.
- [x] P1 — macOS app shell, build/sign scripts and test harness.
- [ ] P2 — Library scanning, metadata and database. (Implemented; manual checks pending, see below.)
- [x] P3 — Audio decoding, local playback and gapless playback. (Two checks deferred, see Checks for later.)
- [ ] P4 — Browse UI, file browser (UI-011–UI-018), Now Playing and macOS media controls.
- [ ] P5 — Full pass (SHA-256, R128/ReplayGain, groove data), sidecar logs and normalization.
- [ ] P6 — WiiM UPnP server/control point and device volume.
- [ ] P7 — Local recommendations.
- [ ] P8 — Metal vinyl rendering, including depth maps from groove data.
- [ ] P9 — Hardening, privacy/security and packaging.

Do not begin a phase merely because it appears here. Confirm scope and dependencies first.

## Checks for later
Assumed to work, but not verified on real hardware (TEST-002). Do them when the setup allows, and before P9 at the latest. Synthetic files and steps for all three are in `/Volumes/Music/Musica-tests` (`README.txt`), and need no extra hardware.
- [ ] **P3 check 1, gapless playback by ear (AUD-003):** no gap or click between tracks that run into each other. Deferred because waiting for a track to end takes too long without seeking. The "1 Gapless" test albums take 24 seconds each. Automated tests on synthetic tones pass.
- [ ] **P3 check 5, losing the output while playing (AUD-014):** playback stops, nothing comes from the speakers, and a notice shows. An aggregate device in Audio MIDI Setup can stand in for one that is unplugged. Automated tests with fake devices pass.
- [ ] **P2 check 5, ejecting an external drive (UI-018):** the folder shows as offline, and recovers when reconnected. A disk image can stand in for the drive.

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
  1. Add a real music folder. Progress shows, the window stays responsive, and the counts look right. Result (2026-12-23): pass, 3,401 tracks on an SMB share.
  2. Suggested albums make sense, and Yes and No remove a suggestion for good. Result (2026-12-23): not testable; this library produced no suggestions, and albums cannot be inspected before P4. Recheck in P4.
  3. Quit during a scan and reopen. The scan continues. Result (2026-12-23): pass, but see the open issue below.
  4. Copy an album into the folder in Finder. The counts update without a rescan. Result (2026-12-23): pass, but slow (minutes for 1.8 GB).
  5. Add a folder on an external drive, then eject the drive. The folder shows as offline, and recovers when reconnected. Result: not verified. The Folders section shows this; no album view is needed.
  6. Add a folder on a network share. It scans, and Rescan finds changes made from another computer. Result (2026-12-23): scanning a share passes; files copied in with Finder on this Mac are picked up; changes from another computer not testable in the user's setup.
- **Retest (2026-12-23):** the user retested with a moderate number of folders: OK.
- **Changes after the checks:** folders are listed eight at a time (3,401 files: 9.5 s, from about 40 s or more), batches are smaller, and an empty suggestions list says so.
- **Open issues:**
  - After quitting during a scan, macOS refused to reopen Musica for a while ("not running anymore"). Not reproduced: test copies quit in about 0.1 s. Cause unknown.
  - Reading tags over the user's SMB share runs at about 10 files per second, so 100,000 tracks would take about 3 hours. More parallel reads helped little.

### P3 — Local playback
- **Status:** complete (2026-12-23), with two manual checks deferred by the user
- **Requirements:** AUD-001 to AUD-009, AUD-014 to AUD-016, PLAY-001 to PLAY-006, QUE-001 to QUE-003, UI-020, section 6.1 (local output).
- **Partly:** LIB-013 (playback only). The album list, album view and playback bar are plain versions for P4 to replace or extend.
- **Files:** `Sources/MusicaPlayback/`, `Sources/MusicaUI/`, `Sources/MusicaApp/`, `Sources/MusicaLibrary/LibraryTypes.swift`, `Tests/`
- **Tests:** `Scripts/test.sh`. Playback tests render to memory; no audio device is used.
- **Decisions:** D-038 to D-040.
- **Manual checks:** quit Musica, run `Scripts/build.sh production`, then `open build/production/Musica.app`. Start with a low system volume. Report the output devices used.
  1. Play an album whose tracks run into each other. There is no gap or click between tracks. Result: deferred, see Checks for later.
  2. Double-click a track in the middle of an album. It starts there and the rest follows. Next and Previous work. Result (2026-12-23): pass.
  3. Queue a second album. It starts when the first ends. Result (2026-12-23): pass.
  4. Change the output while playing. Music continues on the new output, and each output keeps its own volume. The macOS volume does not move. Result (2026-12-23): pass.
  5. Unplug or disconnect the output while playing. Playback stops, nothing comes from the speakers, and a notice shows in the window. Result: deferred, see Checks for later.
  6. Turn on Match Sample Rate to Music and play files with different rates. Audio MIDI Setup shows the device following. Skip this if the output has only one rate. Result (2026-12-23): pass.
  7. Play while a rescan runs. There are no dropouts. Result (2026-12-23): pass.
  8. The View and Window menus have no tab commands. Result (2026-12-23): pass.
- **Open issues:** macOS logs "reentrant operation in its NSTableView delegate" once at launch when the album list is longer than the window. A minimal SwiftUI list does the same, and nothing visible breaks. macOS says it will become an assert, so check it again when P4 replaces the list.

## Task reporting template
For each task, record:
- Task ID
- Status: planned / in progress / blocked / complete
- Requirement IDs
- Files/modules affected
- Tests added and results
- Decisions or deviations
- Follow-up tasks
