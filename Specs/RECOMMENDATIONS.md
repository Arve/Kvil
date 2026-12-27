# Recommendations subsystem specification

Refer to section 12, UI-005 to UI-007 and TBD-021 of `../SPECIFICATION.md`, and D-079.

**Status:** what the user meets is decided (REC-001 to REC-013). The method below is a proposal under test. Its numbers are starting values. Nothing is built.

## Limits
- Everything is computed on the Mac. Audio files are only read.
- Values that cannot be found are "unknown", never guessed (META-004). Calculated values are stored in the database only.
- Similarity describes how music sounds, not its lyrics or culture.

## Measurements
Each track is divided into short, overlapping windows. The median and the spread over the track are kept.

| Group | Describes | Source |
|---|---|---|
| Bass weight | Share of the energy in the deep bass | New analysis |
| Attack | How hard and sharp the hits are | New analysis |
| Busyness | Notes and hits per second | New analysis |
| Brightness and roughness | Smooth or harsh, dark or bright | New analysis |
| Steadiness | Constant pressure, or rising and falling | Loudness Range and loudness blocks, stored by the full pass |
| Tempo | Slow or fast. Counts less when the beat is unclear | New analysis |
| Loudness | Small weight: it mostly tells how the album was mastered | Stored by the full pass |

- Volume is removed before the other measurements.
- Half and double tempo are easily confused, so 70 and 140 BPM count as close. Music without a steady beat has an unknown tempo.
- Major and minor keys are not used. They say little about mood.

## From measurements to similarity
1. **Scale.** Skewed values are put on a logarithmic scale. Then `z = (x − median) / (1.4826 × MAD)` against the library, limited to ±3. MAD is the median distance from the median.
2. **Groups.** Measurements in one group are averaged, so that related ones do not count several times.
3. **Albums.** An album is the mean μ and the variation σ of its tracks. `d² = Σ w · [(μa − μb)² + (σa − σb)²]` over the groups. With few tracks, σ is pulled towards what is typical for the library.
4. **Albums that resemble everything.** `d` is divided by √(ra · rb), where r is the distance to the tenth nearest album.
5. **Genre** adds a little when it matches (REC-002).

## Home
The recommendations in Home are important to the user (2026-12-27).

- **Suitable for the hour:** `fit = (1 − h) · default mood for the hour + h · habit`. Albums that do not fit are left out, however much the user likes them.
- **Order among those:** by liking and freshness.
- **Liking** comes from the rating, favorites and listening. Without a rating it is estimated, `(Σ similarity · rating + k · the user's average) / (Σ similarity + k)`, and counts only a little. Similar sound does not mean equally good, and people mostly rate what they like.
- Playing an album through from Home counts for it. "Suggest less often" counts clearly against it (REC-011). An album shown often and never chosen rests (REC-012).
- Habit is similarity to each album played around that hour, where recent listening counts more. The albums are not averaged, because the average of jazz and metal is something the user never plays.
- `h = n / (n + 20)`, where n is the number of album listens around that hour.
- Freshness rises with the time since the album was last played. Some places are kept for albums the user knows (REC-007), and some for albums that are unrated or never played (REC-010), and albums that are nearly alike are spread out.

## The test of Home
Before Home is built, the user judges suggestions from their own library for a morning, an afternoon, an evening and after midnight.

## The test of similarity
1. About 40 varied albums are measured outside the app.
2. The user answers about 100 questions: "Is A more like B or C?", also with "can't say". Judging the nearest match alone would mislead, because among 40 albums even the nearest can be far away.
3. The weights start equal, and are fitted to the answers but held close to equal. They are checked on albums left out of the fitting, against chance and against loudness and genre alone.
4. Tempo is checked with synthetic files of known tempo and a few tracks that the user taps along to. No BPM tags were found in the user's files.
5. The time for the whole library is estimated. A new analysis must not slow down the existing full pass unnoticed (PERF-004).

### Result of the first test (2026-12-27)
40 albums and 100 questions. 64 answers could be used: repeats, undecided answers and an album that the user did not know were left out.

| Method | Agreed with the user |
|---|---|
| Loudness alone | 41 of 64 (64 %) |
| Tempo alone | 37 of 64 (58 %) |
| Attack alone | 50 of 64 (78 %) |
| All measurements | 46 of 64 (72 %) |
| All except steadiness | 50 of 64 (78 %) |

- The lead over loudness alone can be chance (p = 0.44, and 0.12 without steadiness). The condition for analysing the whole library is not met.
- Steadiness made the result worse here, and when halves of albums had to find each other. It is left out of the second test, which has to confirm this.
- Of eight repeated questions, the user gave the same answer to five and the opposite answer to one.
- Genre alone could not be compared, because most of the albums have none.
- The analysis takes about 0.16 seconds for each track. Reading the files over the network takes far longer.

### The second test
- 200 albums, four tracks from each. New measurements: harmony (how many notes are in use, and how much they change, in any key) and rhythm pattern (how fast bass and treble pulse).
- For 20 albums, the user judges three suggestions from the full method and three from loudness alone, mixed and not marked.
- The whole library is analysed only if the full method clearly wins.
