# UPnP / WiiM subsystem specification

Refer to section 7 of `../SPECIFICATION.md`.

Key invariants:
- Implement both UPnP Media Server and Control Point.
- Discover WiiM devices using Bonjour, and only on known networks or on request (WIIM-030, D-066).
- The Media Server is off unless turned on for the network, and lets a device browse only after the user has allowed it, also a WiiM (SRV-002, SRV-003).
- The Media Server stops when the last window closes, unless the user has chosen to keep it running (SRV-001, D-092). It is paused then: nothing is answered, and the choice for the network is kept.
- The Media Server answers only devices on the shared networks themselves, and only requests whose `Host` field is missing or names the address they came to (D-069, D-091).
- No simultaneous renderer playback or grouping in the initial scope.
- Do not transcode.
- Preserve source format when supported.
- Synchronise playback state.
- Read renderer volume on transitions and poll during playback.
- Enforce configurable per-device maximum volume.
- Do not assume custom R128 or ReplayGain metadata is supported by WiiM.

## Community WiiM APIs (WIIM-017)
Candidate sources, not yet evaluated or approved as dependencies:
- [cvdlinden/wiim-httpapi](https://github.com/cvdlinden/wiim-httpapi): OpenAPI description of the HTTP API; marked work in progress.
- [pywiim](https://pypi.org/project/pywiim/): Python library combining the device API and UPnP; reference only.
- [wiim-cli](https://pkg.go.dev/github.com/zzwong/wiim-cli): Go tool with an API reference.

Coverage of the WiiM Ultra and Amp Ultra is unconfirmed. Check it before relying on an endpoint.

Kvil uses WiiM's playlist service to play (D-058), UPnP for pause, seek, stop and position, and the HTTP API for status and volume (D-054).

## How it behaves
- The WiiM reports changes, and Kvil also asks once a second (D-059). Seeking is in whole seconds.
- The device changes tracks by itself, within the playlist that Kvil gave it. A stop between tracks counts only after 2.5 seconds, except after the last track of a playlist that the device let nobody add to.
- Files that cannot be read are left out of the playlist and reported when their turn comes.
- The playlist service counts tracks from 1. A WiiM Amp Ultra refused an album added to its playlist (`AppendTracksInQueue`, 2026-12-25). The format it wants is not known, so a queued album starts from a new playlist, with a gap. The user accepts this (2027-01-01). The log now has the reason that the device gives.
- AAC files can glitch between tracks on a WiiM Amp Ultra, although their gapless information is in the file. FLAC, ALAC, AIFF, WAV and MP3 are gapless. Kvil does not convert files, so it cannot repair this.
- When a WiiM is lost, Kvil checks whether this Mac still has the network address it reached the device from. That decides between "stopped responding" and "This Mac lost its network connection" (D-061). If the Mac has been on another network for two seconds, the WiiM is let go at once, also while paused.
- Kvil's servers for files and for the library each take at most 48 connections, 12 from one device. The rest are hung up on before anything is read. An answer that is not a file must be received within 30 seconds. Files have no limit, because a paused player stops reading.
- When the system ends a server, it is started again: the one for files within a second or so while a WiiM is in use, on the same port if possible, and the one for the library after 5, 30 and then every 60 seconds.
- The playlist service of a WiiM can get stuck while the device answers all other questions (seen once, 2026-12-28, on Play right after Kvil was quit and opened again). A play command without an answer is not sent twice, and a playlist without an answer is offered again unchanged. Kvil goes on lending the files, and gives up after 40 seconds without calling the device lost. The log then tells what the device held: `no reply to`.
- A WiiM Amp Ultra plays 352.8 and 384 kHz, resampled to 192 kHz inside, but not 705.6 or 768 kHz. Kvil leaves out files above 384 kHz (D-062).
- If three tracks in a row do not start, Kvil stops.
- Pausing for so long that the device lets go of the track is not a stop. Play then loads it again at the same place.
- If the device repeats the playlist, Kvil stops it (QUE-002). Not handled: a WiiM set to repeat one track. Kvil does not change the repeat setting of the device.

## Browsing the library (WIIM-001, SRV-004)
- `ServerDescription` answers the questions, `ServedLibrary` is what it may know, and `LibraryShelf` in `KvilUI` is the library behind it. There is nothing in `ServedLibrary` to change the library with.
- The lists are those of Kvil's own pages: Artists, Albums, Genres, Favorites and Recently Added, after the filters for lossy music and singles. Favorites has artists first. Copies of a track are listed once (PLAY-005).
- The number of an entry is its place, such as `artists/a5/12/345`. It never holds a name.
- At most 200 entries are sent at a time. `TotalMatches` tells how many there are. Searching and sorting are not offered.
- `UpdateID` changes with the library. A device that is not allowed always gets 1, because the number tells that something has changed.
- Tracks are at `/track/<album>/<track>.<ending>` and album art at `/cover/<album>.jpg`. The addresses hold numbers and never a path. They stop working when Kvil is started again, because the port changes. After a pause the port is the same, if possible.
- Names are cut after 500 characters, and characters that XML cannot hold are left out.
- What a device plays this way is played by the device itself. It does not count as listening, is not normalized, and does not keep the Mac awake.

## Finding faults
Searches and requests to the media server are logged under the category `server`, without addresses. Requests are logged by kind, never with what they asked for.
What the device reports, and every file it fetches, is in the log of this Mac, without names of music:
`/usr/bin/log show --last 1h --predicate 'subsystem == "io.github.arve.kvil" AND category == "wiim"'`

## Testing
`Scripts/wiim-check.py` is run by a human. It only reads, and leaves out private values.

Automated tests use fakes or recorded responses only. A human runs checks on real WiiM devices and reports results (TEST-001, TEST-002).
