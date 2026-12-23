# Musica

Musica is a local-first macOS music player for focused, album-oriented listening. It works without cloud services, telemetry or an account, and never modifies your original audio files.

**Status:** planning. The repository holds the specification and agent workflow; there is no application code yet.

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
- `Scripts/`: build and signing scripts (planned), and toolchain setup.
- `Tests/`: test fixtures and testing rules.
- `ThirdParty/`: approved vendored source.
