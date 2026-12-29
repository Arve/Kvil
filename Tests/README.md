# Tests

Run everything with `Scripts/test.sh`. Unit tests use Swift Testing, because Command Line Tools do not include XCTest.

Add tests linked to stable requirement IDs, and put the ID in the test name.

Important initial test areas:
- Album peak-gain calculation.
- Album integrated-loudness gain calculation.
- Per-album gain for queued albums.
- Peak-ceiling gain cap.
- Normalization-off invariant.
- WiiM normalization bypass.
- Scan-result completeness and failure handling.
- Sidecar/database reconciliation.
- Original audio-file immutability.

## Integration tests
`KvilIntegrationTests` runs a real library and player on synthetic files. Sound goes through Apple's audio engine into memory, never to a device. One test mounts and ejects a small disk image in a temporary folder.

Prefer automating a check here. Ask the human only for what needs real hardware or human judgement.

## Page tests
`KvilPageTests` shows the real pages with a small synthetic library, in a window far outside the screen. The tests read a page and press its buttons through the same interface as VoiceOver, so they depend on what a user finds there, not on how it is made. They never take the focus, and it does not matter which window is in front. `Screen.swift` has the tools.

They must not open sheets, menus or file panels, because those would be put on the screen. Four tests that need a sheet or the list of search suggestions run only when asked for, with the screen unlocked:

    KVIL_SCREEN_TESTS=1 Scripts/test.sh

Never use these in a test: `AppSession()` without arguments (opens the user's own library), `SystemMediaCenter` (takes over the media keys), "Show in Finder", a `WiiMFinder` on a known network and `SearchSocket` (both send to the real network).

## What the tests do not cover
Measured on 2026-12-29: 93.2 % of the lines in `Sources/Kvil*`. The rest is one of these. Approved by the user as exceptions (2026-12-29). If one of them turns out to hide a problem, a way to test it is found then.

| What | Why |
|---|---|
| Finding WiiM devices and hearing searches (`WiiMFinder`, `SearchSocket`), asking for a device's hardware address or name (`Neighbours`) | Sends to the real network (TEST-001) |
| Playing on a device (`EngineRenderer` with a device, `LocalSink`'s own start, changing the rate in `AudioDevices`) | Real audio outputs (TEST-001) |
| `SystemMediaCenter` | Would take over the media keys and Control Center of the Mac |
| `AlbumArtSearch.overInternet` | Would ask services that others pay for |
| `AppSession()` as Kvil starts it, and waiting to quit | Opens the user's own library, and would end the test program |
| "Show in Finder", "Open Privacy Settings…", choosing files | Opens other programs or panels |
| Menus in the menu bar (`PlaybackCommands`) | SwiftUI builds them only for a running application |
| Buttons that appear under the pointer, dragging the large slider, clicks watched by `ChosenRowClick`, the light on the record | Need the event loop of a running application |
| The choice of language in Settings | Shown only in an application bundle |
| Asking a device over HTTPS (`HTTPClient.unverifiedTLS`) | Would need a certificate and its secret key in the project |
| Answers to errors from macOS that do not happen on demand | Cannot be provoked without changing Kvil |

## Test audio
`Fixtures/Audio/` holds 0.2-second synthetic tones, one per format, made once with ffmpeg. Building and testing do not need ffmpeg. Other test files are generated in temporary folders. Never point a test at real music.

## Real hardware
Automated tests MUST NOT use WiiM devices or physical audio outputs (TEST-001). Use fakes or recorded fixtures.

For hardware checks, give the human (TEST-002):
- the requirement IDs and the build to use;
- the device, firmware and setup needed;
- numbered steps with the expected result of each;
- what to report back: pass or fail, what was observed, and any logs.

Provide synthetic files for checks that need the user, with short tracks and an example of what failure sounds or looks like. They live in `/Volumes/Music/Musica-tests` with steps in `README.txt`, outside the repository. Automated tests never use them.

Record the reported result in `TASKS.md`. Until then, mark the check as not verified.
