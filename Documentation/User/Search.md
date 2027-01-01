# Searching in Kvil

Search finds artists, albums and tracks in your own library. Nothing you search for leaves your Mac.

## Two ways to search
- **The field at the top of the window** is the quick way. Start typing on any page, and a short list shows the best matches. Choose one to open it, or press Return to see all results.
- **Search in the sidebar** opens the Search page. It has its own field, which shows the results while you type, your saved searches and your recent searches.

The back button takes you from an album to the results, and then to the top of Search. A click on Search in the sidebar always gives you a fresh Search page.

When you choose something else in the sidebar, the search is cleared. You find it again under your recent searches, if you pressed Return or opened something you found. To remove a recent search, right-click it. **Clear** removes all of them.

## Words
Type any part of a name. Upper and lower case do not matter.

| Search | Finds |
|---|---|
| `blue` | Everything with "blue" in the name of the artist, album or track |
| `blue miles` | Only what matches both words |
| `"kind of blue"` | These words, in this order |

Kvil remembers what you choose, and puts it higher the next time you search for the same thing.

Choosing a track opens its album.

## Operators
An operator searches in one kind of information. Write its name, a colon and what you are looking for, without a space: `genre:rock`.

**Everything you write has to match.** `bruce genre:rock` finds only rock that also matches "bruce".

| Write | Meaning |
|---|---|
| `genre:rock` | The genre has "rock" in it |
| `-genre:rock` | Leave out rock |
| `genre:rock,jazz` | Rock or jazz |
| `artist:"nick cave"` | Quotation marks keep words together |
| `bpm:73-113` | From 73 to 113, both included |
| `bpm:>113` | More than 113 |
| `bpm:<73` | Less than 73 |
| `bpm:>=113` | 113 or more. `=>` works too |
| `bpm:<=73` | 73 or less. `=<` works too |

### Sorting
`sort:` lists the results by a value, instead of the best match first.

| Search | Lists |
|---|---|
| `bass:>80 bpm:>90 sort:bass` | Fast music with a lot of bass, most bass first |
| `bass:>80 dynamics:<7 sort:dynamics.asc` | Bass-heavy, hard-mastered music, from the least to the most dynamic |
| `genre:jazz sort:year.asc` | Jazz, oldest first |

Each value has a usual order. Add `.asc` for the lowest value first, or `.desc` for the highest first, to choose yourself.

| Sort by | Usual order | The same as |
|---|---|---|
| `sort:dynamics` | Most dynamic first | `.desc` |
| `sort:range` | Largest difference between quiet and loud first | `.desc` |
| `sort:rating` | Most stars first | `.desc` |
| `sort:bass`, `sort:brightness`, `sort:hardness`, `sort:busyness` | Most first | `.desc` |
| `sort:attenuation` | Turned down the most first | `.desc` |
| `sort:peak` | Highest peak first | `.desc` |
| `sort:il` | Loudest first | `.asc` |
| `sort:bpm` | Slowest first | `.asc` |
| `sort:length` | Shortest first | `.asc` |
| `sort:year` | Newest first | `.desc` |
| `sort:added` | Latest added first | `.asc` |
| `sort:played` | Latest played first | `.asc` |
| `sort:artist`, `sort:album`, `sort:title` | A to Z | `.asc` |
| `sort:suggested` | A varied order, see below | – |

`added` and `played` tell how long ago something was, so the lowest value is the most recent. What has no value comes last, in both directions.

A sorted search shows the same groups as any other: tracks, albums and artists. Each group is sorted by itself.

### A varied order
`sort:suggested` puts the results in an order that is a little different from day to day, so that you find new things to play.

- The order is the same all day, also if you close Kvil. A new day begins at four in the morning.
- About a seventh of the albums get a new place each day, so the list changes slowly.
- Your favorites, albums with many stars, and music you have not heard for a long time come up more often. Albums with few stars, and those you played recently, come up less often. An album without stars is neither. Nothing is left out.
- An artist does not fill the top of the list, when there are others to choose from.
- What you play today counts from tomorrow. If you rate an album or make it a favorite, it can move at once.

