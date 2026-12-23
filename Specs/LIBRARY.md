# Library subsystem specification

Refer to sections 5 and 9 of `../SPECIFICATION.md`.

Key invariants:
- Original audio files are immutable.
- Metadata corrections live in the application database.
- Selected folders are monitored and can be fully rescanned.
- Every successfully scanned track has complete R128 and ReplayGain results.
- Measurement failures are explicit; never fabricate results.
- Sidecar scan results and database records must be reconciled.
