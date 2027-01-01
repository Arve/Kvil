# Visualizers

**Requirements:** VIS-001 to VIS-004 in section 21 of `../SPECIFICATION.md`. The first two, Synthwave and Aurora, are built (VIN-013, VIS-005, D-094, D-095, `VINYL.md`). The rest is not started. The open questions are in TBD-026. The rest of this file is background and ideas from a discussion (2026-12-30), and is not approved for implementation. The words MUST and SHOULD are not used here on purpose.

## What the user wants
- Visualizers become a proper feature of Kvil. The idea came from using the easter egg (VIN-016).
- A visualizer can be stored for an album or for an artist, and the user can choose a default.
- A visualizer can behave differently as the music changes through a track.
- The groove data that is already stored is probably enough.

## What Kvil knows
- **Over time:** the peak level of the left and right channels, 20 times a second (`grooves`). It stops at 0 dB.
- **For the whole track only:** tempo, bass, hardness, brightness and the rest of the sound (`sounds`). The full pass looks at the sound in steps of 10 milliseconds, but keeps only the summary.
- All of it is known before the track plays, so a visualizer can prepare for what is coming. It also works when a WiiM plays.

The engines in the easter egg follow how much the music stands out from the 1.5 seconds before and after (`FlightLand`). The user finds that they often light up on strong beats. This finds accents. It does not know when the next beat is due.

- The groove data cannot tell what made a sound: a bass drum and a cymbal look the same.
- Very loud mastering can make the curve almost flat, so that accents disappear. Not tested.
- The easter egg reads the data once for each row of ground, 2 to 28 times a second, so slow music gets a coarser signal than the data has.
- If more is needed one day, the file can be analysed when a track starts, without reading the whole library again.

## Ideas, not decided
Suggested in the discussion. The user has not decided on any of them.

- **Order:** the choice for the album counts first, then that for the artist, then the default.
- **Automatic:** one choice lets Kvil pick a scene from the character of the music.
- **Slow signals move large things, and fast signals small ones.** Sections of a track can change the place, and accents only small lights.
- Colours from the album art, scenes that follow a whole album, and a few scenes with variations rather than many.

## What already applies to Synthwave and Aurora
VIN-013 asks for no flashes, a still picture with Reduce Motion, stillness when the music stops, and no cost while it is not shown. The suggestion is that all visualizers follow the same rules, with no cost when they are not shown.

A picture drawn directly from the samples of the music flickers so fast that it can harm people with photosensitive epilepsy. That was one of the reasons to abandon Needlecam (D-097).
