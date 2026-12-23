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
`MusicaIntegrationTests` runs a real library and player on synthetic files. Sound goes through Apple's audio engine into memory, never to a device. One test mounts and ejects a small disk image in a temporary folder.

Prefer automating a check here. Ask the human only for what needs real hardware or human judgement.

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
