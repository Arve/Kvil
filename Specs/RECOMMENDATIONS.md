# Recommendations subsystem specification

Refer to section 12, UI-005 to UI-007 and TBD-021 of `../SPECIFICATION.md`, and D-079.

**Status:** what the user meets is decided (REC-001 to REC-013). The method for similarity won the second test, and the full pass analyses how each track sounds. The row of similar albums is built. The row in Home is built with the simple method, without the network. The numbers for Home are starting values.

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
- The tempo is the one where the music repeats best after one, two and four beats, and within a beat. Common tempos are preferred, but only to choose between half and double. Tempos at two thirds, three quarters, four thirds and three halves are compared only by how well they fit.
- A longer pattern can fit better than the beat in it. So a tempo gives way to the one that is half as fast again, if the music repeats less than 70 % as strongly after one of its beats as after one of the faster, and the faster fits at least 80 % as well.
- A tempo below 88 becomes the double if the music has at least 4 hits a second, or the triple if that fits better. If the better of the two is above 200, the tempo stays as it is. The user prefers a tempo that is too fast to one that is too slow, because another can be chosen (2027-01-01). Between 88 and 100 the user's own taps differed, so nothing is changed there. The beat counts as at least as clear as before. About 8 % of the tracks with a sound in the test library are affected.
- Known limit of that rule: some slow songs with many quick notes get a tempo that is faster than they feel, and the landscape can follow it. The measurements cannot tell them from fast music.
- In made-up rhythms, about 9 % came out as something other than the tempo, its half or its double, against 23 % with version 1 (2027-01-01).
- Known limits of the tempo: even triplets, where the beat is hardly louder than the rest (about half are wrong, against 95 % with version 1), music slower than about 60 BPM, and music that changes tempo, which still gets one number.
- Up to five other tempos are stored with the track (META-032): always half and double, and those at a third, two thirds, three quarters, four thirds, three halves and three times that fit at least 70 % as well. A tempo that the user has chosen replaces the measured one here, and its beat counts as clear.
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

- **No assumptions about the hour** (REC-006, D-088). Without history, Home shows a varied mix from what the user likes, has not heard for a while and has never played.
- **The simple method** puts together how well an album suits the hour, liking and freshness. It works from the first play.
- **Suitable for the hour:** `fit = (1 − h) · neutral + h · habit`, where neutral is the same for all albums.
- Habit is similarity to each album played around that hour, where recent listening counts more. The albums are not averaged, because the average of jazz and metal is something the user never plays. The hours around now count gradually, across midnight too. There are no fixed periods.
- `h = n / (n + 20)`, where n is the number of album listens around that hour.
- **Liking** comes from the rating, favorites and listening. Without a rating it is estimated, `(Σ similarity · rating + k · the user's average) / (Σ similarity + k)`, and counts only a little. Similar sound does not mean equally good, and people mostly rate what they like.
- Freshness rises with the time since the album was last played. Some places are kept for albums the user knows (REC-007), and some for albums that are unrated or never played (REC-010), and albums that are nearly alike are spread out. These places are outside the scores, so that Home does not only repeat the user's habits.

**In Kvil:** `Suggestions.swift` chooses the row. The numbers are starting points.
- `score = 0.45 · fit + 0.25 · liking + 0.2 · freshness + 0.1 · chance`. Chance is drawn from a seed, so the same history, moment and seed give the same row.
- A listen counts fully at the same time of day, half at an hour and a half away, and almost nothing after four hours. It counts half as much after 90 days, and half if Home suggested the album.
- `fit` is the rank of an album among all, by the sum of its closeness to each album played around the hour.
- Of 20 albums, 12 are chosen by score, 4 are known but not heard for 30 days, and 4 have never been heard. An album close to one already chosen waits. There is at most one album by each artist.
- An early stop has `firstIndex` 0, ends during the first or second song of at least four, and was not interrupted. It counts `m / (m + 10)`, where m is the number of albums heard since.
- Plays from before listens were recorded count too. Songs of the same album within an hour of each other are one listen.
- "Suggest less often" multiplies the score by 0.3, and keeps the album out of the 8 other places.

