# Implementation status

**Status:** P1 to P6 complete (P6 on 2027-01-01). P8 complete (2026-12-25). The GitHub repository is set up (2026-12-27). Renamed to Kvil (2026-12-27). Album art (P13) and translation (P14) are complete (2026-12-27). Search is a view of its own, with operators and saved searches (2026-12-28). P7 is in progress: only the network in Home (step 7) and "Other versions" are left. One hardware check is left for later.

## Done: the groove test
**Status:** complete (2026-12-31). The framework is in `Tools/ABTest`, with 11 tests. It no longer blocks other tasks.

**Result:** no clear preference. All 20 tests were answered, blind.

| | 20 points | 40 points | No difference |
|---|---|---|---|
| Vinyl record | 2 | 5 | 3 |
| Synthwave landscape | 6 | 3 | 1 |
| Together | 8 | 8 | 4 |

Differences this small are common by chance. No pattern was found for quiet or loud, or for calm or hard music, but there are only one or two tracks of each kind. **So the rate stays at 20.** The test says nothing about uses other than these two pictures, such as beat detection.

**Afterwards, not blind (2026-12-31):** the user remembered one record where the version with 40 points looked unreal, and was jarring while it turned. In that track, about 135 beats a minute fall almost exactly three times on each turn at 45 rpm, so the hits line up as spokes. The likely reason that it is jarring is that they flicker as they pass through the light. The same record with 20, 30, 40, 50 and 60 points looked worse and worse to the user as the rate went up. The record with 20 was drawn as in Kvil, and the others with twice as many steps around the record.

**More comparisons, not blind (2026-12-31):**
- A higher rate is not worse for all music. Only that one track got worse with the rate. Two others, at 33⅓ rpm, had spokes with 20 points already. It depends on how well a steady beat fits the speed of the record.
- MP3 and AAC of high quality gave nearly the same groove data as lossless files (0.1 to 0.2 % apart), and no meaningful difference to the user.
- Records drawn from much more data, or directly from the audio, looked better to the user as still pictures, but did not seem real.
- Compared with a real record, the level mattered: the user preferred −16 LUFS, with 20 points (VIN-017, D-093).

- [ ] For the review of the vinyl record: an idea from the comparison: on the user's real record the smooth band inside the music is much wider than the 10 mm that Kvil draws (VIN-007).
- [ ] For the review of the vinyl record: suggested, not decided: the light on the record must not flicker while it turns, whatever the music is. Measured on that track: the brightness varies by 1.1 % with 20 points and 1.8 % with 40. Not tested: whether fewer points look better still.

**Question:** do the record and the synthwave landscape (the easter egg, VIN-016) look better with 40 groove points a second than with the 20 that Kvil stores today (VIN-011)?

**From the user**
- [x] 1. A test app for preferences, comparing two versions.
- [x] 2. 10 tracks, somewhat different from each other, that have plays in the user's database. The database is read, never changed.
- [x] 3. Two separate tests for each track, so 20 in all: which record looks more pleasing, and which synthwave landscape does.
- [x] 4. The tracks include quiet and loud ones, and ones with low and with high busyness and hardness, because these shape the valleys so much.
- [x] 5. The versions with 20 and 40 points are drawn side by side, at the same time. The use of the processor and graphics does not matter in this app.
- [x] 6. The user can move backwards and forwards in a track, and scratch in it, to listen and look again without making a selection.
- [x] 7. The user can go back to earlier tests.
- [x] 8. When the user ends the test, the result is saved in a format that an agent can read.
- [x] 15. A/B testing is a framework, from which custom test apps are built. The groove test is the first of them. (Added 2026-12-30, after the plan was approved.)

**How the framework is divided** (suggested, not yet confirmed by the user)
- **The framework** has what every test needs: the list of tests, random and hidden sides, the answers, going back, playing and scratching, one clock for both sides, and saving the result.
- **Each test app** has only its own part: the question, the material, and how to show version A and version B.
- The framework is a small package of its own in `Tools/ABTest/`, in git, and Kvil does not depend on it. It is kept to what the groove test needs, and grows when another test needs more. The logic for random sides, answers and saving gets tests.
- The test apps, their tracks and their results stay outside git, because they can hold names from the user's library.

**How it is built** (the plan that the user approved)
- [x] 9. The groove test is a separate app in `.build/groove-test/`, outside git, built on the framework (15), with its own copy of `KvilVinyl`. Kvil is not changed, and audio files are only read.
- [x] 10. Which side has 40 points is random for each test, and hidden until the end.
- [x] 11. The answers are Left, Right and No difference. Only these count as an answer. A test can be left open, and answers can be changed.
- [x] 12. The music plays. Both sides follow the same clock, also while the user drags, with the same light, camera, speed and other values. Only the groove data differs. A key jumps back a few seconds.
- [x] 13. Tracks: quiet and calm 2, quiet and hard 1, loud and calm 1, loud and hard 2, mixed 2 (one quiet, one loud), and 2 that change a lot along the way. If a kind is missing, the nearest is used, and the user is told.
- [x] 14. The result is JSON in the same folder, also when the test is stopped early: the answers, which side was which, and the values of each track.

**To remember**
- `VinylLayout.pointRate` is a constant (20). `VinylGrooves` has 64 columns for each turn, too few for 40 points at 33⅓ rpm (72 for each turn), so that version needs 128.
- `FlightLand` makes 2 to 28 rows a second and uses the highest peak in each, so calm music may show almost no difference.
- With 10 answers for each kind, 9 or 10 for one side is a clear preference. 6 or 7 can be chance.
- The result decides only whether 40 is worth it if all files are read again for another reason. Until then the rate stays at 20.

## Suggested phases (not yet committed as a schedule)
- [x] P0 — Resolve blocking TBD decisions and finalise schemas. Closed (2026-12-29), approved by the user: the decisions that are still open belong to later work.
- [x] P1 — macOS app shell, build/sign scripts and test harness.
- [x] P2 — Library scanning, metadata and database.
- [x] P3 — Audio decoding, local playback and gapless playback. (One hardware check left, see Checks for later.)
- [x] P4 — Browse UI, file browser (UI-011–UI-018), Now Playing and macOS media controls.
- [x] P5 — Full pass (SHA-256, R128/ReplayGain, groove data), sidecar logs and normalization.
- [x] P6 — WiiM UPnP server/control point and device volume. Complete (2027-01-01). Coming back after losing the network (WIIM-029) is listed under "Before the public alpha".
- [ ] P7 — Local recommendations (REC-001 to REC-016, D-079, D-081, TBD-021, `Specs/RECOMMENDATIONS.md`), star ratings (UI-044, UI-045), and tagging albums with language (META-026, D-080). Started 2026-12-27.
- [x] P8 — Metal vinyl rendering, including depth maps from groove data. (Reviewed again before the public alpha.)
- [ ] P9 — Hardening, privacy/security and packaging.
- [ ] P10 — Menu bar icon with what is playing. Discuss with the user first (TBD-018).
- [ ] P11 — Widget for the sidebar (Notification Center) and the desktop. Discuss with the user first (TBD-019).
- [ ] P12 — Lights that follow the album cover (LIGHT-001 to LIGHT-007): the Philips Hue Bridge first, then Home Assistant. Discuss what is still open with the user first (TBD-020).
  - **Only the user can do:** give access to the documentation of the Hue Bridge, which needs a login (the user has a Hue developer account), and set up Home Assistant before that part is tested. Tests with real lights are done by the user (TEST-001, TEST-002).
  - **To check in the documentation of Hue:** rooms, scenes, slow fades, how to read and restore the state of the lights, and how often changes may be sent.
- [x] P13 — Album art (META-023 to META-025, UI-021, UI-043, D-078): any image format in folders, and a search for missing album art that the user starts, for an album or for folders.
- [x] P14 — Translation of the interface, following the language in macOS, with a preference to override it (UI-040 to UI-042). In Bokmål and Nynorsk.
- [ ] P15 — Visualizers, chosen for an album, an artist or as the default. After the first public release (VIS-001 to VIS-004, `Specs/VISUALIZERS.md`). Decide what is open with the user first (TBD-026).

### P7 — Recommendations
- **Status:** in progress. The method for similarity is tested and chosen. The full pass analyses the sound, and album pages show similar albums.
- [x] **Step 1, test of similarity:** measure about 40 varied albums, and let the user answer about 100 questions of the form "Is A more like B or C?".
  - **First test (2026-12-27):** 40 albums, 64 usable answers. All signals agreed with the user in 72 %, loudness alone in 64 %. That is not a clear lead, so nothing is decided yet.
  - **Second test (2026-12-27):** 200 albums with four tracks from each. The user judged suggested rows for 20 albums, without knowing which came from loudness alone. All signals fit in 69 %, loudness alone in 41 % (p = 0.038).
- [x] **Step 2, decide** with the user, from the result, whether all files are analysed again. Decided (2026-12-27): yes.
- [x] **Step 2b, analysis of the sound** in the full pass (REC-002, D-079).
  - **Files:** `Sound.swift`, `AudioMeasurer.swift`, `Loudness.swift`, `LibraryStore.swift` (schema 12), `LibraryStatusView.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 356 pass (8 new). No existing test was changed.
  - **Checked:** the same values as in the test, for 24 tracks of the user's library.
  - **Performance:** a new track takes 1.2 seconds of processor time instead of 1.1, once. A track measured earlier takes 0.45, once. The pace of the pass, its memory, finding the next track and showing the status are as before.
- [x] **Step 3, star ratings**, and a heart for favorites (UI-044, UI-045). Complete (2026-12-27). Checked by the user, on the album page and from the context menu.
  - **Files:** `RatingStars.swift`, `AlbumView.swift`, `AlbumGrid.swift`, `ArtistViews.swift`, `Browser.swift`, `LibraryModel.swift`, `Library.swift`, `LibraryTypes.swift`, `LibraryStore.swift` (schema 9), and the translations.
  - **Tests:** `Scripts/test.sh`, 339 pass (5 new). No existing test was changed.
  - **Performance:** the same as before, measured one after the other.
- [x] **Step 4, similar albums** on the album page, with "Not similar" (REC-001 to REC-005, REC-008, REC-009, REC-013). Built (2026-12-27). Checked by the user (2026-12-29).
  - **Files:** `Similarity.swift`, `SimilarAlbumsView.swift`, `AlbumView.swift`, `AlbumGrid.swift`, `Library.swift`, `LibraryStore.swift`, `LibraryModel.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 364 pass (8 new). No existing test was changed.
  - **Checked:** the same first album as the tested method for 190 of 197 albums. The differences come from the steps for tempo.
  - **Performance:** comparing the whole library takes 0.05 seconds for 913 albums and 1.6 seconds for 8,000 albums with 104,000 tracks, in the background. Opening an album page takes about 10 ms more processor time, to draw the row. Nothing at rest.
- [x] **Step 5, test of Home:** cancelled by the user (2026-12-28), because one person's habits and culture would become the default for everyone. Home has no defaults for the time of day (D-088). Automatic tests with made-up listeners replace it, as a part of steps 6 and 7.
- [x] **Step 5b, record what Home learns from** (REC-015, D-088). Built (2026-12-28). Checked by the user (2026-12-29). Each time an album is listened to, the library keeps how far it came and how it ended. What Home shows, and what is started from it, is recorded in step 6.
  - **Files:** `Listen.swift` (new), `Player.swift`, `AppSession.swift`, `LibraryModel.swift`, `Library.swift`, `LibraryTypes.swift` and `LibraryStore.swift` (schema 16).
  - **Tests:** `Scripts/test.sh`, 458 pass (11 new). No existing test was changed.
  - **Performance:** one small write when a song or an album changes. Nothing on the screen is drawn again for it, and nothing happens at rest.
