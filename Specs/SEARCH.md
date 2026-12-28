# Search subsystem specification

Refer to SRCH-001 to SRCH-019 of `../SPECIFICATION.md`, D-085 and D-086. The documentation for users is `../Documentation/User/Search.md`, and MUST be kept in step with this file.

**Status:** the places are built. Operators, sorting and saved searches are not. Open points are in TBD-024.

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
- A value is text, several texts separated by commas (any of them), a phrase, a regular expression, a number, a range `a-b` with both ends included, `>a` or `<a`.
- No number is negative, so a range never needs another form.
- `sort:value` orders the results. `.asc` or `.desc` after it chooses the direction. The direction without it is in `../Documentation/User/Search.md`: `dynamics` is highest first, decided by the user. What lacks the value comes last in both directions.
- `kind:` limits the results to artists, albums, tracks or genres.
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

- `il` is Integrated Loudness without its minus, so a higher number is quieter.
- `attenuation` is the difference between the album and the user's target (NORM-012), never below 0. It follows the target, but not the mode of normalization or the protection against overs.
- `bass`, `brightness`, `hardness` and `busyness` go from 0 to 100: the share of the library with a lower value.
- `played` and `added` are ages: `30d`, `6w`, `3m`, `1y`, or `never` for `played`.
- `bpm` is 0 without a clear beat, so `bpm:0` finds that music, and `bpm:<73` leaves it out. What counts as clear is chosen when operators are built.
- What lacks a value never matches it, and a minus does not leave it out. The results say when matches were left out for this reason.
- Tracks that match are listed under Tracks. Choosing one opens its album (SRCH-004).

## Presentation
- Without `kind`: the page with the best match, tracks, albums and artists. With `sort`, each group is sorted by itself, and there is no best match.
- With `kind`: one kind only, sorted or not. The user can switch between a list and a view with album art. The list has small album art, and MAY show the values that were searched for or sorted by.

## The dynamics score
`true peak − mean loudness of the loudest fifth of the track`, from the true peak and the counts of 0.4-second blocks in `measurements`. No file is read again.

- Compared with a calculation of the usual DR value for 40 tracks (2026-12-28), after a constant of −0.44: 27 within 1, 39 within 2, on average 0.8 apart, at most 2.3. Correlation 0.93. LRA has 0.43, so it says something else.
- It uses true peak and K-weighted loudness, where DR uses sample peak and plain RMS over 3 seconds. The interface MUST NOT call it DR.

## Later
Saved searches may define moods for the recommendations in Home. That is decided with the user when Home is designed. The search engine SHOULD therefore be able to give the set of matching albums without a view.