`HomeSuggestions.swift` shows the row.
- **When it changes:** the row is chosen when Kvil starts, and again when Home has been out of sight for an hour: another page was open, or the window was closed or covered, or the display slept. Otherwise it stays as it is.
- Albums that are hidden by a filter, are gone or belong to an artist never to be recommended leave the row at once. "Suggest Less Often" does the same. A menu beside the heading lists these albums, and choosing one undoes it.
- If the row is not full, because the library was small or still being read, albums that arrive later go to its end.
- **Seen** (REC-012): at least half of the picture was on the screen for two seconds while Home was open. An album further along the row that nobody scrolled to is not seen. Each album counts once a day.
- **Rest:** after five such days without being played, from anywhere, an album rests for 21 days. Then the count starts again. Opening the album's page does not count as playing.

### Signals
| Signal | Meaning |
|---|---|
| A rating or a favorite | How much the user likes the album. |
| An album played through | Counts for the album, and for music like it around that hour. |
| An album stopped during the first or second song, and never opened again | Counts against the album (REC-015). |
| An album stopped early, but opened again later | Does not count against it. |
| "Suggest less often" | Counts clearly against the album (REC-011). |
| Shown often in Home and never chosen | The album rests for a while. This is not dislike (REC-012), and the network does not learn it as dislike either. |

"Never" can only be known with time. An early stop therefore counts little at first, and more as the user keeps listening to other music without returning to the album. How fast is not decided.

**In Kvil:** the player tells about each listen (`Listen.swift`), from the start of an album until the user goes on to something else. The library keeps when it began, how it was started, the song it was at last, how many songs played to their end, and how it ended:

| `ending` | Meaning |
|---|---|
| `finished` | The music went past the last song by itself. |
| `left` | The user chose another album, or skipped past the last song. |
| `interrupted` | Not the user's choice in Kvil: the output or the files disappeared, or something else took over. |
| none | It is not over, or Kvil was closed first. |

- Other songs of the same album, a pause and turning a record belong to the same listen. Going on with an album that had stopped is a new one (`continued`), so an album that is resumed the next day has been opened again.
- "Opened again" means played again. Looking at the album's page is not recorded.
- An interruption says nothing about the album.
- It is saved at every change, stays on the Mac, and disappears with the file's place in the library.
- The library also keeps which albums the user has seen in the row (`suggestions_seen`). A listen that began there has `home` as its start: played or queued from the row, or played on the page that was opened from it. A queued album loses this if Kvil is closed before its turn. An album that the user found without Home says more than one that Home suggested. Otherwise Home would learn from itself.

### The network
A small neural network can find patterns that nobody has written down, such as weekends that differ from weekdays (REC-016). It has one hidden layer and about 70 numbers, and is written in Swift.

`score = (1 − w) · simple method + w · network`

- **It sees** about ten values: the measurements of the sound combined into about five, the hour, weekday or weekend, liking, and the time since the album was last played. It never sees which album or artist it is.
- **`w` starts at 0.** Each time the network is trained, different values of `w` are tried on recent listening that it was not trained on. The value that predicts that listening best is the target, scaled by `n / (n + k)`, where n is the number of album listens it was tried on.
- **`w` moves in small steps,** goes down when the network guesses worse, and never reaches 1.
- **To find faults:** the same history gives the same network, and both scores and `w` can be read.

**Against overfitting.** The history is small, and a network can memorise it instead of learning from it.
- The network learns corrections to the simple method, and is held towards zero, which means no correction.
- Several networks, each trained on a different part of the history, are averaged.
- An album listened to counts once, not once for each song.
- It is tried on later listening than it was trained on. Albums that it was trained on, and albums that are new to it, are counted apart.
- The listening that chooses `w` is not the listening that confirms it. A gain that can be chance counts as none.

### How to describe it
Decided by the user (2026-12-28), for user documentation and anything that presents Kvil. Many people are wary of the word "AI".
- Say that it is machine learning, and not AI as people know it: no chatbot, nothing generated, no online service.
- Say that it learns on the Mac, from that person's listening only, and that the listening never leaves the Mac.
- Say that it is small and does not use much of the computer's power. Measure this first, and give the numbers.

## The tests of Home
A test where the user judged albums for four times of day was prepared and cancelled (2026-12-28). It would have made one person's habits and culture the default for everyone.

Automatic tests use made-up listeners instead:
- Two listeners with opposite habits get opposite suggestions at the same hour.
- Without history, the hour changes nothing.
- `w` rises for a listener with clear habits that the simple method misses, stays near 0 for one without habits, and falls and recovers for one who changes habits.
- When the hours of the history are mixed at random, the gain from the hour disappears.
- An album stopped early and never opened again falls, and rises again when it is opened.

These tests decide `k`, the steps and the highest `w`. Made-up listeners are simpler than real ones, so the method is also tried on the user's own history when there is enough of it: does it predict what was played?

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
