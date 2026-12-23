# Normalization subsystem specification

**Status:** Draft; refer to section 8 of `../SPECIFICATION.md` for the authoritative baseline.

## Responsibilities
1. Consume complete R128 and ReplayGain measurements.
2. Calculate album-level or track-level gain according to playback context.
3. Apply gain only when enabled and supported by the selected output.
4. Enforce configured gain-only true-peak protection where applicable.
5. Never apply player normalization gain to WiiM output.

## Core calculations

`ceiling = -intersample_over_protection_db` (0, 3, 6 or 12; default 0)

- Off: 0 dB.
- Album, prevent DAC clipping: `min(0, ceiling - max(album MaxTP))`
- Album, integrated loudness: `min(0, target - max(album IL), ceiling - max(album MaxTP))`
- Queued albums use the album formulas, one gain per album.
- Mixtape (later), either mode: `min(0, target - track IL, ceiling - track MaxTP)`

Default target -16 LUFS; Spotify and YouTube presets -14. Gain is never positive. Do not use a limiter.

## Important invariants
- Off means exactly 0 dB normalization gain.
- Album mode preserves relative track loudness.
- Mixtapes may normalize tracks independently.
- R128 is authoritative for player decisions.
- ReplayGain is retained for interoperability.
- WiiM output receives no application-applied normalization gain.

## Unresolved
None. ReplayGain 2.0 follows NORM-026.

## Implementation notes (P5)
- `Normalization` and `Loudness` in `MusicaPlayback` hold the policy. The library only supplies the loudest track and the highest true peak of an album.
- The gain is applied to the samples of each track before conversion, separate from the volume, so albums with different gains join without a gap. Changing the settings while playing restarts at the same place.
- An album's gain is fixed when it is played or queued. Values measured later apply the next time.
- Values from an earlier log are used until the pass has measured the track.
