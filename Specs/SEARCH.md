# Search subsystem specification

Refer to SRCH-001 to SRCH-022 of `../SPECIFICATION.md`, D-085, D-086 and D-087. The documentation for users is `../Documentation/User/Search.md`, and MUST be kept in step with this file.

**Status:** built.

## Places
- Search is a section, with three levels: the top (field, history, saved searches), the results, and what is opened from them.
- The field in the toolbar is a shortcut. Typing shows suggestions over the page, without leaving it. Choosing one goes to Search, with the results below what is opened. Return goes to the results.
- Choosing another section clears the search. The history keeps it.
- The results are a route (`Route.results`), so going back and reopening Kvil (UI-033) work as for other pages. The text in the field follows the open page.
- The field in Search shows results while the user types. They become a level of their own when Return is pressed or something is opened.
- The history holds ten searches, saved at Return or when something found is opened, not for every letter. It is kept in the preferences of the app (`SearchHistory`).
- macOS sends an ordinary search right after a suggestion is chosen, and empties the field when it loses the focus. Kvil ignores both (`AppSession.search`, `Browser.leaveSearchField`).

## Syntax
- A search is a list of terms, separated by spaces. Every term MUST match.
- A term is a word, a phrase in quotation marks, a regular expression between slashes, or `operator:value`. A minus in front excludes it. There is no plus.
- A value is text, several texts separated by commas (any of them), a phrase, a regular expression, a number, a range `a-b` with both ends included, `>a`, `<a`, `>=a` or `<=a`. `=>` and `=<` mean the same as the last two.
- Only `peak` has negative numbers. The first minus belongs to the number, so `-3--1` is from −3 to −1.
- `sort:value` orders the results. `.asc` or `.desc` after it chooses the direction. The direction without it is in `../Documentation/User/Search.md`: `dynamics` is highest first, decided by the user. What lacks the value comes last in both directions. An artist or a genre has the place of the first of its albums. An album has the median of its tracks, except where the table below says otherwise.
- `kind:` limits the results to artists, albums, tracks or genres.
- What is not finished, such as `genre:` or `bpm:>`, is left out while the user types. A value that cannot be understood, such as `bpm:fast`, is reported.
- Loose signs, as in "this & that", are not words, unless the search has nothing else.
- An operator that Kvil does not know is ordinary text. Operators have English names in every language.

## Operators
| Operator | Source | An album matches when |
|---|---|---|
| `artist`, `album`, `genre`, `year` | Tags, with the user's corrections | The album's own value matches |
| `title`, `format`, `length` | Tags and file | At least half of its tracks match |
| `rating`, `favorite`, `language`, `played`, `added` | The user | The album's own value matches |
| `bpm`, `range`, `bass`, `brightness`, `hardness`, `busyness` | Full pass | At least half of its tracks match |
| `dynamics` | Full pass | The average of its tracks matches |
| `il`, `attenuation` | Full pass | Its loudest track matches (as NORM-011) |
| `peak` | Full pass | Its highest track matches |

- `length` is in whole seconds, as it is shown. It is written `45s`, `4m`, `1h`, `4m30s`, `4:30` or `1:02:03`. A number without a unit is in minutes, but in a range it takes the unit of the other number (`3-5m`). One length without seconds is matched to the nearest minute, and others to the second.
- `il` is Integrated Loudness without its minus, so a higher number is quieter.
- `peak` is Maximum True Peak in dBTP, with its minus, because it can be on either side of 0. It is already in `measurements`.
- `attenuation` is the difference between the album and the user's target (NORM-012), never below 0. It follows the target, but not the mode of normalization or the protection against overs.
- `bass`, `brightness`, `hardness` and `busyness` go from 0 to 100: the share of the library with a lower value.
- `hardness` ranks the sum of three ranks, for `attack`, `punch` and `flux`.
- `year` is the original year if it is known (META-017), otherwise that of the release.
- `played` and `added` are ages: `30d`, `6w`, `3m`, `1y`, or `never` for `played`. An age without `>` or `<` means within that time.
- On an album with several genres, a track is matched by its own.
- `bpm` is 0 without a clear beat, so `bpm:0` finds that music, and `bpm:<73` leaves it out. A beat is clear when `Sound.beat` is at least 0.15. Below that are 53 % of the classical tracks in the test library, and 10 % of pop and rock. A tempo that the user has chosen counts in any case (META-032).
- What lacks a value never matches it, and a minus does not leave it out. A minus leaves out exactly the albums that the operator finds without it. The results say when matches were left out for this reason.
- Tracks that match are listed under Tracks. Choosing one opens its album (SRCH-004).

