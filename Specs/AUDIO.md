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

Local playback details:
- Output is stereo. Mono plays on both sides, and surround is mixed down.
- With sample-rate switching off, audio is converted to the device's current rate. With it on, a change of rate between tracks causes a short pause, and the device keeps the last rate.
- An output that disappears stops playback. Play then starts the current track from its beginning.
- If the system default output changes while it is followed, playback continues there. A chosen output stays selected.