- [x] **Step 6, Home**, with the simple method and "Suggest less often" (REC-006, REC-007, REC-010 to REC-012, REC-015). The part of the network, `w`, is there from the start and is 0. Records which albums are shown, and which are started from Home. Leaves out artists that are never recommended (REC-014).
  - [x] **"Recently Added" can be opened** (UI-048), reported by the user (2026-12-27). Built (2026-12-28). Checked by the user (2026-12-29). **Files:** `HomeView.swift`, `Browser.swift`, `RootView.swift`. **Tests:** `Scripts/test.sh`, 463 pass (1 new). No existing test was changed.
  - [x] **The method** (REC-006, REC-007, REC-010, REC-015). Built (2026-12-28). Nothing is visible yet. **Files:** `Suggestions.swift` (new), `Similarity.swift`, `SuggestedOrder.swift`. **Tests:** `Scripts/test.sh`, 478 pass (15 new, with made-up listeners). No existing test was changed. **Performance:** about 0.02 seconds for a library of about 900 albums, and 0.22 seconds for 8,000 albums and 5,000 listens, in the background.
  - [x] **The row in Home,** with "Suggest less often", rest, and recording what is shown and started from it (REC-006, REC-011, REC-012, REC-015). Built (2026-12-29). Checked by the user (2026-12-29): the row, that it stays, "Suggest Less Often" and playing from it. That the row is new after an hour is approved provisionally: the user reports back if it does not change. **Files:** `HomeSuggestions.swift` (new), `HomeView.swift`, `AlbumGrid.swift`, `AppSession.swift`, `LibraryModel.swift`, `Suggestions.swift`, `LibraryStore.swift` (schema 17), and the translations. **Tests:** `Scripts/test.sh`, 600 pass (12 new). No existing test was changed. The new code was broken in ten places on purpose, and the tests found all of them. **Performance:** choosing a row takes about 0.02 seconds in the background, and 0.06 the first time. Opening Home takes about 9 ms more processor time, to draw one more row. Nothing noticeable at rest. **Checked** off-screen with a copy of the user's library.
- [ ] **Step 7, the network in Home** (REC-016). After step 6. Measure the time and power it takes to train. Its part grows gradually, when it predicts the listening better than the simple method.
- [x] **Tests that failed on a busy computer.** Complete (2026-12-28). Only test helpers changed, nothing in Kvil. The pretend speaker asked for audio before the audio engine had taken it in, the pretend WiiM was given too little time to answer, and one HTTP test was held up by another. Five faults put into Kvil on purpose, such as 2 ms of silence between tracks, are still caught.
- [x] **The artist as a whole, and genre** (REC-002, D-084). Asked for by the user, after artists with many albums were suggested too often. Built (2026-12-28), from a third test with the user. Checked by the user: the suggestions look much better.
  - **Files:** `Similarity.swift`, `GenreFamily.swift` (new), `LibraryStore.swift` and `Library.swift`.
  - **Tests:** `Scripts/test.sh`, 395 pass (5 new). No existing test was changed.
  - **Performance:** better than before. Comparing a library of 870 albums takes 0.036 seconds of processor time instead of 0.053. Finding the row for an album takes 0.04 ms instead of 3.2, when nothing has changed since the last one.
- [x] **Bug: the menu of a similar album was that of the first album in the row** (REC-005). Found by the user. Fixed (2026-12-28). A list opens one context menu for each of its rows, so "Not Similar" and all other commands acted on the first album. Each album now has its own (`OwnMenu.swift`). Checked by the user: the right album disappears and can be brought back, and a click still opens an album.
  - **Tests:** `Scripts/test.sh`, 390 pass (2 new). No existing test was changed. Also checked with a click on every album in a row, at two window sizes, and with the row scrolled.
  - **Performance:** opening an album page takes as long as before.
- [x] **Fill short rows of similar albums** up to six (REC-004). Asked for by the user. Built (2026-12-27). Checked by the user (2026-12-29).
  - **Tests:** `Scripts/test.sh`, 388 pass (2 new). No existing test was changed.
