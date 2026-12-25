# UPnP / WiiM subsystem specification

Refer to section 7 of `../SPECIFICATION.md`.

Key invariants:
- Implement both UPnP Media Server and Control Point.
- Discover WiiM devices using Bonjour.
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

Musica uses WiiM's playlist service to play (D-058), UPnP for pause, seek, stop and position, and the HTTP API for status and volume (D-054).

## How it behaves
- The WiiM reports changes, and Musica also asks once a second (D-059). Seeking is in whole seconds.
- The device changes tracks by itself, within the playlist that Musica gave it. A stop between tracks counts only after 2.5 seconds.
- Files that cannot be read are left out of the playlist and reported when their turn comes.
- The playlist service counts tracks from 1. Adding albums to a playlist (`AppendTracksInQueue`) is not confirmed on a real device.
- AAC files can glitch between tracks on a WiiM Amp Ultra, although their gapless information is in the file. FLAC, ALAC, AIFF, WAV and MP3 are gapless. Musica does not convert files, so it cannot repair this.
- If three tracks in a row do not start, Musica stops.
- Pausing for so long that the device lets go of the track is not a stop. Play then loads it again at the same place.
- If the device repeats the playlist, Musica stops it (QUE-002). Not handled: a WiiM set to repeat one track. Musica does not change the repeat setting of the device.

## Finding faults
What the device reports, and every file it fetches, is in the log of this Mac, without names of music:
`/usr/bin/log show --last 1h --predicate 'subsystem == "local.musica.app" AND category == "wiim"'`

## Testing
`Scripts/wiim-check.py` is run by a human. It only reads, and leaves out private values.

Automated tests use fakes or recorded responses only. A human runs checks on real WiiM devices and reports results (TEST-001, TEST-002).
