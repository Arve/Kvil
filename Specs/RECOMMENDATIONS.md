# Recommendations subsystem specification

Refer to section 12, UI-005 and TBD-021 of `../SPECIFICATION.md`.

**Status:** the user wants mood-based recommendations (2026-12-26). The rest of this file is a proposal to discuss before P7 starts, not a set of requirements. Nothing is built.

## Limits that already apply
- Everything is computed on the Mac. No external AI, telemetry or uploads.
- A recommendation should be explainable and repeatable.
- Audio files are only read.
- Values that cannot be found are "unknown", never guessed (META-004).

## What can describe the mood
Tempo (BPM) alone is a weak sign: a slow track can be calm or crushingly heavy. It is combined with other measurements.

| Measurement | Suggests | Source |
|---|---|---|
| Integrated Loudness and Loudness Range | Intense or gentle, even or dramatic | Stored by the full pass |
| Movement of the level from moment to moment | Punchy or smooth | Groove data, roughly |
| Tempo | Slow or fast | BPM tag, or else groove data, roughly |
| Density of notes and drum hits | Busy or sparse. Helps against half and double tempo | New analysis |
| Brightness (treble against bass) | Dark or bright | New analysis |
| Major or minor key | Unreliable as a sign of mood | New analysis |

These describe energy, from calm to intense, better than whether music is happy or sad. Prefer words such as "calm", "driving", "dark" and "more like this" to "sad".

## Tempo
1. **Tag:** use the BPM tag if there is one. Musica does not read it today.
2. **Groove data:** 20 peak levels a second for each side (section 9.2). A steady beat shows as a repeating pattern, so no file is read again. Expected to be weak for heavily compressed music, because the peaks are nearly flat and all frequencies are mixed.
3. **New analysis:** find where notes and drum hits begin, separately for bass, middle and treble, about 100 times a second, while the full pass decodes the file. Apple's Accelerate framework is enough, without external dependencies. Tracks that are already measured must be read in full once more.

- Half and double tempo are easily confused (70 and 140 BPM). This matters more for mood than an error of a few BPM.
- Music without a steady beat, such as ambient or rubato, has an unknown tempo.
- Calculated values are stored in the database only, and marked as estimates.

## Suggested order of work
1. Try the stored measurements first. Compare the calculated tempo with tracks that have a BPM tag, and let the user judge whether the order from calm to intense feels right.
2. Only if that is not good enough, add one new analysis that collects everything missing, so that the library is read only once more. It must not slow down the existing full pass unnoticed (PERF-004).
3. Recommend whole albums (PROD-002). An album's mood includes how much it varies, because an average hides one that goes from quiet to loud.
4. Learn from local listening (UI-005), such as calmer albums late in the evening.
