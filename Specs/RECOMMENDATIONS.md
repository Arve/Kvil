# Recommendations subsystem specification

Refer to section 12, UI-005 to UI-007 and TBD-021 of `../SPECIFICATION.md`, and D-079.

**Status:** what the user meets is decided (REC-001 to REC-013). The method for similarity won the second test, and the full pass analyses how each track sounds. The row of similar albums is built. Home is not built yet. The numbers for Home are starting values.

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
| Harmony | How many of the twelve notes are in use, and how much they change, in any key | New analysis |
| Rhythm | How fast bass and treble pulse | New analysis |
| Tempo | Slow or fast. Counts less when the beat is unclear | New analysis |
| Loudness | Small weight: it mostly tells how the album was mastered | New analysis |

- Volume is removed before the other measurements.
- Half and double tempo are easily confused, so 70 and 140 BPM count as close. Music without a steady beat has an unknown tempo.
- Major and minor keys are not used. They say little about mood.
- Steadiness (constant pressure, or rising and falling) was tried and made the result worse, so it is not used.
- Weights: tempo 0.5, loudness 0.3, all others 1.

**In Kvil:** `Sound.swift` finds these values during the full pass, in the same read as the loudness. Tracks measured before this existed are read once more, after all others, for the sound only. The values are stored in the database, never in sidecars. Only the first hour of a track is used. A track without them (very short, or silent) is measured as usual, but says nothing about its album. When the meaning of the values changes, `Sound.version` is raised, and every track is analysed again.

## From measurements to similarity
1. **Scale.** Skewed values are put on a logarithmic scale. Then `z = (x − median) / (1.4826 × MAD)` against the library, limited to ±3. MAD is the median distance from the median.
2. **Groups.** Measurements in one group are averaged, so that related ones do not count several times.
3. **Albums.** An album is the mean μ and the variation σ of its tracks. `d² = Σ w · [(μa − μb)² + (σa − σb)²]` over the groups. With few tracks, σ is pulled towards what is typical for the library.
4. **The artist as a whole.** 15 % of `d²` is the average `d²` to all albums by the other album's artist (D-084). An artist with one album is not affected.
5. **Albums that resemble everything.** `d` is divided by √(ra · rb), where r is the distance to the tenth nearest album.
6. **Genre** (REC-002). The value is multiplied by 0.9 if the albums have a kind of genre in common, and by 1.1 if not. Nothing changes when either has none, or one that Kvil does not know. The kinds are in `GenreFamily.swift`: a general list of words, not made from one collection.
7. **Similar enough** (REC-004) is a value below 1: closer than what is usual for the tenth neighbour. In the second test, 33 of 49 suggestions below 1 fitted, and 6 of 20 above 1.6.

**In Kvil:** `Similarity.swift` compares the albums when an album is opened, and keeps the result until tracks have been analysed or regrouped.
- Tempos are put in steps of 1/24 octave, so that albums can be compared quickly.
- An album counts when at least half of its tracks are analysed. The library needs 30 such albums before any row is shown.
- A row with fewer than six albums is filled up to six with albums whose value is below 1.1. In a library of about 800 albums, rows with three albums or fewer went from 205 to 30. Longer rows are not changed.
- The row has at most ten albums. Singles, and other copies of the same album, are left out.
- The row does not change while the page is open, except when the user removes an album or brings one back.
- "Not Similar" is in the context menu of an album in the row. The albums share one row of a list, where `contextMenu` would open the menu of the first album for all, so they use `ownMenu`. Beside the heading, a menu lists the removed albums, and choosing one brings it back.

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

### Result of the second test (2026-12-27)
117 suggestions were judged. 106 could be used. The others were undecided.

| Method | Fits | First suggestion | Second | Third |
|---|---|---|---|---|
| Full method | 36 of 52 (69 %) | 15 of 18 | 11 of 17 | 10 of 17 |
| Loudness alone | 22 of 54 (41 %) | 3 of 16 | 10 of 18 | 9 of 20 |

- The chance of a gap this large without a real difference is about 4 % (p = 0.038).
- No measurement decides alone. Leaving out any one of them changes little, so the weights stay as they were.
- About three in ten suggestions still missed. The test had one listener, 20 albums and 200 albums to choose from, with four tracks of each.
- **Decided by the user (2026-12-27):** the whole library is analysed.

### Result of the third test (2026-12-28)
The user judged six suggested artists for each of 18 artists, from four methods and mixed with unlikely ones: "fits", "partly", "doesn't fit" or "don't know". 97 answers could be used. The table shows how often a method put two suggestions in the same order as the user.

| Method | Third test | First test | Second test |
|---|---|---|---|
| As before | 73 % | 81 % | 74 % |
| Artists with many albums held back | 69 % | 81 % | 73 % |
| The artist as a whole | 76 % | 82 % | 74 % |
| **The artist as a whole, and genre** | **78 %** | **82 %** | **74 %** |
| Weights learned from the collection, and both of these | 80 % | 76 % | 75 % |

- The gain can partly be chance (95 %: from -3 to +12 points).
- In Kvil itself, artists that do not fit appeared on 10 % of the pages, against 18 % before. Those that fit appeared as often as before.
- One artist with 22 albums was among the first six on 84 pages by other artists, and is now on 31.
- Learned weights were better here but worse in the first test, and need a large collection. They are not used.
- Music that shares a mood but not a sound is still not found. That would need new measurements.
- All three tests had the same listener and collection. Whether the method suits others is not known. See "Tune my recommendations" in `TASKS.md`.
