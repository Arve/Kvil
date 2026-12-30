# Mixtapes, mixes and syncing

**Requirements:** QUE-004, NORM-031, NORM-033, SRCH-023, MIX-001 to MIX-005 and SYNC-001 to SYNC-003 in `../SPECIFICATION.md`. Not started. This file holds what is not decided: the open questions (TBD-027, TBD-028), and ideas from the discussion on 2026-12-30. Nothing under "Ideas" is a requirement.

## Words
- **Mixtape:** tracks that the user has put together by hand.
- **Mix:** tracks that Kvil finds from a search, for example for a run. Whether this is a kind of mixtape or something else is open. "Mix" is a working name.

## Open questions
- Does a mixtape have a length, like the C30, C45, C60 and C90 tapes the user used to record on? Is it a limit, or a choice?
- What is the deliberate friction in QUE-004? Which steps are slow on purpose?
- Is a mix fixed when it is made, or does it change? `sort:suggested` changes from day to day, so a search with it does not give the same tracks tomorrow.
- What is "energy"? Which measurements, and does it agree with what people hear?
- `limit:`: what happens to a track that does not fit, and does it work for albums?
- Syncing: which players and phones, what is copied, and what happens to tracks that are no longer in the mix?
- Lossless files take much space on a phone. Kvil has no conversion, and it is not decided whether it should.

## Ideas, not decided
**Mixtapes**
- Two sides, and a track cannot cross from one side to the other. The time left on the side is shown.
- The friction is in making the tape, not in playing it. A finished mixtape plays like an album.
- A search can give a first draft that the user then works on.

**Mixes**
- A mix is a saved search with a length. "Save as Mixtape" keeps it as it is that day.
- A few ready-made mixes for activities, so that nobody has to write a search.
- `energy:` is tried first as a search operator, from hardness, busyness and tempo. Loudness is left out, because it mostly tells how a record was mastered. The user judges the result by ear, as with similarity.

**`limit:`**
- Written like `length:`, for example `limit:1h30m` or `limit:90m`. The user's example was `limit:1h30`, which `length:` does not accept today.
- The limit is never exceeded. A track that does not fit is skipped, and the next that fits is taken.
- The same song on several releases is taken only once.

**Syncing**
- Kvil shows what will be copied and removed before it starts.
- For each mix, the user chooses whether the next sync renews it or leaves it.
- Kvil only removes files that it put there itself.
- A player that shows up as a disk comes first. It needs no app on the other side.