- [x] **Never recommend an artist** (REC-014, D-083). Asked for by the user. Complete (2026-12-27), before the test of Home. Checked by the user: an exempt artist is gone from a page where the artist would have come first.
  - **Files:** `ArtistIdentity.swift`, `Similarity.swift`, `Library.swift`, `LibraryStore.swift` (schema 14), `LibraryModel.swift`, `ArtistViews.swift`, `AlbumGrid.swift`, `SimilarAlbumsView.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 386 pass (3 new). No existing test was changed.
  - **Checked** on a copy of the user's library: with 69 artists exempt, none of their albums are left on 200 album pages, and the other suggestions are the same as before.
- [x] **Language tags** (META-026, META-027). Independent of the other steps. Complete (2026-12-27). Checked by the user, for an artist, an album and single tracks. Folders are only tested automatically. Afterwards changed, as decided by the user: the first language chosen for an album replaces the one from its artist or folder.
  - **Files:** `LanguageViews.swift`, `AlbumGrid.swift`, `ArtistViews.swift`, `FolderBrowserView.swift`, `RootView.swift`, `AppSession.swift`, `LibraryModel.swift`, `Library.swift`, `LibraryTypes.swift`, `LibraryStore.swift` (schema 11), and the translations.
  - **Tests:** `Scripts/test.sh`, 348 pass (9 new). No test from before this step was changed.
  - **Performance:** the same as before, measured one after the other.
  - The menu for folders shows no ticks, because the albums in them are looked up only when something is chosen. A choice there adds a language, and Clear removes them.
- [x] **Buttons for rows that overflow** (UI-046), in Home and for similar albums. Asked for by the user (2026-12-27). Checked by the user: they work.
  - **Files:** `AlbumShelf.swift`, `HomeView.swift`, `SimilarAlbumsView.swift`.
  - **Tests:** `Scripts/test.sh`, 367 pass (3 new). No existing test was changed.
  - **Performance:** opening Home takes the same as before (about 81 ms of processor time).
- [x] **MP3 files that could not be measured** (section 9.1). Found during the scan (2026-12-27): 89 files that play well could not be opened for measuring. Some have loose bytes between the tags and the music, others are an MP3 wrapped as WAV behind its tags. macOS recognises them by name, not by contents. They are now opened by type, or else by name, and are tried once more after the upgrade.
  - **Files:** `AudioMeasurer.swift`, `LibraryStore.swift` (schema 13).
  - **Tests:** `Scripts/test.sh`, 369 pass (2 new). No existing test was changed.
  - **Checked:** all 89 files can be measured, against none before. 35 ordinary files give identical values at the same speed. Two of the failed MP3 files still fail, rightly: one is silent and one is damaged. The user has confirmed that the tracks reported as silent or very short are just that.
- [ ] **Other versions** (later, a task of its own, discuss first): show other releases of an album on its page, where artist and album title match. Releases in separate folders are always separate albums (META-014), because the library is also the archive of the user's CDs. The same task leaves other releases out of the album's own row of similar albums, which the user has agreed to. Until then, only those with exactly the same title are left out, and a remaster with a note in its title is shown.
- **Future, not part of P7:** language as a part of similarity.

### P13 — Album art
- **Status:** complete (2026-12-27), checked by the user with the real services.
- **Requirements:** META-007, META-008, META-010, META-023 to META-025, SEC-001, SEC-003, UI-021, UI-043.
- **Files:** `AlbumArtSearch.swift`, `AlbumArtFinder.swift`, `CoverStore.swift`, `LibraryStore.swift` (schema 8), and the menus, settings and translations.
- **Tests:** `Scripts/test.sh`, 334 pass (25 new). No existing test was changed. The services are simulated, never contacted.
- **Performance:** same as before on every page. Under 1 % while searching. Checking a library on a network drive takes about a minute the first time.
- **The user's check so far (2026-12-27):** images are found and stored. The whole page moved up when the result was shown: the message took part in the page's size, and macOS asked for its height at almost no width. It is now an overlay, with a test that fails with the old layout. The shift itself could not be provoked. With the fix, the user saw everything stay in place.
- **Also fixed:** the check in `Scripts/test.sh` that the picture for turning the record is bundled could not fail since P14.
- **Decisions:** D-078.

### P14 — Translation
- **Status:** complete (2026-12-27). The user's check: the translations work.
- **Requirements:** UI-040, UI-041, UI-042.
- **Files:** `Translation.swift`, `MeasuredValue.swift`, `SettingsView.swift`, `Resources/*.lproj`, `Scripts/check-translations.py`, `Scripts/build.sh`, `Scripts/test.sh`, and the files that hold texts.
- **Tests:** `Scripts/test.sh`, 309 pass (6 new). No existing test was changed. 264 texts and 10 plurals are translated.
- **Checked:** Home, Music Folders, an album, Edit Info and Settings, with window captures in both languages.
- **Decisions:** D-077.

### Rename to Kvil
- **Status:** complete (2026-12-27). Checked by the user: it behaves as before, and the WiiM Home app shows the new name, with an empty library as expected until `server-browse` is built.
- **Requirements:** TECH-007, TECH-010.
- **Files:** everywhere the name was used. Modules are now `KvilUI`, `KvilLibrary` and so on.
- **Tests:** `Scripts/test.sh`, 303 pass. Only names were changed in tests, with approval.
- **Decisions:** D-075, D-076.
- **Afterwards:** Musica's old library, settings, cache and builds were deleted, with the user's approval.

### Only the user joins artists
- **Status:** complete (2026-12-25)
- **Requirements:** META-020, META-021.
- **Files:** `ArtistIdentity.swift`, `AlbumGrouper.swift`, `LibraryStore.swift` (database version 7).
- **Tests:** one added. Tests that expected different spellings to be joined were changed with the requirement, as decided by the user. "Merge with" is not built (TBD-015).
- **Decisions:** D-065.

### P6 part B, step 1 — Known networks
- **Status:** complete (2026-12-25). Checked by the user, also when joining another network and coming back.
- **Requirements:** WIIM-030.
- **Files:** `KnownNetworks.swift`, `WiiMFinder.swift`, `NetworkOutput.swift`, `WiiMSink.swift`, `Player.swift`, `SettingsView.swift`, `PlaybackBar.swift`.
- **Tests:** `Scripts/test.sh`, 258 pass (8 new). No existing test was changed.
- **Fixed after the user's check:** Kvil kept a paused WiiM for 23 seconds after the Mac joined another network, and the window froze when an album was played while the share was out of reach (each file was looked up on the main thread).
- **Also fixed:** a track that ended between two answers from the WiiM was not seen as ended, so a queued album sometimes did not follow (AUD-003). Found because an existing test failed on a busy Mac.
- **Decisions:** D-066, and D-067 for the next steps.

### P6 part B, step 2 — A WiiM finds the media server
- **Status:** complete (2026-12-25). Checked by the user: Kvil shows up in the WiiM Home app, and opens empty as expected.
- **Requirements:** WIIM-001 (in part), SRV-002, SRV-003.
- **Files:** `LibraryServer.swift`, `SharingPolicy.swift`, `ServerSearch.swift`, `ServerDescription.swift`, `IPv4.swift`, `HTTPServer.swift`, `SharingSettings.swift`, `SettingsView.swift` (now scrolls), `AppSession.swift`, `Package.swift` (`KvilUI` uses `KvilNetwork`).
- **Tests:** `Scripts/test.sh`, 273 pass. No test from before this step was changed.
- **Also fixed:** a crash when a device hung up just as a connection opened. The fault was in the code from P6 part A.
- **Then changed:** with only the WiiM let in, Kvil disappeared from the WiiM Home app, because the phone fetches the library itself. Kvil now asks once when a new device browses (`DeviceAccess.swift`, `Neighbours.swift`, `SharingPrompt.swift`). The log shows that the app browses as soon as it has found Kvil, so the question can come before the user opens Kvil there.
- **Not yet:** see "Done: P6 part B".
- **Decisions:** D-067, D-069 (replaces D-068).

Do not begin a phase merely because it appears here. Confirm scope and dependencies first.

## Human tasks: work that only the user can do
Added on 2026-12-26 at the user's request.
- [x] **H1 — Decide about the GitHub repository.** Decided by the user (2026-12-27):
  - The application will be renamed Kvil (nynorsk for rest). See "Rename to Kvil".
  - The repository is public.
  - The commits show GitHub's no-reply address. The private address is removed from the history.
  - `Mockups/` is private, ignored by git and removed from the history. The specification still names its files.
  - The licence is GPL version 3, without any right to the name (D-075).
  - Still open: whether bug reports move to GitHub Issues.
- [x] **H2 — Create the repository on GitHub.** Done (2026-12-27): https://github.com/Arve/Kvil
- [x] **H3 — Contact for MusicBrainz.** Decided by the user (2026-12-27): the address of the GitHub repository, for now. A private repository cannot be seen by MusicBrainz, so the first real search for album art waits until it is public. Done: https://github.com/Arve/Kvil is public.
- [x] **H4 — Approve the plan for album art** (P13). Approved by the user (2026-12-27), including the exception in SEC-001.
- [ ] **H5 — Search the trademark registers** for "Kvil" in class 9 (software): Patentstyret (Norway), EUIPO (EU) and USPTO (US).
- [x] **H6 — Read through both Norwegian translations.** Done (2026-12-27).
- [x] **H7 — Turn on private vulnerability reporting on GitHub.** Done (2026-12-30). `SECURITY.md` leads there.

## P8 — Vinyl
Complete (2026-12-25). `Scripts/test.sh`: 303 tests pass. Decisions: D-070 to D-074.
- [x] **`vinyl-record`** (VIN-001 to VIN-009, VIN-011 to VIN-015, UI-010, UI-039): complete (2026-12-25).
  - [x] `KvilVinyl`: layout, grooves, light, label and renderer, with still pictures of the user's albums.
  - [x] In the Full Window Player: turning, moving the light, a button and a setting for record or cover. The side changes with the track.
  - [x] Louder music takes about twice as much more room as before, measured on a photo of a real record (D-071).
  - [x] The user finds the look good for now. It is reviewed again before the public alpha.
  - [x] The user's observations: slightly narrower gaps, none where tracks run together, a narrower runout, the lead-in of a real record, and nearly black outside the light (D-072).
  - [x] High processor use while playing, reported by the user: the position is no longer drawn by SwiftUI (D-073, `PositionSlider.swift`, 6 new tests). Not specific to the WiiM. Confirmed on the real WiiM.
  - [x] Monochrome sliders (UI-039).
- [x] **`vinyl-sides`** (VIN-010, WIIM-013): complete (2026-12-25).
  - [x] The surface changes with the side, at the same angle and speed.
  - [x] A setting, off by default, to wait at the end of a side, and a button that turns the record (D-074). 9 new tests, none changed.
  - [x] The user's review: works as expected. The picture is a little fainter, and lies in `Resources/turn-record.svg` for a designer.
  - [x] The maximum volume of a WiiM is chosen from a menu (WIIM-013).

## Done: box sets that were shown as several albums
- [x] **More ways to recognise a set** (META-011, META-012, UI-012, section 5.2.1, D-096), 2026-12-31. Reported by the user, who approved the plan. Built. Checked by the user (2027-01-01): both sets are one album each. Merged at the user's request.
  - Compared on a copy of the data of a real library with about 12,000 tracks: only the two sets that should be joined changed. Grouping takes 0.23 s in an unoptimised build.
  - **Files:** `AlbumGrouper.swift`, `DiscMarker.swift`, `Library.swift`, `LibraryStore.swift`, `Translation.swift`, both translations.
  - **Tests:** `DiscSetTests.swift` (new). They fail for 13 deliberate mistakes in the rules. No existing test was changed.

## Done: northern lights, and the picture alone in full screen
- [x] **Aurora, a fourth picture, and full screen for all of them with the hidden keys** (VIN-013, VIN-016, VIN-017, VIS-005, KEY-008, D-095), 2026-12-31. The user's idea. Built. Changed after two trials: the view is just over the horizon, without a landscape. The user then tuned it with sliders while a playlist played, in a test app outside git built on `Tools/ABTest` (`TuneView`, new). The real stars over Kautokeino and the user's values are in, and constellations keep their shape. Merged at the user's request.
  - Measured on an M1: about 7 ms for a picture of 4 million pixels, on the graphics processor.
  - The user approved the result, including the movement and the rays that lean towards a point above the picture (2026-12-31).
  - **Files:** `AuroraSky.swift`, `AuroraShader.swift`, `AuroraRenderer.swift`, `NorthernStars.swift`, `StarData.swift`, `Scripts/pack-stars.py`, `Scenery.swift` (new), `SceneryView.swift` (was `FlightView.swift`), `FlightRenderer.swift`, `FlightShader.swift`, `FlightDisplay.swift`, `PlayerPicture.swift`, `NowPlayingView.swift`, `AppSession.swift`, `Browser.swift`, both translations.
  - **Tests:** `AuroraTests.swift` (new), and new ones in `FlightTests.swift` and `PlayingPageTests.swift`. The tests for the hidden keys and the order of the pictures were changed, because the user asked for other behaviour.
  - **Only the user can check:** full screen itself, because the tests have no window on the screen.

## Done: three pictures in the full window player
- [x] **Album art, vinyl and synthwave are equal choices, and synthwave follows the level of the album** (VIN-013, VIN-016, VIN-017, UI-010, VIS-001, D-094), 2026-12-31. Asked for by the user, who approved the plan. Built. After the first trial, loud albums are turned down only half as far in the landscape. The user finds it much better and good enough to keep, and may ask for another tuning later.
  - **Files:** `PlayerPicture.swift` (new), `AppSession.swift`, `NowPlayingView.swift`, `SettingsView.swift`, `FlightView.swift`, `RecordView.swift`, `FlightLand.swift`, both translations.
  - **Tests:** new ones in `PlayingPageTests.swift`, `SettingsPageTests.swift` and `FlightTests.swift`. The tests for the button, its tooltip, the hidden keys and the old switch in Settings were changed, with approval.

## Done: the record at −16 LUFS
- [x] **The record is drawn at −16 LUFS for the whole album** (VIN-017, D-093), 2026-12-31. The user's decision, who approved the plan, and the merge after a trial build.
  - **Files:** `VinylLayout.swift`, `VinylGrooves.swift`, `VinylRenderer.swift`, `Loudness.swift`, `LibraryModel.swift`, `RecordView.swift`, `Package.swift` (the page tests can see `KvilVinyl`).
  - **Tests:** 4 new in `VinylTests.swift`, 1 in `LoudnessTests.swift` and 1 in `PlayingPageTests.swift`. No existing test was changed.

## Done: less work after small changes
- [x] **Fewer checks after small changes** (PERF-004, LIB-002, LIB-008, NORM-037), 2026-12-30. Measured with an optimised build and 970 synthetic folders on this Mac, before and after:
  - Opening an album in a folder without changes: 64 ms, now 5 ms. Every opened album on a network drive is checked like this. The next search: 4 ms, now under 1 ms.
  - 50 changed folders: 0.9 s, now 0.5 s, with less than half the processor time.
  - Scanning and measuring everything: a quarter less processor time.
  - **How:** Kvil's own files cause no scans, a scan of one folder checks only that folder's loudness file, folders that change together are grouped together (at the end or every 10 seconds), and progress leaves the search index and the pages alone.
  - **Files:** `FolderMonitor.swift`, `Library.swift`, `Sidecar.swift`, `Loudness.swift`.
  - **Tests:** `ScanCostTests.swift` (new). No existing test was changed.

## Done: music folders are easier to add
- **Status:** complete (2026-12-30), checked by the user from all three places. Reported by the user, who could not find how to add folders: the button was only in the toolbar of the Overview. The user approved the plan.
- **Requirement:** LIB-001.
- **Now:** the + button is in the toolbar everywhere in Music Folders, the Overview has a button below the folders, and the File menu has Add Music Folders.
- **Files:** `AppSession.swift`, `RootView.swift`, `FolderBrowserView.swift`, `LibraryStatusView.swift` and `PlaybackBar.swift`.
- **Tests:** 2 new in `StatusPageTests`. No existing test was changed. The menu item itself and the panel are not tested automatically (`Tests/README.md`).

## Done: silent keys and an easter egg
- [x] **Keys without a function are silent in the full window player, and Esc closes it** (KEY-008), 2026-12-30. Reported by the user, who approved the plan. macOS played the alert sound for them.
- [x] **An easter egg in the full window player** (VIN-016), 2026-12-30. The user's idea, who approved the plan. See `Specs/VINYL.md`. It uses the groove data that is there, so nothing is analysed again.
  - Measured on an M1: 1 ms for each picture of 900 by 900 pixels, and 3 ms for 1800 by 1800, on the graphics processor. Nothing is made before it is found.
  - **Files:** `FlightLand.swift`, `FlightShip.swift`, `FlightShader.swift`, `FlightRenderer.swift`, `FlightDisplay.swift`, `FlightView.swift` (new), `KeyRouter.swift`, `AppSession.swift`, `Browser.swift`, `NowPlayingView.swift`.
  - **Tests:** `FlightTests.swift`, `PlayerKeyTests.swift` (new), and three in `PlayingPageTests.swift`. No existing test was changed.

- [x] **The speed and shape of the easter egg follow the music** (VIN-016), 2026-12-30. The user's idea, who approved the plan and asked for more speed. The mountains far away are no longer see-through, which the user reported. Nothing new is measured, and the database is the same. Changed the same day after the user's test: calm music flies much slower, and an unclear tempo no longer makes it fast.
  - **Files:** `SoundCharacter.swift` (new), `FlightLand.swift`, `FlightRenderer.swift`, `FlightShader.swift`, `FlightDisplay.swift`, `FlightView.swift`, `LibraryModel.swift`.
  - **Tests:** `SoundCharacterTests.swift` (new), and `FlightTests.swift`, which was changed with approval.

## Done: format, year and shortcuts
- [x] **Format and year while playing, and clearer shortcuts** (UI-008, UI-038, META-017, KEY-006, KEY-007), 2026-12-30. Reported by the user, who approved the plan.
  - The page from the playback bar shows genre, year and format like the page of the album. The full window player shows the year, and the format of the track that plays.
  - The View menu has one full screen item, Ctrl-Cmd-F. macOS 27 adds its own when the menu is opened for the first time, although Kvil asks it not to. It is hidden, and Globe-F goes on working.
  - The full window player is Cmd-Shift-F, no longer Cmd-Shift-N.
  - **Files:** `PlayingView.swift`, `NowPlayingView.swift`, `AlbumView.swift`, `PlaybackBar.swift`, `AppDelegate.swift`.
  - **Tests:** new ones in `PlayingPageTests.swift`, `PlaybackUITests.swift` and `WordingTests.swift`. What existing tests expect was not changed.
  - [x] Checked by the user (2026-12-30): the View menu has one item, and Ctrl-Cmd-F, Cmd-Shift-F and Globe-F work.
- [x] **The same album header in Now Playing** (UI-038), 2026-12-30. The row of buttons and the stars were missing there. Both pages now use `AlbumHeader.swift`. Queued albums keep a simpler header, because they cannot be changed from there.
  - **Tests:** one more in `PlayingPageTests.swift`. No existing test was changed.
  - [x] Checked by the user (2026-12-30).
- [x] **The More button as large as the other three** (UI-001), 2026-12-30. Asked for by the user. A test measures them.

## Done: P6 part B, the media server
Complete (2027-01-01). Each step is its own small branch, merged when the user has checked it.
- [x] **Stricter access** (SRV-002, SRV-003, D-069, D-091), 2026-12-30. No answers over a VPN or to requests meant for another address, and a WiiM is asked about like other devices. A question goes away after 2 minutes. Messages on the network that are not searches for Kvil cost no look at the Mac's networks (PERF-004).
  - [x] Checked by the user on the real devices (2026-12-30): the WiiM Home app finds Kvil and opens it after a question for the phone, and a restart brings up no new question. Playback to the WiiM works without one. The first time, Kvil had to be forgotten in the app and the app restarted before the question came.
- [x] **Steady servers** (SRV-002, WIIM-008), 2026-12-30. Each of Kvil's two servers takes at most 48 connections, 12 from one device. A server that the system ends is started again, and playback keeps its addresses.
  - **Files:** `HTTPServer.swift`, `MediaServer.swift`, `LibraryServer.swift`, `WiiMSink.swift`.
  - **Tests:** `ServerLimitTests.swift` and `WiiMServerLossTests.swift` (new), and two more in `LibraryServerTests.swift`. No existing test was changed.
  - [x] Checked by the user (2027-01-01): music goes on after a pause of at least 15 minutes on the WiiM.
  - Settings now says "Sharing is not working right now. Kvil keeps trying.", because Kvil tries again by itself. With the user's approval, the two tests that expected the old words were changed (2026-12-30).
- [x] **Step 3, `server-browse`** (WIIM-001, SRV-003, SRV-004), 2026-12-30. Artists, albums, genres, favorites and recently added, with covers. Original files, never converted. Follows the filters for lossy music and singles, does not count towards the play history, and is read-only. See `Specs/UPnP.md`.
  - **Access:** fetching a track or album art brings up the question for a new device too (D-069). Approved by the user.
  - **Files:** `ServedLibrary.swift` and `LibraryShelf.swift` (new), `ServerDescription.swift`, `LibraryServer.swift`, `MediaServer.swift` and `AppSession.swift`. The database is unchanged.
  - **Tests:** `LibraryShelfTests.swift` (new), and three more in `LibraryServerTests.swift`, whose helper can now hold a library. No existing test was changed.
  - **Performance:** with 8,000 albums, making the lists takes 0.05 seconds outside the main thread, and only when a device browses after a change. Nothing at rest.
  - [x] Checked by the user on the real devices (2026-12-30): the five lists, album art, the order of tracks, the question for the WiiM, jumping within a track, playback into the next track, and the filter for lossy music. The WiiM Home app asks for long lists in parts: Albums reached the last of 914, and the last of 467 with lossy music hidden.
- [x] **Step 4, `server-background`** (SRV-001, SRV-003, D-092), 2026-12-30. Sharing stops when the last window closes, with an option, off by default, to keep it running.
  - [x] The server can be paused. Nothing is answered then, and the choice for the network is kept. It starts again on the same port if possible, so that addresses a WiiM already has go on working.
  - [x] The main window and Settings both count as windows, also when minimized. Nothing is shared before the first one opens.
  - [x] "Keep sharing when all windows are closed" in Settings, shown while sharing is on.
  - [x] Without a window, a question from a new device makes the icon in the Dock bounce until the user comes to Kvil or the question goes away. It is shown when a window opens. With only Settings open, it is shown there.
  - [x] Checked by the user (2026-12-30): sharing stops with the last window and comes back with it, and music that Kvil itself plays to the WiiM goes on. The WiiM first plays what it has already fetched, and then tries the next tracks one after the other.
  - [x] A notification tells about a question that the user cannot see (D-092). In the user's test the icon in the Dock did not bounce, probably because Kvil was still in front. A small app signed like Kvil could show notifications, and kept the permission when it was built again.
  - [x] Checked by the user (2026-12-30): the permission, the notification, and the click that opens Kvil. Browsing and playback from the WiiM Home app also work after Kvil has been without a window for a long time.
  - **Not now:** buttons to allow or refuse a device in the notification itself. The user decided to leave it as it is (2026-12-30).
  - **Files:** `Notices.swift` (new), `HTTPServer.swift`, `LibraryServer.swift`, `SharingSettings.swift`, `SharingPrompt.swift`, `SettingsView.swift`, `AppSession.swift` and `KvilApp.swift`. `SharingPolicy`, `DeviceAccess` and `isPublic` are unchanged, and so is the database.
  - **Tests:** two more in `LibraryServerTests.swift` and five in `SettingsPageTests.swift`. No existing test was changed.
- [x] **A queued album without a gap on the WiiM** (WIIM part A). Closed without a change: the user accepts the gap as it is (2027-01-01), after listening to it, and reports a bug if it ever bothers them. The WiiM refuses to add to its playlist with error 501, and the format it accepts is not known (`Specs/UPnP.md`).

## Navigation
Two problems reported by the user (2026-12-28). Both are to be fixed before the test of Home (P7, step 5), because they affect testing.

### Task 1 — The sidebar goes back to the section
- **Status:** complete (2026-12-28). Checked by the user.
- **Requirement:** UI-047.
- **Steps:** Home is open. Open Artists, choose an artist and open an album. Click Artists in the sidebar.
- **Expected:** the Artists page is shown. **Was:** nothing happened.
- **Cause:** a list reports only changes of its choice, and Artists was already chosen.
- **Files:** `ChosenRowClick.swift` (new), `Browser.swift`, `RootView.swift`.
- **Tests:** `Scripts/test.sh`, 397 pass (2 new). No existing test was changed.
- **Checked:** with clicks in the real window, all seven sections go back to their own page.

### Task 2 — Search is a view of its own
- **Status:** all four steps are built (2026-12-28). All are checked by the user, except the pace of the varied order, which the user tests for some days.
- **Requirements:** SRCH-003, SRCH-005 to SRCH-021, D-085 to D-087, `Specs/SEARCH.md`. Documentation for users: `Documentation/User/Search.md`.
- **The problem it solves:** search for an album, open it, and click Home. The results stay on top of everything until the search is cleared with the cross in the field.
- [x] **Step 1, the Search view:** the sidebar, both fields, suggestions, history, and results with a new presentation (SRCH-005 to SRCH-010, SRCH-015). The test of Home can go ahead after this.
  - **Files:** `SearchView.swift`, `ToolbarSearch.swift` (new), `SearchHistory.swift` (new), `Browser.swift`, `RootView.swift`, `AppSession.swift`, `AlbumShelf.swift`, `AlbumGrid.swift`, `ArtistViews.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 408 pass (11 new). No existing test was changed.
  - **Checked:** typing, arrow keys, Return, going back and the sidebar, in the real window.
  - **Performance:** opening an album page takes as long as before (168 to 181 ms of processor time, against 165 to 184), and nothing is used at rest.
  - **Checked by the user** (2026-12-28): suggestions with the keyboard, going back, leaving Search, a fresh page, and removing recent searches.
- [x] **Step 2, operators** (SRCH-003, SRCH-011 to SRCH-013, SRCH-016 to SRCH-019), sorting and kinds included. The preference for regular expressions is gone.
  - **Files:** `SearchQuery.swift`, `SearchRun.swift`, `SearchMeasurements.swift` and `KindResults.swift` (new), `Search.swift`, `Library.swift`, `Database.swift`, `AudioMeasurer.swift`, `SearchView.swift`, `ToolbarSearch.swift`, `SearchHistory.swift`, `Browser.swift`, `RootView.swift`, `LibraryModel.swift`, `AppSession.swift`, `SettingsView.swift`, `Translation.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 426 pass (15 new). No existing test was changed.
  - **Checked:** ten searches and every kind of page, in a real window with a copy of the library.
  - **Performance:** a search with words takes as long as before (0.243 seconds with 100,000 tracks in a debug build, against 0.241; 12 runs of each). The first search for a measured value takes 0.4 seconds with 12,000 tracks, later ones 0.03.
- [x] **Step 3, saved searches** (SRCH-014, SRCH-020), as tiles at the top of Search and in the sidebar, with editing and deleting, and with `saved:` in other searches. Checked by the user (2026-12-28), who then asked for a line for each affected search in the question before deleting.
  - **Files:** `SavedSearch.swift` and `SavedSearches.swift` (new), `LibraryStore.swift` (schema 15), `Library.swift`, `Search.swift`, `SearchQuery.swift`, `SearchRun.swift`, `LibraryModel.swift`, `AppSession.swift`, `Browser.swift`, `RootView.swift`, `SearchView.swift`, `Translation.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 438 pass (12 new). No existing test was changed.
  - **Checked:** in a real window with a copy of the library, with clicks on Back after saving and deleting.
  - **Performance:** a search with words takes as long as before (0.230 seconds with 100,000 tracks in a debug build, against 0.233; 12 runs of each).
- [x] **Step 4, `sort:suggested`** (SRCH-021), with "Vary the order" in the window for saving. Checked by the user (2026-12-28). The user reports on the pace from Thursday 2026-12-31. It is `SuggestedOrder.period`.
  - **Files:** `SuggestedOrder.swift` (new), `SearchQuery.swift`, `SearchRun.swift`, `Search.swift`, `SavedSearch.swift`, `Library.swift`, `LibraryStore.swift`, `SavedSearches.swift`, `SearchView.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 447 pass (9 new). No existing test was changed.
  - **Checked:** four weeks of one search with a copy of the library, and the window for saving.
  - **Performance:** with 100,000 tracks, a search with words takes as long as before in an optimised build (17.5 ms, against 17.6; 6 rounds of 60 searches). The debug build is 3 % slower, without any change in what such a search does.
- [x] **Step 5, copying results** (SRCH-022), 2026-12-30. Checked by the user: copying a number of results, and Copy All with about 12,000 tracks, pasted into Numbers. Two decimals for measured values were asked for after that. The number of results is kept between searches. Decimals have a point (UI-042).
  - **Files:** `CopyResults.swift` (new), `KindResults.swift`, `SearchView.swift`, `PlaybackBar.swift`, `AppSession.swift`, `MeasuredValue.swift`, and the translations.
  - **Tests:** `ResultsTableTests.swift` (new), and two more in `SearchPageTests.swift`. No existing test was changed.
- [x] **Step 6, `peak:` and `sort:peak`** (SRCH-011, SRCH-018), 2026-12-30. The user has checked `sort:peak`. The ranges are only checked by automatic tests. True peak was measured already, so nothing is measured again and the database is unchanged.
  - **Files:** `SearchQuery.swift`, `SearchMeasurements.swift`, `SearchRun.swift`, `KindResults.swift`.
  - **Tests:** `PeakSearchTests.swift` (new). No existing test was changed.
- [ ] **Step 7, `>=` and `<=`** (SRCH-011). Asked for by the user and built (2026-12-30), waiting for the user's check. `=>` and `=<` mean the same.
  - **Files:** `SearchQuery.swift`. **Tests:** `OrEqualTests.swift` (new). No existing test was changed.
- **Later, with Home:** the suggestions in Home are kept apart from saved searches for now (D-087).
- Each step has its own branch. Remove what is finished from the note at the top of `Documentation/User/Search.md`.
- **Later, documentation:** the developer documents could move to `Documentation/Developer`. A way to build the documentation for users comes after remote CI is set up.

### Bug — The album in the playback bar was in the middle
- **Status:** fixed (2026-12-28), and the position slider is there before playback starts. Checked by the user (2026-12-29).
- **Requirements:** UI-037, PLAY-008.
- **Cause:** the line for the position made the text fill the bar. There is no line while playback is stopped, and since the queue is restored (D-082), the bar shows an album then.
- **Test:** `PlaybackBarTests.swift`. It fails without the fix.

### Later — When to go back to the default view
- **Status:** deferred. The user tests this in daily use first, and says when it is to be discussed. Do not build anything before that.
- **Problem:** a user opens an artist, follows similar albums through 8 to 10 pages, finds nothing, and leaves for lunch, sleep or another application. Kvil remembers the place, but the user has lost the context.
- **The user's idea:** it may make more sense to return to the default view of the section once more than one action has been taken in it.
- **Affects:** UI-047 (the chosen artist stays chosen) and perhaps UI-033 (Kvil opens where it was left).

## Bug — A WiiM that was slow to start was called lost
- **Status:** complete (2026-12-28). Requirement: WIIM-027. The user quit during a song, opened Kvil again and played at once, and it worked. The WiiM did not get stuck again, so the wait itself is only checked by automatic tests.
- **Reported by the user:** after Kvil was quit and opened again, Play gave "stopped responding", although nothing was wrong with the WiiM.
- **Cause:** the WiiM did not answer the command to play within 5 seconds, but answered other questions. Kvil sent everything once more and gave up after 10 seconds. It also mistook its own time limit for other faults.
- **Not known:** why the WiiM did not answer. It may have been waiting for a file from the Kvil that had been quit. The log now tells what it held.
- **Files:** `WiiMSink.swift`, `WiiMDevice.swift`, `HTTPClient.swift`.
- **Tests:** `Scripts/test.sh`, 462 pass (4 new). No existing test was changed. The new ones for a slow WiiM fail without the fix.

## Test coverage
- **Status:** complete (2026-12-29). Asked for by the user: full coverage for tests that need no interaction.
- **Now:** 93.2 % of lines are covered, from 67.0 %. 109 new tests. No existing test and nothing in Kvil itself was changed.
- **Proof:** Kvil was broken in 29 places on purpose, and the tests found all of them. Three tests first had to be made sharper. Kvil was restored afterwards.
- **Repeated:** `Scripts/test.sh` passed 3 times in a row, 587 tests. Every test was also run in a program of its own, so none depends on another.
- **Exceptions:** approved by the user (2026-12-29). They are in `Tests/README.md`, under "What the tests do not cover". If one of them turns out to hide a problem, a solution is found then.
- **Left:** some rare branches in `WiiMSink`, `Loudness`, `SearchRun` and the pages could still be tested.
- **Found:** a fault in Kvil, under "Bugs to fix later": the message about a folder that cannot be opened disappears. It is fixed.
- **Cost:** the page tests make `Scripts/test.sh` about 30 seconds longer.
- **Known:** test files are made in the temporary folder of macOS and not in the project, and one older integration test mounts a small disk image.
- **Files:** `Package.swift` (the target `KvilPageTests`), `Tests/KvilPageTests/`, `OddFilesTests.swift`, `SurroundAndSoundTests.swift`, `OddAnswersTests.swift`, `WordingTests.swift`, `VinylDisplayTests.swift`, and additions to `DecodePipelineTests.swift`, `WiiMTests.swift`, `FakeWiiM.swift` and `PositionSliderTests.swift`.

## Bug — Values that make no sense could crash Kvil
- **Status:** complete (2026-12-29). Found by a review of the code, not in use.
- **Requirements:** META-004
- **Port:** a device could send an address with a port above 65535. It is now refused like any other malformed address.
- **Genre:** a damaged genre number in an M4A file could stop a scan. It now counts as unknown.
- **Length:** a damaged file could claim to last forever. Lengths below zero, above 100 hours (chosen by the user) or not finite are now unknown. The pages and the vinyl record also pass over such lengths, in case the database or a device holds one.
- **Tests:** in `OddAnswersTests.swift`, `OddFilesTests.swift`, `WordingTests.swift` and `VinylTests.swift`. All of them failed before the change.

## Bugs to fix later
- [x] **The message about a folder that cannot be opened disappears.** Found by a test (2026-12-29). Fixed (2026-12-29), approved by the user. The user relies on the automatic test, because it is hard to provoke (2026-12-29).
  - **Seen:** when a folder that can be read and one that cannot were added together, the message "The folder … cannot be opened." was still there after the scan in 1 of 40 tries.
  - **Cause:** the scan cleared the last message when it got going, often after the new message was set.
  - **Now:** the last message is cleared when a scan is asked for, and folders that cannot be opened are told after all the chosen ones are handled.
  - **Files:** `Library.swift`, `LibraryModel.swift`. **Tests:** `Scripts/test.sh`, 588 pass (1 new, which failed 20 of 20 times without the fix).
- [x] **Back forgets the chosen artist or genre.** Reported by the user (2026-12-27). Fixed (2026-12-27).
  - **Cause:** a click on the back button makes macOS report that nothing is chosen in the list, and Kvil stored that. It then showed the first artist. The choice now stays until another is made.
  - **Files:** `Browser.swift`, `AlbumGrid.swift`. **Tests:** `Scripts/test.sh`, 370 pass (1 new). No existing test was changed.
  - **Checked:** off-screen with the real back button, in Artists and Genres. The choice was lost 8 of 8 times before, and kept 4 of 4 times after, with the same row highlighted and the list in the same position. Checked by the user: it works.
- [x] **Back forgets the selected folder** in Music Folders, for the same reason, and shows the overview instead. Fixed (2026-12-27).
  - Removing the last folder from the selection with a Cmd-click no longer works. The overview is chosen by clicking it.
  - **Files:** `Browser.swift`, `FolderBrowserView.swift`. **Tests:** `Scripts/test.sh`, 371 pass (1 new). No existing test was changed.
  - **Checked:** off-screen with the real back button. The folder was lost 2 of 2 times before, and kept 2 of 2 times after. Artists and Genres still keep theirs. Checked by the user: it works.
- [x] **The search for album art hides why it failed.** Reported by the user (2026-12-27). Fixed (2026-12-27). Checked by the user (2026-12-29). The message only says that the services could not be reached. The user wants to see the HTTP or network error, and to know whether Kvil must be approved by the services.
  - **Found:** MusicBrainz needs no approval, only a name and a contact address in each request, which Kvil sends. When it is too busy as a whole, it refuses requests from everyone with HTTP 503. On 2026-12-27 it refused 9 of 14 test requests, sent three seconds apart, for that reason. Kvil tried four times, so an album could fail by chance.
  - `AlbumArtFinder.run` dropped the error, and an answer that could not be read was also reported as a service that could not be reached.
  - **Now:** the result names the service and gives the HTTP status, or the error and its code from macOS. For MusicBrainz it also tells whether everyone is refused or only Kvil.
  - **Decided by the user (2026-12-27), replaced on 2026-12-29 by a queue that waits and tries again (META-030, see below):** HTTP 503 is a deliberate refusal and is never asked again. The first one ends the search, and the result says how many albums were not searched. 429 is treated the same way. Each service is asked at most once a second.
  - **Checked:** Kvil's own request is refused with the limit "global", like requests that do not name Kvil, so Kvil is not singled out.
  - **Files:** `AlbumArtSearch.swift`, `AlbumArtFinder.swift`, and the translations. **Tests:** `Scripts/test.sh`, 375 pass. The test "it waits between questions, and longer when asked to slow down" was changed with the user's approval, because it required asking again after a 503.
- [x] **Album art cannot be searched for from a single.** Reported by the user (2026-12-29). Fixed (2026-12-29). Checked by the user.
  - **Cause:** singles were left out on purpose, because a single often has the name of an album. The command was hidden, and nothing said why.
  - **Now** (META-024, META-025): the command is there for singles too, and a search of a folder includes them. Only a single at MusicBrainz matches, and only when no album has the same artist and title. Without an artist or an album tag the command is disabled, and says why.
  - **The user's check (2026-12-29):** the search runs for a single, and gives sensible answers. One that finds an image has not been seen yet, because no single in the library fits.
  - Changed afterwards, as agreed with the user: a single at MusicBrainz may have any number of tracks, and the list of albums without art follows a corrected title. One test from the same day was changed for the first.
  - **Decided by the user:** Kvil only uses MusicBrainz in ways that are documented there. Several albums in one search are not.
  - Reported by the user (2026-12-29): the message gave no reason when nothing was found. For one album it now does. One line in the test of stopping a search was changed for it. Checked by the user with the real services, for both reasons.
  - **Files:** `AlbumArtSearch.swift`, `AlbumArtFinder.swift`, `LibraryModel.swift`, `AlbumView.swift`, `AlbumGrid.swift`, and the translations. **Tests:** 3 new. The end of the test that singles are not looked up was changed, because it required the old behaviour.
- [x] **Save all album art in the music folders** (META-009, META-025, UI-022, D-089). Asked for by the user, who approved the plan (2026-12-29). Complete (2026-12-29). Checked by the user.
  - **Now:** one command for the whole library or for folders, with one question, and a log in Music Folders with what was not saved and what has no album art, and why.
  - A search now tells "no clear match" apart from "a match without an image". One line in the test of a search without an image was changed for it.
  - **Files:** `FolderArt.swift`, `AlbumArtSaver.swift` (new), `CoverStore.swift`, `LibraryStore.swift`, `AlbumArtSearch.swift`, `AlbumArtFinder.swift`, `LibraryModel.swift`, `AppSession.swift`, `LibraryStatusView.swift`, `FolderBrowserView.swift`, `RootView.swift`, and the translations. The database is unchanged.
  - **Tests:** 14 new, only in temporary folders.
  - **The user's check (2026-12-29):** saving works, for a folder and for the whole library, and the log makes sense. Two faults, fixed the same day. Checked again by the user: both are gone, and Kvil quits while the question is open.
    - The question counted albums that were saved already. It now counts what is left, and is not asked when nothing is.
    - The log did not seem to change until the page was opened again. This could not be reproduced. The old log stayed until every other album had been checked, which is a likely cause, so the result is now shown as soon as the saving is done.
    - Found on the way: Kvil could not be quit while the question was open, and nothing said why. Quitting now counts as Cancel, also for the question about searching online.
- [x] **Store all tags, and use IDs to find album art** (META-028, META-029, SEC-001, D-090). Asked for by the user, who approved the plan (2026-12-29). Built (2026-12-29). The user has seen no wrong album art after several full searches, and closed the task (2026-12-30). A wrong one is reported as a bug.
  - The search is a queue that waits when a service is busy, and survives a restart (META-030). Asked for by the user, who approved the plan (2026-12-29). Built (2026-12-29). Checked by the user (2026-12-30).
    - **Files:** `AlbumArtQueue.swift` (new), `AlbumArtFinder.swift`, `AlbumArtSearch.swift`, `AppSession.swift`, and the translations.
    - **Tests:** 6 new. With the user's approval, two tests that expected a refusal to end the search were changed, and one that needed a search to end now uses HTTP 500.
  - The search goes through all albums in rounds (META-030), suggested by the user, who approved the plan (2026-12-29). Built (2026-12-29). Checked by the user (2026-12-30).
    - **Files:** `AlbumArtSearch.swift`, `AlbumArtFinder.swift`.
    - **Tests:** 3 new, in `AlbumArtSearchTests` and `AlbumArtFinderTests`. No existing test was changed.
  - A CD that is in several albums at MusicBrainz was not used. Found after the user's first full search, where 9 of 22 albums without a clear match had been recognised by their CD. The artist and title now choose between them (META-029). Built (2026-12-29). Checked by the user (2026-12-30).
    - **Files:** `AlbumArtSearch.swift`, and `AlbumArtFinder.swift`, which reads the answer about the CD again after a restart.
    - **Tests:** 3 new, in `AlbumArtSearchTests` and `AlbumArtFinderTests`. No existing test was changed.
  - Later, if wanted: calculate the disc ID from the track positions in logs that do not have it, and search operators for the stored tags. iTunes keeps the track positions in the tag `iTunes_CDDB_1`. The disc ID calculated from it was right for 97 of 99 albums where it was known (2026-12-29).

- [x] **Controls that wrap, and missing tooltips** (UI-027, UI-049). Reported by the user (2026-12-29). Built (2026-12-29). Checked by the user (2026-12-29).
  - In a small window the volume went below the buttons. Now it is always one row.
  - Previous, Play, Next, the output menu, the position, the arrow of a folder, the button that turns the record and the choice between album art and list had no tooltip. The More button of a track showed the path of the file instead.
  - The two buttons at the top right of the full window player had tooltips, but macOS shows them only after 1.5 seconds without movement. In Kvil it is now 0.5 seconds, approved by the user.
  - **Files:** `PlaybackBar.swift`, `PositionSlider.swift`, `TurnButton.swift`, `KindResults.swift`, `AlbumView.swift`, `FolderBrowserView.swift`, `AppDelegate.swift`, and the translations.
  - **Tests:** 3 new, in `PlayingPageTests` and `AppShellTests`. No existing test was changed.

- [x] **Lengths in a search are written as people write them** (SRCH-011). Reported by the user, who approved the plan (2026-12-29). Built (2026-12-29). Checked by the user (2026-12-29).
  - `length:<45s`, `length:>4m30s`, `length:>4:30`, `length:3-5m`. A number alone is still in minutes. The results show `4:30`, not `4.5`.
  - **Files:** `SearchQuery.swift`, `SearchRun.swift`, `KindResults.swift`, `Documentation/User/Search.md`, `Specs/SEARCH.md`.
  - **Tests:** 3 new in `SearchOperatorTests`, and one line more in `KindResultsTests`. No existing test was changed.

- [x] **An empty place among genres in a search** (SRCH-019). Reported by the user, who approved the plan (2026-12-29). Fixed (2026-12-29). Checked by the user (2026-12-29).
  - **Cause:** genres that differ only in punctuation, such as "Hip Hop" and "Hip-Hop", were two results with the same ID. Only one of them was drawn, and both were sorted by the highest value of the two.
  - **Now:** only upper and lower case is ignored, as in Genres in the sidebar. What is remembered from earlier searches is unchanged.
  - **Files:** `Search.swift`. **Tests:** 2 new, in `SearchOperatorTests` and `SearchPageTests`, which fail without the fix. No existing test was changed.

- [x] **Search the web for album art** (META-031, SEC-001, SEC-003). Asked for by the user, who approved the plan (2026-12-29). Built (2026-12-29). Checked by the user (2026-12-29): both sites give the right results.
  - For the few albums that Kvil cannot match: a menu opens MusicBrainz or Discogs in the browser, and the user saves an image and chooses it.
  - **Files:** `WebArtSearch.swift` (new), `AlbumView.swift`, `AppSession.swift`, and the translations.
  - **Tests:** `WebArtSearchTests.swift` (new). The browser is never opened. No existing test was changed.

- [x] **Drop album art on an album** (UI-050). Asked for by the user (2026-12-29), also for pictures dragged directly from the browser, and with a question that compares the current and the new image. Built (2026-12-29). Checked by the user (2026-12-29): a picture dragged from Vivaldi and from Safari, a file from the desktop, and both answers for an album without album art. Replacing album art is only tested automatically.
  - **Files:** `ArtDrop.swift` (new), `AlbumView.swift`, `RootView.swift`, `LibraryModel.swift`, `CoverStore.swift`, and the translations.
  - **Tests:** `ArtDropTests.swift` (new). No existing test was changed.

- [x] **The tempo is sometimes three quarters of what it is** (REC-002, SRCH-011, VIN-016, issue #1). Complete (2027-01-02). The user has tapped tracks and seen that the synthwave landscape moves at the right pace.
  - **Cause:** the search for the tempo also asked whether the music repeats after half a beat. Triplets have nothing there, so three quarters of the tempo looked better than the tempo itself.
  - **Now:** it asks after one, two and four beats, and accepts two or three parts in a beat. Tempos that are easily confused are compared without the preference for common ones. See `Specs/RECOMMENDATIONS.md`.
  - **Checked** on 22 tracks named in the issue or versions of them, which were only read: the copies that differed now agree. Of 201 random tracks with a clear beat, 182 keep their tempo, 13 are doubled or halved, and 6 change in other ways.
  - **The user's check so far (2027-01-01):** tapped about ten tracks, among them three slow songs in triplets that were wrong before. All agree except one, which is now a third of its tempo and was right before.
  - **One more rule,** built (2027-01-01): a tempo gives way to the one half as fast again, if the music hardly repeats after one of its beats. It puts that track right, and the other known ones stay right.
  - **Slow but busy music,** built (2027-01-01): a tempo below 88 becomes the double or the triple from 4 hits a second, at most 200. The user prefers too fast to too slow. 24 recordings that the user has tapped, or versions of them, were measured with the final code, which only read the files. All agree with the user's taps or with published tempos that the user prefers, except one between 88 and 100, which is half of what the user tapped. That range is left alone on purpose.
  - **The whole library, analysed again (2027-01-02):** of 11,902 tracks, 7,720 keep their tempo, 1,648 are doubled, 336 change in other ways and 2,198 have no clear beat.
  - **Known misses:** of six more tracks that the user could judge, by tapping or from published tempos, four are right. One that was right before is now two thirds of its tempo, and one that was half of its tempo is now two thirds of it. The right tempo is offered in Edit Info for both. To be looked at again before the public alpha.
  - Every track is analysed again, once (`Sound.version` 3). The record does not use the tempo, but the synthwave landscape does.
  - **Files:** `Sound.swift`. **Tests:** five new in `SoundTests.swift`. The ones for triplets, dotted rhythms, the long pattern and busy music fail without the changes. No existing test was changed.

- [x] **Scan everything again** (LIB-014). Asked for by the user, who approved the plan (2027-01-01). Complete (2027-01-02).
  - **Checked:** the user ran it on the whole library. All 11,998 tracks that can be measured have new values, the loudness is the same as before, and the 15 files that failed are the same as before.
  - **Now:** the overview of the library has **Scan Everything Again…**, which asks first. The database has the same format as before.
  - **Files:** `Library.swift`, `Loudness.swift`, `LibraryModel.swift`, `LibraryStatusView.swift` and the translations. **Tests:** new ones in `SoundTests.swift`, `LibraryTextTests.swift` and `StatusPageTests.swift`. No existing test was changed.

- [x] **Choose the tempo of a track** (META-032, D-098). Asked for by the user, who approved the plan (2027-01-01). Built (2027-01-01) on the same branch, so that the library is analysed only once more. Complete (2027-01-02). The user has checked typing a tempo, Use Measured and the effect on the landscape. That half and double are always in the menu is only checked by automatic tests.
  - **Now:** Edit Info has a tempo for one track at a time, with the likely ones in a menu, and a field for another number.
  - **Also fixed:** searches and similar albums did not notice when a track was analysed again, and kept the old values until Kvil was restarted or something else changed.
  - **Files:** `TrackTempo.swift` (new), `Sound.swift`, `LibraryStore.swift` (schema 19), `Loudness.swift`, `Library.swift`, `SearchMeasurements.swift`, `Similarity.swift`, `SoundCharacter.swift`, `InfoEditor.swift`, `InfoEditorView.swift`, `LibraryModel.swift`, `AppSession.swift`, `SceneryView.swift`, and the translations.
  - **Tests:** new ones in `SoundTests.swift`, `OrganisingUITests.swift` and `OrganisingPageTests.swift`. With the user's approval, the setup of the existing test for META-028 also removes the two new tables. What it checks is the same.

## The queue after a restart
Asked for by the user (2026-12-27), D-082. Two small branches.
- [x] **Step 1, restore the queue** (QUE-003, UI-033). Complete (2026-12-27). Checked by the user: after quitting and after a forced quit, on this Mac and on the WiiM.
  - After a crash, the WiiM goes on until it has played what it had already received, as expected.
  - **Files:** `SavedQueue.swift`, `AppSession.swift`, `PlaybackQueue.swift`, `Player.swift`, `LibraryModel.swift`, `Library.swift`, `LibraryStore.swift`.
  - **Tests:** `Scripts/test.sh`, 380 pass (5 new). No existing test was changed.
- [x] **Step 2, albums that are gone leave the queue,** with a notice in the sidebar and in the overview of Music Folders (QUE-003). Complete (2026-12-27). The user has checked that albums stay when the share is offline. Files that are gone are only tested automatically, with synthetic files.
  - Offline folders and the filters do not count as gone. The playing album is not cut off. If it is gone too, the others also wait until it stops.
  - If a queued album disappears during playback, there can be a short pause, because the output gets a new list.
  - **Files:** `QueueNotice.swift`, `AppSession.swift`, `PlaybackQueue.swift`, `Player.swift`, `LibraryModel.swift`, `LibraryStatusView.swift`, `AlbumArtFinder.swift`, `FolderBrowserView.swift`, `RootView.swift`, and the translations.
  - **Tests:** `Scripts/test.sh`, 383 pass (3 new). No existing test from before these steps was changed.

## Before the public alpha
This is the first public release. The order is a suggestion (2026-12-30), after what matters most to ordinary users, and the user has not confirmed it. Nothing here blocks another task today. If that changes, the other task is marked as blocked (`AGENTS.md`).
1. [ ] **Security review** of the whole app: everything that Kvil reads from files, devices and websites, and everything that it offers on the network. Asked for by the user (2026-12-30). No release while a finding is open (`AGENTS.md`).
2. [ ] **Accessibility review.** Tooltips and names for VoiceOver on controls that are only symbols are done (UI-049).
3. [ ] **Come back after losing the network** (WIIM-029, TBD-016). Today Kvil stops, and the user has to choose the WiiM and press Play again. This matters most if Kvil comes to iPhone or iPad, where people walk out of range and back. What to do when the network is back is decided in D-064. Needs the user's test on the real device.
4. [ ] **Simple mixtapes** (QUE-004, MIX-001, MIX-002, NORM-031, NORM-033): made by hand, with "Add to Mixtape". Most people expect some kind of playlist in a music player. Needs a design first (TBD-027).
5. [ ] **Albums with several artists** (TBD-017). Needs a design first.
6. [ ] **Joining and separating artists by hand** (TBD-015), with "Merge with" where there are close candidates. Needs a design first, then an extension of the interface. The database has to support it from the start, with tests, so that nothing needs rewriting.
7. [ ] **`limit:` in searches** (SRCH-023). Small, and mixes build on it later. Decide the details first (TBD-027).
8. [ ] **Review of the vinyl record**, with the user: how it looks (suggested earlier, not built: a calmer surface), and exactly how dragging the light works.
9. [ ] **"Tune my recommendations"**: a feature that lets users make recommendations specific to their own collection. The method has only been tested with one listener and one collection. A starting point is the third test in `Specs/RECOMMENDATIONS.md`: Kvil shows artists from the user's own library, the user says what fits, and Kvil adapts. Everything stays on the Mac. Needs a design with the user first. Let a few people with other collections try it.
10. [ ] **Look at the tempo again** (REC-002, SRCH-011, META-032, MIX-003). Asked for by the user (2027-01-02), who wants to search by tempo when making mixtapes and may accept another full scan then. Start with the known misses under "Bugs to fix later".
    - **Idea, not decided:** without a new scan, a search for mixtapes could also show tracks where one of the other likely tempos fits, kept apart from the certain ones. Half and double are stored for every track, so they would have to be a choice of their own.

## After the first public release
The order is a suggestion, as above. P10 to P12 are not placed yet.
1. [ ] **Syncing to a portable music player** (SYNC-001 to SYNC-003). Without it, the music stays at home. Needs a design first (TBD-028).
2. [ ] **Mixes for activities, and energy** (MIX-003 to MIX-005). Ready to use, because most people will not write searches. Depends on `limit:`. Whether energy can be measured well needs a listening test with the user (TBD-027).
3. [ ] **Visualizers** (P15, VIS-001 to VIS-004). Nice to look at, but nobody misses them in order to listen (TBD-026).
4. [ ] **Syncing to a phone app** (SYNC-001). Useful to many, but it means a second app. A decision of its own (TBD-028).

## Later, without a phase
In the specification, or mentioned by the user, but not planned. Discuss with the user first.
- [ ] **Collections of albums** (TBD-029). Asked for by the user (2026-12-31). Albums that belong together but stay separate, such as a numbered series or an anthology, in an order that the user can change. Titles and years do not give the right order: Roman numerals are sorted wrongly, reissues have later years, and some albums in a series have no number. Needs a design with the user first, and a new table in the database.
- [ ] **An application lock** (SEC-004). Optional.
- [ ] **Encryption of the database** (SEC-005, SEC-006, TBD-009). Optional, and off by default. The method is open.
- [ ] **Automatic tests on GitHub** (remote CI), and building the files for a release. A way to build the documentation for users comes after it. Deferred by the user (2026-12-30), who will bring it up again.
- [ ] **Performance, from a review of the source code** (2026-12-30). Deferred by the user, who will bring it up again. Only read, not measured:
  - Up to six whole audio files can be in memory while Kvil measures (`AudioMeasurer`).
  - The album art is prepared one at a time the first time it is shown (`CoverStore`).
  - The search for album art saves its whole queue at every step, on the main thread (`AlbumArtFinder`).
  - Kvil opens a new encrypted connection to the WiiM about every second (`WiiMSink`). Needs the user's test on the real device.
  - Measured and left as they are, because they cost little: the album gains of the whole library are calculated after each batch (12 ms), tracks are counted for each measured file (2.3 ms), and the page of an album reads the whole track table (1.8 ms).
- [ ] **Mostly instrumental or vocal** (no requirement yet). Filed by the user (2027-01-01). An experiment comes first, outside the app, and nothing is built or specified before the user has seen the result.
  - **Use:** choosing music before it starts, in searches and in mixes such as a quiet afternoon (MIX-004). Nothing is shown during playback.
  - **Experiment:** about 50 tracks where the user knows the answer, including choirs, wordless singing, vocoders and sampled speech. Files are only read. The sound classifier that is built into macOS listens to a few short excerpts of each track, so a full scan should not be needed. Measure how often it is right and how long it takes.
  - **Decide afterwards:** whether it is right often enough to be useful, and whether a new dependency on Apple is acceptable (TBD-023, `PORTING.md`).

## Checks for later
Needs a real audio output, so it cannot be automated (TEST-001). Do it before P9 at the latest.
- [ ] **P3 check 5, losing the output while playing (AUD-014):** playback stops, nothing comes from the speakers, and a notice shows. Steps are in `/Volumes/Music/Musica-tests/README.txt`, using an aggregate device in Audio MIDI Setup. Kvil's own reaction is automated; what is not verified is how Core Audio reports the loss.

## Task records

### P1 — App shell, build/sign scripts and test harness
- **Status:** complete (2026-12-23)
- **Requirements:** TECH-001 to TECH-004, TECH-006 to TECH-008, TECH-010, TECH-011. Started: TECH-009, UI-009, AUD-011.
- **Files:** `Package.swift`, `Sources/`, `Resources/Info.plist`, `Scripts/build.sh`, `Scripts/test.sh`, `Tests/KvilUITests/`
- **Tests:** `Scripts/test.sh` passes (2 unit tests; bundle checks for both configurations).
- **Decisions:** D-033, D-034. No deviations.
- **Manual checks:** run `Scripts/build.sh debug`, then `open build/debug/Kvil-debug.app`.
  1. A window titled Kvil opens with an empty state. Result (2026-12-23): pass.
  2. The green button enters native fullscreen, and Esc or the green button leaves it. Result (2026-12-23): pass.
  3. Closing the window leaves Kvil running in the Dock; clicking its Dock icon reopens a window. Result (2026-12-23): pass.
  4. Cmd-Q quits. Result (2026-12-23): pass.
  5. The app icon shows in Finder and the Dock. Result (2026-12-23): pass.

### P2 — Library scanning, metadata and database
- **Status:** complete (2026-12-23)
- **Requirements:** LIB-001 to LIB-007, LIB-012, LIB-013, META-001 to META-006, META-011 to META-016, UI-014, UI-016 to UI-018, PERF-001 to PERF-003.
- **Partly:**
  - LIB-008: folder checks exist; browsing calls them from P4.
  - LIB-010, LIB-011: filters exist in the library; the controls come with browsing in P4.
  - UI-012, META-002: overrides and corrections are stored and applied; editing them comes in P4.
  - LIB-007: moves are logged; no notification.
- **Files:** `Sources/KvilLibrary/`, `Sources/KvilUI/`, `Tests/KvilLibraryTests/`, `Tests/KvilUITests/`, `Tests/Fixtures/Audio/`
- **Tests:** `Scripts/test.sh`. 100,000 synthetic database tracks are covered; an 8 TB library is not.
- **Decisions:** D-035 to D-037.
- **Manual checks:** run `Scripts/build.sh debug`, then `open build/debug/Kvil-debug.app`.
  1. Add a real music folder. Progress shows, the window stays responsive, and the counts look right. Result (2026-12-23): pass, 3,401 tracks on an SMB share.
  2. Suggested albums make sense, and Yes and No remove a suggestion for good. Result (2026-12-23): not testable; this library produced no suggestions, and albums cannot be inspected before P4. Automated since with synthetic folders (`LibraryJourneyTests`): pass.
  3. Quit during a scan and reopen. The scan continues. Result (2026-12-23): pass, but see the open issue below.
  4. Copy an album into the folder in Finder. The counts update without a rescan. Result (2026-12-23): pass, but slow (minutes for 1.8 GB).
  5. Add a folder on an external drive, then eject the drive. The folder shows as offline, and recovers when reconnected. Automated with a real disk image (`LibraryJourneyTests`): pass.
  6. Add a folder on a network share. It scans, and Rescan finds changes made from another computer. Result (2026-12-23): scanning a share passes; files copied in with Finder on this Mac are picked up; changes from another computer not testable in the user's setup.
- **Retest (2026-12-23):** the user retested with a moderate number of folders: OK.
- **Changes after the checks:** folders are listed eight at a time (3,401 files: 9.5 s, from about 40 s or more), batches are smaller, and an empty suggestions list says so.
- **Open issues:**
  - After quitting during a scan, macOS refused to reopen Kvil for a while ("not running anymore"). Not reproduced: test copies quit in about 0.1 s. Cause unknown.
  - Reading tags over the user's SMB share runs at about 10 files per second, so 100,000 tracks would take about 3 hours. More parallel reads helped little.

### P3 — Local playback
- **Status:** complete (2026-12-23), with one hardware check left for later
- **Requirements:** AUD-001 to AUD-009, AUD-014 to AUD-016, PLAY-001 to PLAY-006, QUE-001 to QUE-003, UI-020, section 6.1 (local output).
- **Partly:** LIB-013 (playback only). The album list, album view and playback bar are plain versions for P4 to replace or extend.
- **Files:** `Sources/KvilPlayback/`, `Sources/KvilUI/`, `Sources/KvilApp/`, `Sources/KvilLibrary/LibraryTypes.swift`, `Tests/`
- **Tests:** `Scripts/test.sh`. Playback tests render to memory; no audio device is used.
- **Decisions:** D-038 to D-040.
- **Manual checks:** quit Kvil, run `Scripts/build.sh production`, then `open build/production/Kvil.app`. Start with a low system volume. Report the output devices used.
  1. Play an album whose tracks run into each other. There is no gap or click between tracks. Automated in six formats through Apple's audio engine into memory (`ListeningTests`): pass. Not judged by ear.
  2. Double-click a track in the middle of an album. It starts there and the rest follows. Next and Previous work. Result (2026-12-23): pass.
  3. Queue a second album. It starts when the first ends. Result (2026-12-23): pass.
  4. Change the output while playing. Music continues on the new output, and each output keeps its own volume. The macOS volume does not move. Result (2026-12-23): pass.
  5. Unplug or disconnect the output while playing. Playback stops, nothing comes from the speakers, and a notice shows in the window. Result: deferred, see Checks for later.
  6. Turn on Match Sample Rate to Music and play files with different rates. Audio MIDI Setup shows the device following. Skip this if the output has only one rate. Result (2026-12-23): pass.
  7. Play while a rescan runs. There are no dropouts. Result (2026-12-23): pass.
  8. The View and Window menus have no tab commands. Result (2026-12-23): pass.
- **Resolved in P4:** macOS logged a "reentrant operation" table warning at launch. It no longer appears now that the cover grid has replaced the long list.

### P4 part A — Browsing, search, Now Playing and media keys
- **Status:** complete (2026-12-23)
- **Requirements:** UI-001 to UI-004, UI-008, UI-019, UI-021 to UI-025, SRCH-001 to SRCH-004, KEY-001 (artists and genres), KEY-002 (local output), KEY-003, AUD-010, AUD-012, PLAY-003, LIB-008, LIB-010, LIB-011, META-001 (older genre tag).
- **Not covered:** KEY-001 in the file browser comes in part B.
- **Files:** `Sources/KvilUI/`, `Sources/KvilLibrary/`, `Sources/KvilPlayback/Player.swift`, `Tests/`
- **Tests:** `Scripts/test.sh`.
- **Decisions:** D-041 to D-043. D-046.
- **Manual checks** (need macOS itself or human judgement):
  1. The look of the album grid, album view, sidebar and Now Playing. Result (2026-12-23): needs discussion. See the follow-up below.
  2. Media keys work with Kvil's window closed, and Control Center shows the track without a position slider. Result (2026-12-23): pass, before seeking was requested.
  3. Now Playing in full screen for longer than the display sleep time. The display stays on. Result (2026-12-23): pass.
- **Redesign (2026-12-23), built:** AUD-012 (setting), KEY-002, KEY-005, KEY-006, PLAY-001, PLAY-007, UI-026 to UI-030 (D-046). Recommendations in Home come in P7.
- **Redesign tests:** 142 pass, in `Scripts/test.sh`. Seeking is checked sample by sample in WAV, FLAC and ALAC, and within codec error in AAC.
- **Fixed on the way:** a finished scan could briefly be shown without its albums.
- **Tests changed with approval:** `volumeKeys` and `keys` check that plain arrows leave the volume alone. `controlCenterSeeking` checks that the position stays visible with seeking off.
- **Manual checks of the redesign** (human judgement or macOS itself):
  4. The look of Home, an album page, Now Playing and the bar, in light and dark. Result (2026-12-23): pass, except that the bar disappeared on album pages. Fixed; second check (2026-12-23): pass.
  5. Drag the position slider while listening. The music continues without noise. Result (2026-12-23): pass.
  6. With seeking off in Settings, Control Center shows a position slider that does not react. Result (2026-12-23): pass.
  7. Ctrl-Cmd-F enters and leaves full screen. Result (2026-12-23): pass.
  8. Settings can force light or dark. Quitting on an album page and opening Kvil again returns to it. Result (2026-12-23): pass.
- **Added after the checks:** UI-031 to UI-033, and Recently Added in Home.
- **Done after the checks:** Cmd-P removed, Cmd-Up and Cmd-Down change the volume, and Cmd with an arrow works in the search field again.

### P4 part B — File browser, fixing albums and corrections
- **Status:** complete (2026-12-23)
- **Requirements:** UI-011 to UI-018, UI-034 to UI-036, KEY-001 (file browser), META-002, META-017, META-018, LIB-005.
- **Files:** `Sources/KvilLibrary/`, `Sources/KvilUI/`, `Tests/`
- **Tests:** `Scripts/test.sh`, 167 pass (25 new). No existing test was changed.
- **Decisions:** D-047 to D-049.
- **Deviation from the plan:** a database migration and one reread of all known files were needed for the original year.
- **Known limits:**
  - An album that is playing or queued keeps its old names until it is played again.
  - Joining folders with the same disc number mixes their tracks until the disc numbers are corrected.
  - The compilation flag is changed by marking folders, not in Edit Info.
- **Test renamed with approval:** the P3 upgrade test, because the upgrade now rereads every file. Its checks are unchanged.
- **Manual checks:** `/Volumes/Music/Musica-tests/README.txt`, section 9.
  1. The folder browser, and typing to find a folder. Result (2026-12-23): pass.
  2. Correcting an album, and resetting it. Result (2026-12-23): pass.
  3. Joining folders, and returning to automatic grouping. Result (2026-12-23): pass.
  4. Clearing fields: which results are unexpected or unwanted (META-018)? Result (2026-12-23): as expected.
  5. Show in Finder opens the right place, for a track, an album and a folder. Result: (2026-12-23): pass.
  6. Edit Info has labelled Use Tag and Clear buttons instead of icons (added after the checks). Checked with window captures; the user approved the merge (2026-12-23).

### P5 part A — Measuring loudness and normalization
- **Status:** complete (2026-12-23)
- **Requirements:** NORM-010 to NORM-026, NORM-030, NORM-032, NORM-034 to NORM-036, sections 8 (local output), 9.1, 9.2 (database) and 9.4, VIN-011 (data only).
- **Not covered:** `.r128x.json` files and reconciliation come in part B. NORM-031 waits for mixtapes.
- **Files:** `Package.swift`, `Sources/KvilLibrary/`, `Sources/KvilPlayback/`, `Sources/KvilUI/`, `Tests/`
- **Tests:** `Scripts/test.sh`, 191 pass (24 new).
- **Compared:** six tracks of the user's library agree with their logs and with ffmpeg within rounding.
- **Decisions:** D-050 to D-052.
- **Library trial (2026-12-23, on a copy of the database):** all 250 albums got values from the logs at once, 58 of them with some tracks missing. 157 log rows and 157 files do not match by name, because the logs lost accented letters. 100 measured tracks had no failures and no differences over 0.5. The full pass was estimated at 52 minutes. In real use (3,473 tracks, Wi-Fi) it reads about 24 MB/s, about an hour in all, while the connection can carry about 46 MB/s.
- **Tests changed with approval (2026-12-23):** two older tests failed now and then when the Mac was busy, also without P5. The seeking test now waits until the seek has begun, and the recorder (`MemoryOutput`) no longer overtakes the decoder. No check was removed or loosened.
- **Faster pass (2026-12-23):** six files at a time instead of three. Measured on a copy of the database: about 30 MB/s instead of 20.
- **Known limits:** values measured while an album plays apply the next time it is played or queued. Changing the settings while music plays causes a short pause.
- **Manual checks:** run `Scripts/build.sh production`, then `open build/production/Kvil.app`.
  1. Music Folders, Overview: the logs are imported and the pass makes progress. Pause and Resume work, and it continues after quitting and reopening. Result: (2026-12-23): pass.
  2. Playing during the pass has no dropouts. Result: (2026-12-23): pass.
  3. Integrated Loudness: a loud and a quiet album sound closer in level, and the tracks of an album keep their differences. Result: (2026-12-23): pass.
  4. Queue two albums with different levels. There is no gap or click where they join. Result: (2026-12-23): pass.
  5. When the pass has finished: the failures and differences in Overview make sense. Result (2026-12-23): pass, but the full paths should be visible.
- **After the checks (2026-12-23):**
  - Lists of files in Overview show the full path, which can be selected and copied. Checked with a window capture.
  - Fixed: a file damaged partway was measured as if complete, because some decoders stop without an error. It is now a failure. All 3,462 measured tracks of the user's library had been read in full.

### P5 part B — Sidecar files
- **Status:** complete (2026-12-23). `AppSession` turns on `writesSidecars`.
- **Requirements:** NORM-037 to NORM-039, sections 9.2 and 9.3.
- **Files:** `Sources/KvilLibrary/`, `Sources/KvilUI/LibraryStatusView.swift`, `Tests/KvilLibraryTests/SidecarTests.swift`
- **Tests:** `Scripts/test.sh`, 199 pass (8 new). No existing test was changed.
- **Decision:** D-053.
- **Checked:** the 292 files of the user's library, written to `build/sidecar-preview` on the Mac. Every folder and track is there, and all 3,221 values that are also in the logs agree within 0.5.
- **Known limit:** when a folder is renamed, the file with the old name stays beside the new one. On the user's network share, macOS adds a hidden `._` file to each written file; an app cannot prevent this.
- **Before the real library:** each step needs the user's approval.
  1. The user looks at `build/sidecar-preview`. Result (2026-12-23): approved.
  2. Write to `/Volumes/Music/Musica-tests` only. Result (2026-12-23): 25 files for 25 folders, no other file changed by Kvil, and nothing is rewritten by a new library. Fixed on the way: files were replaced when only the measuring time differed.
  3. Turn it on in the app, for the whole library. Result (2026-12-23): 267 new files in 95 seconds. Names, sizes and dates of all other files are unchanged, and so are the contents of the logs. A restart writes nothing.

### P6 part A — Play to a WiiM
- **Status:** complete (2026-12-25). The gap before a queued album is accepted by the user (2027-01-01).
- **Requirements:** WIIM-002, WIIM-003, WIIM-005 to WIIM-017, WIIM-020 to WIIM-028, AUD-017, KEY-002, KEY-004.
- **Steps:**
  - [x] `Scripts/wiim-check.py`, which only reads. Tested against a fake device, not a real one.
  - [x] The user ran it on a WiiM Amp Ultra. The answers are in `Tests/Fixtures/WiiM`.
  - [x] `KvilNetwork` module: discovery, serving the original files, control.
  - [x] WiiM output in `KvilPlayback`, and choosing it in the player.
  - [x] Output menu, volume, maximum volume and what the WiiM is playing.
  - [x] The user's checks: `/Volumes/Music/Musica-tests/README.txt`, section 10.
- **First check by the user (2026-12-25):** it plays, but changing tracks was unreliable and playable tracks were skipped. Changed since:
  - Whole playlists instead of single tracks (D-058).
  - A short stop between tracks no longer makes Kvil start the next one itself.
  - Fixed: connections were often left open after a file had been sent.
  - A log for finding faults (`Specs/UPnP.md`).
- **Second check by the user (2026-12-25), WiiM Amp Ultra:**
  - B: all formats gapless, except some glitching between AAC tracks. That is in the device (`Specs/UPnP.md`).
  - C: all five rates up to 192 kHz play. Added on request: `2b High Sample Rates`, 352.8 to 768 kHz.
  - E, F, G: pass, but slow to respond. F was checked with an analog input; the user's WiiM has no streaming services. Changed since: events from the device (D-059).
  - H: the user cannot reach the cables. Changed since: quicker loss with its own notice (D-060), to be checked by turning off Wi-Fi on the Mac.
- **Third check by the user (2026-12-25):**
  - The response is good now.
  - 2b: 352.8 and 384 kHz play, 705.6 and 768 kHz do not. Changed since: these two are refused (D-062, TBD-014). Checked by the user: only the two up to 384 kHz are left in the library.
  - H: Kvil stops correctly. Changed since: the notice tells a lost network from a WiiM that does not answer, and tracks are not reported as skipped (D-061). Checked by the user: works. Wished for: coming back by itself (WIIM-029).
  - A queued album follows, but with a gap of about 4 seconds. The WiiM refused to add it to its playlist. Changed since: about 2.5 seconds less. The WiiM gives the reason as error 501, "AddTracksInQueue error". When Kvil had to send a new playlist anyway, with both albums in it, the WiiM went from one album to the next by itself. The format the WiiM accepts is not known (`Specs/UPnP.md`). The user accepts the gap (2027-01-01).
- **Tests:** `Scripts/test.sh`, 237 pass (38 new). No test from before P6 was changed. The fake WiiM is `Tests/KvilPlaybackTests/FakeWiiM.swift`. A self-signed certificate and Bonjour were checked by hand with stand-ins on this Mac.
- **Also added:** the Now Playing page with the queue (UI-038, requested by the user). The view that fills the window is now called Full Window Player. Checked by the user: works.
- **Last check by the user (2026-12-25):** a queued album follows on the WiiM, and works very well.
- **Not needed:** a script that tries ways of adding tracks to the WiiM's playlist, because the user accepts the gap (2027-01-01). The `Bugs` folder for bug reports, asked about at the same time, exists.
- **Also fixed:** on pages without albums, the playback bar floated in the middle of the window (UI-037, reported by the user).
- **Decisions:** D-054 to D-062.
- **Part B:** the media server for other streamers (WIIM-001, SRV-001 to SRV-004), in small branches: known networks, `server-discovery`, `server-browse`, `server-background`.

### Artist identity and favorite artists
- **Status:** complete (2026-12-25). Checked by the user.
- **Requirements:** META-019 to META-022, UI-019, UI-030.
- **Files:** `ArtistIdentity.swift`, `LibraryStore.swift` (database version 6), `AlbumGrouper.swift`, `Search.swift`, `ArtistViews.swift`, and the pages that show artists.
- **Tests:** `Scripts/test.sh`, 249 pass (12 new). No existing test was changed. They also show that joining artists, undoing that, and separating artists with the same name work without changing the database (TBD-015).
- **Checked:** the upgrade, on a copy of the user's library: 282 albums, 156 artists, no damage. Pages were checked with window captures.
- **Decisions:** D-063.

## Task reporting template
For each task, record:
- Task ID
- Status: planned / in progress / blocked / complete
- Requirement IDs
- Files/modules affected
- Tests added and results
- Decisions or deviations
- Follow-up tasks
