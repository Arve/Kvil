# UI subsystem specification

Refer to sections 3 and 11 of `../SPECIFICATION.md`.

Key invariants:
- Focused album listening is the primary experience.
- Playlists and random queues are not promoted as the default.
- Album artwork, recently played and genre browsing are supported.
- Now Playing can fill the application window and supports native fullscreen.
- Fullscreen Now Playing prevents sleep/screensaver activation while active, unless turned off in preferences.
- The album page, bottom bar and Home follow `Mockups/p4a-apple-music.png` and `Mockups/p4a-apple-music-home-view.png`, but the sidebar does not (UI-029, UI-030).
- The bottom bar floats over the content, which can scroll clear of it. Each page has its own bar, because macOS draws opened pages on top of anything floating over the navigation stack.
- Now Playing follows `Mockups/p4a-now-playing.png` (UI-026, UI-027). The vinyl record takes the place of the cover, unless the user prefers the cover (VIN-013, UI-010).
- The large controls are always one row (UI-027). In a small window the gaps and the volume get smaller.
- Tooltips (UI-049): in SwiftUI the tooltip of a whole row replaces those of the buttons in it. So the path is on the rest of the row, not on the row itself. The delay is `NSInitialToolTipDelay`, which `AppDelegate` registers for Kvil only. Apple does not document it. Without it, the delay is 1.5 seconds.
- Music Folders shows a folder tree with an Overview for scanning, suggestions and unreadable files. A folder without tracks of its own shows the albums below it.
- A list reports only changes of its choice, so `onChosenRowClick` watches for clicks on the section that is already chosen (UI-047). It leaves the click to the list.
- Search is described in `SEARCH.md`.
- Pages reload on `LibraryModel.revision`, not on the snapshot, because a correction can leave all counts the same.
- Find Missing Album Art is in the menus of albums and folders (META-024). Progress and the result are an overlay at the bottom of the sidebar, so they cannot change the size of the page. One album is looked up at a time, and three failures in a row count as a service that cannot be reached. The result says which service failed and how, with the HTTP status or the error code from macOS. A service is asked at most once a second. HTTP 503 or 429 is a deliberate refusal, even when Kvil did not cause it, so Kvil leaves that service alone for a while (META-030). The result says how many albums were not searched. For a single album it also says why nothing was found. MusicBrainz names the limit in `X-RateLimit-Who` (`global`, `search-shed`), or in `X-RateLimit-Zone`, which tells whether it is busy for everyone or limits Kvil.
- IDs are tried before names (META-029): the release in the tags at the Cover Art Archive, then each CD at MusicBrainz (`/ws/2/discid`), and then a search. The CDs of an album must belong to one album at MusicBrainz.
- Several albums are searched in rounds (META-030): releases in the tags and CDs that MusicBrainz has told about before, then the other CDs, then names. An album goes to its next round only if nothing was found, and no place is asked twice. Albums asked for during a search join the round they belong in.
- When MusicBrainz is busy, the rounds that need it wait, and releases in the tags go on. When the Cover Art Archive is busy, everything waits. The wait is 25 to 40 seconds, at random. After it, one album is tried. The sidebar shows the reason, the time of the next try and how many albums are left.
- What is left, and the waits, are in `AlbumArtQueue.json` beside the database, and Kvil goes on with them after a restart. Stop, or withdrawing the consent, deletes the file. A limit with a name that Kvil does not know counts as a limit on Kvil, and ends the search. So does MusicBrainz breaking off before the connection is secure, which is how it blocks an address.
- A match is clear (META-025) when the artist and title are the same, apart from case, punctuation and spaces, everything that matches is one album at MusicBrainz, and an edition of it has as many tracks. A single at MusicBrainz never counts for an album. A track that is a single in Kvil needs an artist and an album tag, and matches only a single. That may have more tracks, because the user can have one track of a CD single. If an album has the same artist and title, the match is not clear, because the track can be from either (`AlbumArtSearch.places`). Without an artist or a title the command is disabled, and says why.
- Save Album Art in Folders is in the overview of Music Folders and in the menu of folders (META-009). It first looks at what is saved already, and then asks once, with the number of albums that are left. What was saved is shown before the check for albums without album art, which takes minutes on a network drive. Progress and the result are at the bottom of the sidebar, like the search. The overview lists what was not saved, and albums without album art with what the last search answered.
