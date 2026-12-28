# Search subsystem specification

Refer to SRCH-001 to SRCH-017 of `../SPECIFICATION.md`, D-085 and D-086. The documentation for users is `../Docs/Search.md`, and MUST be kept in step with this file.

**Status:** decided, not built, apart from the points in TBD-024. Until it is built, search works as in D-026 and D-043.

## Places
- Search is a section, with three levels: the top (field, history, saved searches), the results, and what is opened from them.
- The field in the toolbar is a shortcut. Typing shows suggestions over the page, without leaving it. Choosing one goes to Search, with the results below what is opened. Return goes to the results.
- Choosing another section clears the search. The history keeps it.

## Syntax
- A search is a list of terms, separated by spaces. Every term MUST match.
- A term is a word, a phrase in quotation marks, a regular expression between slashes, or `operator:value`. A minus in front excludes it. There is no plus.
- A value is text, several texts separated by commas (any of them), a phrase, a regular expression, a number, a range `a-b` with both ends included, `>a` or `<a`.
- No number is negative, so a range never needs another form.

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
- Tracks that match are listed under Tracks. Choosing one opens its album (SRCH-004).

## The dynamics score
`true peak − mean loudness of the loudest fifth of the track`, from the true peak and the counts of 0.4-second blocks in `measurements`. No file is read again.

- Compared with a calculation of the usual DR value for 40 tracks (2026-12-28), after a constant of −0.44: 27 within 1, 39 within 2, on average 0.8 apart, at most 2.3. Correlation 0.93. LRA has 0.43, so it says something else.
- It uses true peak and K-weighted loudness, where DR uses sample peak and plain RMS over 3 seconds. The interface MUST NOT call it DR.

## Later
Saved searches may define moods for the recommendations in Home. That is decided with the user when Home is designed. The search engine SHOULD therefore be able to give the set of matching albums without a view.
