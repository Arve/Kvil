# Audio subsystem specification

Refer to sections 6 and 8 of `../SPECIFICATION.md`.

Key invariants:
- Playback engine is independent of UI.
- Output sinks are modular and declare capabilities.
- System-wide volume is never changed.
- Local output volume is managed by the application per sink.
- Gapless playback is required.
- Sample-rate switching is optional and disabled by default.
- WiiM receives no application-applied normalization gain.
