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

## Real hardware
Automated tests MUST NOT use WiiM devices or physical audio outputs (TEST-001). Use fakes or recorded fixtures.

For hardware checks, give the human (TEST-002):
- the requirement IDs and the build to use;
- the device, firmware and setup needed;
- numbered steps with the expected result of each;
- what to report back: pass or fail, what was observed, and any logs.

Record the reported result in `TASKS.md`. Until then, mark the check as not verified.