## Presentation
- Without `kind`: the page with the best match, tracks, albums and artists. With `sort`, each group is sorted by itself, and there is no best match. There is none for a search without words either, because nothing makes one result better than another.
- With `kind`: one kind only, sorted or not, and at most 1,000. The user can switch between a list and a view with album art. It starts with album art, and the last choice is remembered. The list has small album art. Both show the values that were searched for or sorted by.

## Copying
- "Copy top [n] results" is at the top of the results, and Copy Search Results (⇧⌘C) in the Edit menu does the same (SRCH-022). The number is from 1 to 1,000, 100 at first, and is kept in the preferences of the app.
- Copy All, and Copy All Search Results (⌥⇧⌘C) in the Edit menu, run the search once more without the limits of the page. The table is made off the main thread.
- The table is plain text, with tabs between the columns and a row of headings. The values are those that the page shows, under the names of their operators. Artists and genres have none, but their number of albums.
- Without `kind`, tracks, albums and artists are a table each, with an empty line between them, and the number counts for each.
- Measured values have two decimals, also those that the page shows with one or none. Decimals have a point in every region (UI-042). Thousands are not grouped, because a spreadsheet does not read a number with a space in it.
- Tabs and line breaks in tags become spaces.

## Saved searches
- They are kept in the library database, in `saved_searches`, and sorted by name. Two names that differ only in case, accents or punctuation are the same name.
- A search that does not work cannot be saved.
- `saved:name` joins the search as if it were written there in brackets, so its words, operators and tracks count together with the rest. With a comma or a minus, each saved search is judged by itself, by the same rule of half the tracks.
- Its `sort` and `kind` are used if it is the only one included, and the search has none of its own.
- The names in other saved searches are changed when a saved search is renamed. One that includes itself, directly or through others, is refused.
- A name that is not finished, such as `saved:lat`, is left out while the user types, if a saved search begins with it.
- The sidebar highlights the saved search whose results are open, until another search is opened with Return.
- macOS closes the pages of a `NavigationStack` when another row of the sidebar is highlighted, also when Kvil does that itself. `AppSession.openPages` opens them again.

## The suggested order
`sort:suggested` (SRCH-021) is in `SuggestedOrder.swift`. Nothing is stored: the order follows from the day, the albums, and what the library knows about them.

- Each album has a random number, made from its ID and the week. The week of an album begins on its own day, so a seventh of them get a new number each day. The day begins at 04:00.
- The place is `−ln(random) / weight`, lowest first. An album with twice the weight comes near the top about twice as often.
- `weight = stars · favorite · freshness`. Stars: 0.25, 0.5, 1, 1.5 and 2, and 1 without a rating. Favorite: 1.5. Freshness: 0.25 just after listening, 1 after 30 days, 1.5 after a year, and 1 if never played in Kvil.
- Only listening before the day began counts. Ratings and favorites count at once.
- An artist does not come again within four places, unless too few others are near.
- Tracks have numbers of their own, with the weight of their album. Artists and genres have the place of the first of their albums.
- It has no direction, and no number is shown for it.
- Tried with a search that finds 158 albums, over four weeks: on average 8 of the first ten were there the day before, and 54 albums were among the first ten at some time.
- When a search is saved, "Vary the order" writes it in the text, so that nothing is hidden. It is on from the start if the search has only operators, no `sort`, and no `saved`.

## The dynamics score
`true peak − mean loudness of the loudest fifth of the track`, from the true peak and the counts of 0.4-second blocks in `measurements`. No file is read again.

- Compared with a calculation of the usual DR value for 40 tracks (2026-12-28), after a constant of −0.44: 27 within 1, 39 within 2, on average 0.8 apart, at most 2.3. Correlation 0.93. LRA has 0.43, so it says something else.
- It uses true peak and K-weighted loudness, where DR uses sample peak and plain RMS over 3 seconds. The interface MUST NOT call it DR.

## Speed
Measurements are read when a search first needs them, and again when something has been measured (`Library.searchMeasurements`). With 12,000 tracks that takes 0.4 seconds, and later searches 0.03 (2026-12-28, M1).

## Later
- The recommendations in Home choose by themselves, and are kept apart from saved searches for now, though they MAY use the same engine with operators that are not shown, such as the time of day (D-087). Exempt artists (REC-014) are left out there, not in searches. The search engine SHOULD be able to give the set of matching albums without a view.
