# Musica

Musica is a local-first macOS music player for focused, album-oriented listening. It works without cloud services, telemetry or an account, and never modifies your original audio files.

**Status:** early development. The app scans music folders and groups albums. You can browse by album, artist and genre, search, and play albums without gaps on any output of the Mac. The file browser and metadata corrections come next.

## Build and test
Requires an Apple silicon Mac with macOS 27.2.1 or later and Xcode Command Line Tools.

```sh
Scripts/build.sh debug        # or: production
open build/debug/Musica.app
Scripts/test.sh
```

## Start here
1. Read `AGENTS.md`.
2. Read `SPECIFICATION.md`.
3. Read `TASKS.md`.
4. Before implementing a feature, read its relevant file under `Specs/`.

The specification is a draft. Items marked `TBD` must not be guessed by an implementation agent.

## Documentation hierarchy
- `AGENTS.md`: instructions for coding agents.
- `SPECIFICATION.md`: product-wide requirements.
- `ARCHITECTURE.md`: intended technical boundaries; initially a placeholder.
- `DECISIONS.md`: settled decisions and rationale.
- `TASKS.md`: current implementation status.
- `Specs/`: subsystem details.
- `Schemas/`: machine-readable data contracts.
- `Sources/`, `Resources/`: application code and bundle metadata. `Resources/turn-record.svg` is the picture on the button that turns the record over; the app uses the file as it is, in one colour.
- `Scripts/`: build, signing and test scripts, and toolchain setup.
- `Tests/`: test fixtures and testing rules.
- `ThirdParty/`: approved vendored source.