When you save a search, **Vary the order** adds this for you. Take it away if you want the usual order.

### One kind of result
`kind:` shows only one kind: `kind:artist`, `kind:album`, `kind:track` or `kind:genre`. For example, `kind:album genre:rock sort:dynamics` lists rock albums, most dynamic first. You can switch between a view with album art and a list, and Kvil remembers which you used last. Both show the numbers you searched for or sorted by. The first 1,000 results are shown.

### Copy the results
**Copy top [100] results**, above the results, copies a list that you can paste into a spreadsheet or a text. Type another number if you want more or fewer, up to 1,000. Kvil remembers it for your next search. **Copy Search Results** in the Edit menu (⇧⌘C) does the same.

- **Copy All** copies everything that was found, also what Kvil does not show, such as every track in your library. In the Edit menu it is **Copy All Search Results** (⌥⇧⌘C).
- The list has the numbers you searched for or sorted by, each in a column of its own. `kind:album genre:rock sort:dynamics` gives album, artist and dynamics.
- Without `kind:`, you get one list each for tracks, albums and artists, with up to 50 of each. Copy All has no such limit.
- Measured values are copied with two decimals, which is more precise than what Kvil shows. Decimals are written with a point. If your spreadsheet expects a comma, it may misread them.

### From the tags in your files
| Operator | Searches in | Example |
|---|---|---|
| `artist:` | Artist | `artist:cohen` |
| `album:` | Album title | `album:live` |
| `title:` | Track title | `title:rain` |
| `genre:` | Genre | `genre:ambient` |
| `year:` | Year. If Kvil knows when the music first came out, that year counts | `year:1970-1979` |
| `format:` | File format, or `lossless` | `format:flac` |

### From you
| Operator | Searches in | Example |
|---|---|---|
| `rating:` | Your stars, or `none` | `rating:4-5` |
| `favorite:` | Your favorite albums, `yes` or `no` | `favorite:yes` |
| `language:` | The language you have set | `language:norwegian` |
| `played:` | How long since the album was played, or `never` | `played:>1y` |
| `added:` | How long the album has been in the library | `added:<30d` |

Write time as days (`30d`), weeks (`6w`), months (`3m`) or years (`1y`). `played:>1y` means more than a year ago, and `added:30d` means within the last 30 days.

### Measured by Kvil
Kvil measures your music in the background. New music can be found this way once it has been measured.

| Operator | Tells you | Example |
|---|---|---|
| `bpm:` | Tempo, in beats per minute. `bpm:0` finds music without a clear beat | `bpm:73-113` |
| `length:` | Length of the track | `length:>4m30s` |
| `dynamics:` | How much punch the mastering has left. Most music is between 7 and 14 | `dynamics:>12` |
| `range:` | The difference between quiet and loud passages, in LU | `range:>10` |
| `il:` | Loudness in LUFS, written without the minus. **A higher number is quieter** | `il:>15` |
| `peak:` | The highest true peak in dBTP, written **with** the minus. Above 0, the music can overload the converter in your DAC | `peak:<-1` |
| `attenuation:` | How many dB Kvil turns the album down to reach your target loudness | `attenuation:>6` |
| `bass:` | How much bass, from 0 to 100 | `bass:>80` |
| `brightness:` | From dark (0) to bright (100) | `brightness:<20` |
| `hardness:` | From soft (0) to hard (100) hits | `hardness:<30` |
| `busyness:` | From few (0) to many (100) notes and hits | `busyness:>70` |

The last four compare a track with the rest of your library: `bass:>80` finds tracks with more bass than 80 % of your music.

`peak:-3--1` finds peaks from −3 to −1, and `peak:>0` those above 0.

