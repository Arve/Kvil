# UPnP / WiiM subsystem specification

Refer to section 7 of `../SPECIFICATION.md`.

Key invariants:
- Implement both UPnP Media Server and Control Point.
- Discover WiiM devices using Bonjour.
- No simultaneous renderer playback or grouping in the initial scope.
- Do not transcode.
- Preserve source format when supported.
- Synchronise playback state.
- Read renderer volume on transitions and poll during playback.
- Enforce configurable per-device maximum volume.
- Do not assume custom R128 or ReplayGain metadata is supported by WiiM.