Write lengths as seconds (`45s`), minutes (`4m`), hours (`1h`) or as in the track list (`4:30`). `length:>1m` means longer than a minute, and `length:3m-5m` means from three to five minutes. `length:4m` means about four minutes, and `length:4:30` means exactly that. A number without a unit is in minutes. In `played:` and `added:`, `m` means months instead.

## When a whole album matches
Some information, such as tempo, belongs to a single track. An album is found when at least half of its tracks match. Other tracks that match are listed under Tracks. A minus leaves out exactly the albums that would be found without it.

For `il:` and `attenuation:`, the loudest track counts for the whole album. For `peak:`, it is the track with the highest peak. For `dynamics:`, it is the average of the tracks.

## When something is missing
Kvil never guesses. An album without a genre is not found with `genre:rock`, even if it is rock. It is not left out by `-genre:rock` either. The results tell you when matches are missing for this reason.

## What the measurements can and cannot tell
- **Tempo** can be measured as half or double what you would tap along to. A ballad at 70 can be found at 140. Slow music with many quick notes is given the faster tempo, which can be two or three times what you tap. Music without a clear beat has the value 0, so `bpm:0` finds it.
- **Several tempos can be right.** In 6/8 and other music in threes, some count the beat and others the quick notes, so one person's 47 is another's 142. If you do not agree with Kvil, choose **Edit Info…** in the menu of the track. **Choose** lists other tempos that fit the music, and you can also type your own. Searches, similar albums and the moving pictures follow your choice. Your files are not changed.
- **Tempo has decimals**, but the results show whole numbers. `bpm:126` finds everything that is shown as 126. In a range, the decimals count: a track at 128.3 is shown as 128, but `bpm:124-128` does not find it, and `bpm:124-129` does. Tempo is measured in steps of about half a beat per minute, so search for `bpm:125-126` instead of `bpm:125.5`.
- **Dynamics** resembles the score of the Dynamic Range Database, but it is not the same, and the numbers can differ by a point or two. It tells how hard the music was compressed when it was mastered, not how varied it is. Recordings from vinyl, and files such as MP3, can get too high a score.
- **Tempo is not mood.** Slow music can be intense. For calm music, try `hardness:<30 busyness:<30`.

## Saved searches
Click **Save…** beside the field on the Search page, and give the search a name. Saved searches are at the top of Search and in the sidebar. The results follow your library: new albums that match appear by themselves.

To change or delete a saved search, right-click it. **Edit…** is also beside the field when a saved search is open. If you change the text in the field instead, the saved search stays as it was.

### Use a saved search in another
`saved:` includes a saved search. It counts as if you had written it out.

| Search | Finds |
|---|---|
| `saved:"late night" genre:jazz` | Jazz that also fits your search "Late night" |
| `saved:"late night","steady rock"` | What fits either of them |
| `-saved:"late night"` | Everything but what fits "Late night" |

- You can use `saved:` in saved searches too. They follow when you change or rename the one they include. If you delete it, they stop working, and Kvil tells you which before you delete. They work again if you save a search with the same name.
- A `sort:` or `kind:` in the saved search is used too, unless you write your own or include several.

Some to start with:

| Name | Search |
|---|---|
| Steady rock | `bpm:73-113 genre:rock` |
| Late night | `hardness:<30 busyness:<30` |
| Forgotten favorites | `favorite:yes played:>1y` |
| Jazz I have not heard | `genre:jazz played:never` |
| New this month | `added:<30d` |

## Regular expressions
If you know regular expressions, write one between slashes, alone or after an operator. Kvil uses Swift's syntax, and upper and lower case do not matter.

| Search | Finds |
|---|---|
| `/^the /` | Names that start with "The" |
| `title:/\bpart (one\|two)\b/` | Track titles with "part one" or "part two" |

## If you find nothing
- If Kvil says that it does not understand a value, check the last thing you wrote after a colon, such as `bpm:fast`.
- Check that there is no space after the colon.
- Take away one part at a time. Everything has to match.
- Check whether the information exists: many files have no genre or year.
