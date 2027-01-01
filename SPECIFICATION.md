# Kvil — Product and Technical Specification

**Specification ID:** LMP-SPEC  
**Version:** 0.62.0  
**Status:** Draft — requirements baseline  
**Platform:** macOS  
**Primary implementation language:** Swift

## 1. Purpose

Build Kvil, a local-first macOS music player designed primarily for focused, uninterrupted listening. The product should favour deliberate album listening over playlists, random queues and algorithmically generated continuous playback. These features are not necessarily prohibited, but must not dominate the interface.

The application must work without cloud services, external AI, telemetry or an account.

This document is the authoritative requirements baseline. Implementations must not silently invent behaviour where requirements are unresolved.

## 2. Normative language

- **MUST / MUST NOT:** Mandatory requirement or prohibition.
- **SHOULD:** Strong recommendation; deviations require justification.
- **MAY:** Optional functionality.
- **TBD:** A decision has not yet been made.

Requirements have stable identifiers. Preserve them when implementing or discussing requirements.

## 3. Product principles

| ID | Requirement |
|---|---|
| PROD-001 | The application MUST primarily support focused, intentional listening. |
| PROD-002 | Album listening MUST be a first-class interaction. |
| PROD-003 | Playlists and random queues MUST NOT be promoted as the default listening experience. |
| PROD-004 | The application MUST remain usable without an internet connection. |
| PROD-005 | Library information, listening history and recommendations MUST remain local. |
| PROD-006 | Original audio files MUST NOT be modified, by the application, its tools or development agents. |
| PROD-007 | The application MUST NOT use external AI, telemetry or analytics. |
| PROD-008 | External metadata lookup MUST require explicit user consent. |

## 4. Platform and implementation

| ID | Requirement |
|---|---|
| TECH-001 | Initial release MUST target macOS only, minimum version 27.2.1, Apple silicon only. |
| TECH-002 | Swift MUST be the primary implementation language. |
| TECH-003 | The project MUST be buildable from VSCode and shell using Xcode command-line tools. |
| TECH-004 | The Xcode GUI MUST NOT be required for normal development or builds. |
| TECH-005 | External library dependencies SHOULD be avoided. |
| TECH-006 | Build scripts MUST support debug and production configurations. |
| TECH-007 | A shell script MUST build and sign the application. |
| TECH-008 | Ad-hoc signing MUST be supported for local development. |
| TECH-009 | Modules SHOULD separate library, playback, outputs, networking, recommendations, UI and rendering. |
| TECH-010 | The application MUST be named Kvil. The file of a debug build MUST be named `Kvil-debug.app`, so that it is not opened by mistake. |
| TECH-011 | App Sandbox MUST be disabled. |

## 5. Library management

### 5.1 Sources

| ID | Requirement |
|---|---|
| LIB-001 | The user MUST be able to select one or more local music folders. |
| LIB-002 | Selected folders MUST be monitored for changes. |
| LIB-003 | The user MUST be able to initiate a full rescan. |
| LIB-014 | The user MUST be able to have the tags of every file read again and every track measured again, also when the files have not changed. The application MUST ask first and say that it can take hours. Old values MUST stay in use until there are new ones, and the work MUST go on after a restart. Corrections, choices and history MUST be kept (META-002). Files in folders that are offline wait until the folder is back. |
| LIB-004 | Original audio files MUST NOT be modified. |
| LIB-005 | Metadata corrections MUST be stored separately from original files. |

### 5.2 Metadata

| ID | Requirement |
|---|---|
| META-001 | Embedded metadata MUST be read and trusted as the initial metadata source. |
| META-002 | User corrections MUST take precedence over inferred metadata. |
| META-003 | Folder and filename inference MAY be used when metadata is missing. |
| META-004 | Unknown values MUST be represented explicitly rather than fabricated. |
| META-005 | Album identification SHOULD use album artist, album title and folder. Separate folders stay separate albums unless merged under 5.2.1 or by user override. |
| META-006 | Compilation albums MUST be supported when album artist is missing. |
| META-007 | External metadata lookup MUST require explicit user consent. |
| META-008 | Artwork lookup MUST occur only following an explicit user request. |
| META-009 | The user MUST be able to save the album art that the application keeps as `cover.jpg` in the album folders, for the whole library or for one or more folders at once. It MUST only happen when the user starts it and has confirmed the number of albums. An existing image MUST NOT be replaced or deleted. Albums that could not be saved, with the reason, and albums without album art MUST be listed in Music Folders until the user clears the list or runs the command again. |
| META-010 | Artwork operations MUST NOT modify original audio files. |
| META-011 | A track is a compilation track if it carries the compilation flag, or its album artist is "Various Artists", "Various" or "VA" (ignoring case). Either is enough. Compilation tracks with the same album title form one "Various Artists" album across discs, as defined in 5.2.1. |
| META-012 | Discs that are reasonably suspected to be one album MUST be merged or offered for merging, as defined in 5.2.1. |
| META-013 | Where embedded tags conflict with folder or file names, the tags MUST win. Differing album title or album artist tags keep albums separate. User corrections still take precedence (META-002). |

| META-015 | Tracks without an album tag MUST be grouped into an inferred album when their folder indicates one, as defined in 5.2.2. |
| META-016 | The database MUST record the tagging fidelity of each track (`tagged`, `inferred` or `low`) with the reason. |
| META-017 | The original release year and the year of this release MUST be kept apart. Both are read from tags where present and can be corrected. If only one is known, it is shown as it is. A reissue shows both. |
| META-018 | Clearing a field MUST mark it as unknown: the tag is hidden, and nothing is put in its place. Rules that work without a tag, such as inferred albums (5.2.2), then apply. Each field MUST show its original tag, and offer both Use Tag, which trusts the tag again, and Clear. |
| META-019 | An artist MUST have an identity of its own in the database, separate from any name. Albums, favorites and links to an artist MUST refer to that identity. Names only suggest which artist a new album belongs to. |
| META-020 | An artist MAY have several spellings, but only because the user joined them. Kvil MUST NOT join artists whose names differ, also not when only case, spaces or the slash character differ. |
| META-021 | The database MUST allow the user to decide which artist a spelling or an album belongs to, so that artists with different names can be joined and artists with the same name kept apart. Such a decision MUST take precedence and survive rescans (META-002). The controls for this come later (TBD-015). |
| META-022 | An album MUST NOT be identified by its title and artist. Versions of one album, such as other masters or collections, stay separate (META-014). |
| META-023 | An image in an album's folder MUST be accepted in any format that macOS can read. If an image is damaged, the next candidate MUST be tried. |
| META-024 | The user MUST be able to search online for missing album art, for one album from its menu, or for one or more folders, with the folders below them, from the folder view. The search MUST run in the background without getting in the way, and only when the user starts it (META-008). |
| META-025 | An image found online MUST be used only when the match is clear. It is stored by the application, in music folders only when the user asks for it (META-009), and only for albums without album art of their own. |
| META-026 | The user MUST be able to tag albums with one or more languages, or as instrumental, from the context menu of an album, an artist (all of the artist's albums) and one or more folders (all albums in them). Tagging an artist or a folder MUST NOT replace what the user has set for an album by itself. The first language chosen for an album by itself MUST replace those from its artist or folder. The tag can be cleared, is a user correction (META-002), and is never taken from the language field in audio files, which is unreliable. |
| META-027 | Language belongs to albums and tracks. An artist has none, so the menus for artists and folders MUST say that they tag all albums. The user MUST be able to give one or more tracks languages of their own from their context menu. A track follows its album until then. An album also counts the languages of its tracks. |
| META-028 | All text tags in the files MUST be stored in the database, each distinct name and value once, also those that the application has no use for yet. Pictures and other binary data are left out. Corrections still take precedence (META-002). |
| META-029 | A search for album art (META-024) MUST first use what identifies the album with certainty: the MusicBrainz release ID in the tags, and then the MusicBrainz disc ID in a rip log or the tags. IDs that disagree MUST NOT be used. When a disc is in several albums at MusicBrainz, such as an album and a box set, the artist and title MUST choose between these, and the disc MUST NOT be used unless exactly one fits. What MusicBrainz answers about a disc is remembered. Outside services MUST only be used in ways that they document. |
| META-030 | A search for several albums MUST go through all of them in rounds: first everything that only needs the Cover Art Archive, then the disc IDs that MusicBrainz must be asked about, and artist and title last. When a service is busy (HTTP 503 or 429) or cannot be reached, what needs it MUST wait 25 to 40 seconds before a single new try. The rest goes on. The user MUST be able to see when the next try is, and to stop the search. What is left MUST survive a restart. When the refusal is about the application or the address of the user, the search MUST end without another try. |
| META-031 | The user MUST be able to look for album art themselves: a menu beside the choice of album art opens a search for the artist and title at MusicBrainz or Discogs in the browser. The application MUST NOT contact the site itself. It MUST ask before it opens a site for the first time, and MUST remember a yes for that site. |
| META-032 | The user MUST be able to choose the tempo of a track in Edit Info, when it is the only track being edited. The choices MUST be the measured tempo and the other tempos that the analysis found likely, and always half and double. The user MAY also type a tempo. A chosen tempo MUST take precedence wherever the application uses a tempo, also when the beat is unclear, MUST survive a new analysis (META-002), and MUST NOT be written to files. The user MUST be able to go back to the measured tempo. |

#### 5.2.1 Multi-disc grouping

These rules apply to all albums (META-012). Compare album titles ignoring case, extra spaces and disc markers. Album artist may be absent. A compilation track (META-011) with none counts as "Various Artists". Otherwise, if the album artist is absent:
- where all tracks of that title in the folder share one track artist, use it;
- where track artists differ, suggest a compilation at scan confirmation.

**Merge automatically** when titles and album artists agree and the tracks are:
1. in the same folder; or
2. in sibling folders whose names differ only by disc marker, or in marker-named subfolders of one parent; or
3. in sibling folders with distinct disc-number tags; or
4. in sibling folders whose names differ only by `#` and a number at the end, such as `Rites #2`, when either the file names start with disc and track (`203` for track 3 of disc 2) and agree with the track tags, or the track numbers go on as in 5. One or two odd files in a folder are accepted, as long as most of them fit; or
5. in sibling folders where the track numbers start at 1 and go on from one folder to the next without a gap, and the disc tags do not differ.

A compilation flag on only some discs MUST NOT split a set, when all its tracks name the same album artist and the discs otherwise fit together.

**Suggest a merge at scan confirmation** when there is reasonable suspicion but the tags do not fully support it, for example:
- sibling folders differ only by disc marker, but album title or album artist tags are missing;
- titles and album artists agree and disc tags complement each other, but the folders are not siblings;
- sibling folders are numbered with `#`, but nothing else confirms that they are discs, because they can also be volumes or editions (META-014);
- the track numbers go on from folder to folder, but with a gap.

Show the reason and let the user accept or reject. Store the answer in the database, keep it across rescans, and never write it to the audio files. Clashing disc and track numbers MUST be shown, not merged silently. Only a clash between folders prevents a merge. A number that is used twice in one folder, often a copy of a file, is shown on the album. User corrections take precedence. Folders that the user has declined to merge MUST NOT be merged automatically. A choice about a single folder does not keep it out of its set, except Separate Albums.

When these rules change, an existing library MUST be grouped again once, without reading the files.

A merged set is one album for album gain, across all its discs. Disc number comes from the tag, then from the folder marker, then from the number after `#` if the folders were merged.

A disc marker is `disc`, `disk` or `CD` (any case) followed by a number. It MAY have zero padding; a space, `.`, `_`, `-`, `:` or `#` before the number; and parentheses or brackets around it. It MAY follow a title and precede a subtitle set off by `-`, `:`, parentheses or brackets. It MUST NOT be part of a longer word. Compare the text before the marker ignoring case and trailing separators.

Test cases (folder, title part, disc):

| Folder | Title | Disc |
|---|---|---|
| `Disc 1` | `` | 1 |
| `Disc01` | `` | 1 |
| `CD01` | `` | 1 |
| `CD 1` | `` | 1 |
| `CD 01` | `` | 1 |
| `CD:1` | `` | 1 |
| `disk_2` | `` | 2 |
| `Rites - CD1` | `rites` | 1 |
| `Rites (Disc 2)` | `rites` | 2 |
| `Rites [CD 03]` | `rites` | 3 |
| `Rites-CD:4` | `rites` | 4 |
| `Rites CD5 - Live` | `rites` | 5 |
| `Rites - Disc 6 (Bonus)` | `rites` | 6 |

A number after `#` is not a disc marker, and MUST NOT be read from album titles, where it most often is the volume of a series.

These MUST NOT match: `Rites`, `Discovery 1`, `ABCD1`, `Disco 2000`, `CD Baby Hits`, `1999`.

#### 5.2.2 Inferred albums

Applies to every format. Tracks without an album tag form one inferred album when their folder:
1. holds at least two such tracks and no tracks with an album tag;
2. is not itself a selected root; and
3. has at least one of these markers:
   - track numbers, from tags or filenames, that form an unbroken sequence;
   - the same artist or album artist on all the tracks;
   - a parent folder named after the artist;
   - a disc-marker folder name (5.2.1).

Otherwise each track is a single. If the folder also holds tracks of one tagged album, suggest adding the untagged tracks to it. Do not merge silently.

An inferred album is named after its folder without the disc marker, or after the parent folder if the name is only a disc marker. Inferred values MUST be identifiable as inferred (META-004). Inferred albums in different folders are only suggested for merging, never merged automatically.

### 5.3 Filtering

| ID | Requirement |
|---|---|
| LIB-010 | The user MUST be able to hide all lossy-encoded music (MP3, AAC and others). Hidden tracks MAY stay in the database. |
| LIB-011 | The user MUST be able to disable singles. |
| LIB-012 | A single is a track without an album tag that is not placed in an inferred album (META-015), or the only track of its album after compilation grouping (META-011). User corrections take precedence (META-002). |

## 6. Audio formats and playback

| ID | Requirement |
|---|---|
| AUD-001 | The player MUST support formats natively supported by macOS where practical. |
| AUD-002 | FLAC, ALAC, WAV, AIFF, MP3 and AAC MUST be supported. |
| AUD-003 | The application MUST provide gapless playback. |
| AUD-004 | Gapless playback SHOULD use metadata and file characteristics where available. |
| AUD-005 | The playback engine MUST be independent of the UI. |
| AUD-006 | Local playback MUST support independently selected audio outputs. |
| AUD-007 | The application MUST NOT change system-wide volume. |
| AUD-008 | Application volume MUST be managed independently for each output. |
| AUD-009 | Automatic sample-rate switching MUST be optional and disabled by default. |
| AUD-010 | The application MUST support macOS media controls. |
| AUD-011 | Native macOS fullscreen behaviour MUST be supported. |
| AUD-012 | Fullscreen Now Playing MUST prevent sleep/screensaver activation while active. Preferences MUST offer an option to turn this off. It is on by default. |
| AUD-013 | Windowed playback need not prevent sleep/screensaver activation. |
| AUD-015 | An unreadable track MUST be skipped with an in-app notice. If its folder or the network it is on is unavailable, playback MUST stop with one in-app notice, and tracks MUST NOT be reported as skipped for that reason. |
| AUD-016 | Application volume MUST start at 100% for an output not used before. |
| AUD-017 | Files with a sample rate above 384 kHz MUST NOT be indexed or played for now. They MUST be listed with the reason. See TBD-014. |

### 6.1 Output architecture

Output sinks MUST be modular. Initial sinks:
- CoreAudio local output.
- WiiM UPnP/DLNA output.

Future sinks MAY include AirPlay, Bluetooth and additional network renderers.

A sink MUST declare its capabilities. The playback engine MUST NOT assume all sinks support the same formats, gain processing, sample rates or controls.

## 7. WiiM integration

Initial explicit targets: WiiM Ultra and WiiM Amp Ultra.

| ID | Requirement |
|---|---|
| WIIM-001 | The application MUST implement a UPnP Media Server. |
| WIIM-002 | The application MUST implement a UPnP Control Point. |
| WIIM-003 | WiiM discovery MUST use Bonjour. |
| WIIM-004 | Discovery of third-party UPnP Media Servers is not required. |
| WIIM-005 | The user MUST be able to select a WiiM renderer. |
| WIIM-006 | Simultaneous renderer playback and grouping are out of scope initially. |
| WIIM-007 | Playback state MUST remain synchronised between application and renderer. |
| WIIM-008 | The renderer MUST NOT require application-side transcoding. |
| WIIM-009 | Source format MUST be preserved when supported by the renderer. |
| WIIM-010 | Unsupported formats MUST NOT be silently transcoded. |
| WIIM-011 | The application MUST read renderer volume when switching to or from WiiM. |
| WIIM-012 | Renderer volume MUST be polled during playback to detect external changes. |
| WIIM-013 | Per-device maximum volume limits MUST be configurable, in a menu with 100, 80, 60, 50, 40, 30, 20 and 10 %. |
| WIIM-014 | WiiM control MUST NOT change system-wide volume. |
| WIIM-017 | WiiM integration MUST use community-provided WiiM APIs. This does not remove WIIM-001 or WIIM-002, and any third-party library still needs approval (TECH-005). |
| WIIM-020 | The application MUST NOT apply its own normalization gain to audio sent to WiiM. |
| WIIM-021 | R128 and ReplayGain information SHOULD be retained for possible future renderer support. |
| WIIM-022 | The application MUST NOT assume WiiM currently supports custom R128 or ReplayGain metadata. |
| WIIM-023 | Future renderer-side normalization support MUST be capability-based. |
| WIIM-024 | A track in a format the renderer does not support MUST be skipped with an in-app notice. |
| WIIM-025 | The maximum volume of a device MUST be 100% until the user changes it. If the volume is above the maximum when Kvil starts playing, Kvil MUST lower it first. Later changes made outside Kvil MUST be left alone. |
| WIIM-026 | If another source takes over the renderer, Kvil MUST stop, show what is playing, and not take the renderer back. |
| WIIM-027 | A renderer that disappears MUST be treated like any other lost output (AUD-014). The notice MUST tell a renderer that stopped responding from a Mac without a network. A renderer that is slow to start the music, but answers questions, has not disappeared: Kvil MUST wait for it, and then say that it could not be started. |
| WIIM-028 | While Kvil plays to a WiiM, the Mac MUST NOT go to sleep by itself. The display MAY. Quitting Kvil MUST stop the music. |
| WIIM-029 | (Before the public alpha) When the device running Kvil loses its network while a renderer plays, Kvil SHOULD assume that playback goes on, say so in an unobtrusive overlay, and synchronise with the renderer when the network is back. It MUST give the renderer up only if the network is available and the renderer does not answer. Until this is built, playback stops as in WIIM-027. See TBD-016. |
| WIIM-030 | On a network that Kvil does not know, it MUST NOT look for devices until the user asks for a search. A request lasts until the Mac joins another network. A network becomes known when the user chooses a WiiM on it. Networks MUST be recognised by their router, not by their name, and one that cannot be recognised MUST be treated as unknown. |

The original audio stream is sent without application-applied normalization gain. Renderer volume control is separate from digital stream normalization.

## 8. Volume normalization

### 8.1 Principles

Normalization is optional and disabled by default. Album normalization is the default context when normalization is enabled.

The primary objective is to preserve album mastering and track-to-track loudness differences, not to make every track equally loud.

EBU R128 is the authoritative measurement system for this player. ReplayGain is calculated and stored primarily as compatibility data for third-party applications.

### 8.2 Modes

| Mode | Behaviour |
|---|---|
| Off | Apply no normalization gain. |
| Prevent DAC clipping | Apply one shared gain to the album based on its highest MaxTP. |
| Integrated loudness | Apply one shared album gain based on the loudest track's IL. |

ReplayGain MUST be calculated and stored, but MUST NOT be the primary normalization method.

### 8.3 Prevent DAC clipping

Initial defaults:

```yaml
normalization:
  enabled: false
  mode: prevent_dac_clipping
  target_lufs: -16.0
  intersample_over_protection_db: 0   # choices: 0, 3, 6, 12
```

| ID | Requirement |
|---|---|
| NORM-016 | Applied gain MUST NOT be positive, in any mode or context. |
| NORM-017 | "Inter-sample over protection" MUST be a separate preference. It is unavailable when normalization is Off and applies in every other mode. |

`effective_ceiling_dbtp = 0 - intersample_over_protection_db`

`album_gain_db = min(0, effective_ceiling_dbtp - maximum_album_track_maxtp_dbtp)`

The same gain MUST be applied to every track in the album.

This is a soft precaution against DAC-induced clipping, not a guarantee against every possible downstream clipping condition.

### 8.4 Integrated Loudness

| ID | Requirement |
|---|---|
| NORM-010 | Album normalization MUST use one shared gain. |
| NORM-011 | The album reference MUST be based on the loudest track's Integrated Loudness. |
| NORM-012 | The target loudness MUST be configurable. |
| NORM-013 | Album normalization MUST preserve relative track loudness differences. |
| NORM-014 | LRA MUST NOT be used to apply dynamic-range compression. |
| NORM-015 | The implementation MAY be Apple-inspired but MUST NOT claim to reproduce Apple's proprietary Sound Check algorithm. |

The default target is −16 LUFS (Apple-like, not an Apple-published specification). Preferences MUST also offer Spotify and YouTube targets (−14 LUFS). Album gain is `min(0, target - loudest track IL, effective_ceiling_dbtp - highest album MaxTP)`.

### 8.5 ReplayGain

| ID | Requirement |
|---|---|
| NORM-020 | ReplayGain measurements MUST be calculated and stored. |
| NORM-021 | ReplayGain MUST be available as compatibility data. |
| NORM-022 | The player MUST prefer EBU R128 results for its own normalization. |
| NORM-023 | Missing ReplayGain data MUST be computed during scanning. |
| NORM-024 | ReplayGain MUST NOT silently replace valid R128 data. |
| NORM-026 | ReplayGain 2.0 (reference -18 LUFS) MUST be calculated on every import and library update for any track lacking current values, whether or not it is used. Peak is the true peak as a linear value. Album gain uses the combined loudness of the album. Stored gains MAY be positive; NORM-016 limits applied gain only. |

### 8.6 Album queues and Mixtapes

| ID | Requirement |
|---|---|
| NORM-030 | Each queued EP or LP MUST get its own album gain. |
| NORM-031 | (Later, mixtapes) With normalization on, each track MUST be normalized to the loudness target: `min(0, target - IL, effective_ceiling_dbtp - MaxTP)`. |
| NORM-032 | Queued albums MUST NOT be normalized as one combined album. |
| NORM-033 | The playlist feature is called Mixtapes (QUE-004). |

### 8.7 Peak protection

When a requested loudness gain would exceed the configured true-peak ceiling, gain MUST be capped.

The application MUST NOT silently apply a limiter. It MUST accept that the loudness target might not be reached when peak protection limits available gain.

### 8.8 WiiM exception

Normalization gain MUST be disabled for WiiM output, regardless of selected normalization mode. Stored measurements and gain metadata MAY be exposed to the renderer where supported, but renderer support MUST NOT be assumed.

## 9. Measurements and scan results

### 9.1 Required measurements

| ID | Requirement |
|---|---|
| NORM-025 | Loudness and true peak MUST be measured correctly at the source's own sample rate, without resampling the file first. True-peak oversampling follows that rate. |

Every successfully scanned audio track MUST have, in both the database and the JSON sidecar:
- EBU R128 Integrated Loudness (IL).
- EBU R128 Loudness Range (LRA).
- EBU R128 Maximum True Peak (MaxTP).
- ReplayGain results.

Missing measurements MUST be calculated rather than treated as zero or replaced with defaults.

If a file cannot be decoded or measured, it MUST be marked as a scan failure. It MUST NOT be marked successfully scanned with fabricated measurements.

### 9.2 Persistence

Scan results MUST be persisted in:
1. The application database.
2. A machine-readable log file in the relevant storage folder.

The database is the authoritative library index. Folder-side logs allow inspection and reuse outside the database.

Changed audio files MUST invalidate stale measurements.

A file that cannot be decoded, or whose sidecar cannot be written, MUST be flagged as having scan errors (`scan_has_errors`), with the reason shown.

**Reconciliation**, when database and sidecar disagree:
1. If the database record matches the audio file, the database wins.
2. Otherwise, if the sidecar record matches the audio file, the sidecar wins.
3. If neither matches, measure the file again. Stale measurements MUST NOT be used.

"Matches" means the file fingerprint agrees. Until a track's fingerprint has been compared, playback MAY use the sidecar's values, as with logs (section 9.4), unless the audio is known to have changed.

**Full fingerprint:** SHA-256 of the encoded audio packets, excluding tags and artwork, computed without a separate decode. It is authoritative for measurements and sidecars, and is computed in the same read as the measurements.

**Quick fingerprint:** a SHA-256 of the encoded audio's format, length and three short samples (start, middle, end), excluding tags and artwork. It is used to detect moves and likely audio changes without reading whole files. It MUST NOT be written to sidecars or treated as proof that the audio is unchanged.

Recheck fingerprints when file size or modification time changes. A tag-only change rereads metadata and keeps measurements only if the full fingerprint still matches.

**Groove data:** the full pass MUST also store a compact left/right level curve for each track in the database, for vinyl rendering (VIN-011). It is a summary, not decoded audio (PERF-003). It holds the peak level of each side 20 times a second, one byte each.

**Sound data:** the full pass MUST also store a short description of how each track sounds, in the database only (REC-002, D-079). Tracks measured before this existed are read once more, after those that have not been measured.

### 9.3 Sidecar format

The extension is `.r128x.json`. Album title and artist are those that Kvil shows, including corrections. They are left out if the folder holds several albums. The time is that of the newest measurement.

The contract is `Schemas/r128x.schema.json`, version 1.x. Minor versions add optional fields; incompatible changes need a new major version. ReplayGain values follow NORM-026.

### 9.4 Existing `.r128x.log` files

The application SHOULD import these as temporary values.
- Format: a header `FILE, IL (LUFS), LRA (LU), MAXTP (dBTP)`, then one row per track, separated by mixed tabs and spaces. Read the three numbers from the right; filenames may contain spaces and commas.
- Match rows to files in the same folder by exact filename. Report unmatched rows and files.
- Keep imported values in the database only, marked temporary with their source. Playback MAY use them.
- A full in-app scan MUST follow. It replaces the temporary values and only then writes `.r128x.json`. Report differences over 0.5 LU or dB.
- Never modify the log.

## 10. Vinyl visualisation

| ID | Requirement |
|---|---|
| VIN-001 | Vinyl rendering MUST use Metal. |
| VIN-002 | The camera MUST be directly overhead. |
| VIN-003 | Grooves MUST be procedurally rendered. |
| VIN-004 | Lighting MUST include a spotlight and ambient illumination. |
| VIN-005 | Grooves MUST remain visible outside the main specular reflection, but only just: apart from some glints the record looks nearly black there, as it does to the eye. |
| VIN-006 | The runout groove MUST be visibly wider than the lead-in groove. |
| VIN-007 | The runout groove SHOULD usually be about as wide as the nail of an adult's little finger (10 mm). Short sides leave more. |
| VIN-008 | Rendering SHOULD approximate physical material and lighting behaviour. |
| VIN-009 | Excessive skeuomorphic UI MUST be avoided. |
| VIN-010 | Vinyl playback speed and album classification MUST follow the rules below. |
| VIN-011 | Groove rendering SHOULD use a depth map or similar derived from the stored groove data (section 9.2). |
| VIN-012 | The user MUST be able to place the spotlight by clicking or dragging on the record. The light comes from the direction of the point. The further the point is from the centre, the lower the light, down to almost parallel with the record. This is an indication of the wanted look and MUST NOT be a linear or physical mapping. The choice MUST be kept between launches. |
| VIN-013 | The Full Window Player shows the album art, the vinyl record, the synthwave landscape or the northern lights (UI-010). A button there MUST go through them in that order, a small menu beside it and a setting MUST let the user choose any of them, and Kvil MUST remember the last choice. The record is the default. Synthwave and the northern lights MUST be a still picture with Reduce Motion, MUST stand still when the music does, MUST have no flashes, and MUST NOT cost anything while it is not shown. |
| VIN-014 | The label MUST be the album cover. Only an album without a cover has a label with its title and artist on two colours. There is no tonearm or turntable. |
| VIN-015 | There MUST be no visible gap between tracks where the music goes on without a pause. |
| VIN-016 | The full window player MAY hide an easter egg. It shows the chosen picture (VIN-013) alone in full screen, without controls. The landscapes MUST fill the display to its edges, and the record and the album art MAY have some space around them. Esc MUST lead back to the controls, and full screen MUST end again if it was not on before. |
| VIN-017 | The record MUST be drawn as if the whole album were cut at −16 LUFS, with one value for all its sides, but never so that its true peak goes above 0 dBTP. An album that has not been measured is drawn as it is. The synthwave landscape and the northern lights MUST use the same value, except that a loud album is turned down only half as many decibels, so that it keeps some drama. This MUST NOT change the sound or the stored groove data. |

Only 12-inch record representations are permitted.
- Up to 25 minutes: EP, 45 RPM.
- Over 25 minutes: LP, 33⅓ RPM.

Albums exceeding approximately 50 minutes MUST be represented by multiple virtual discs, with tracks divided into approximately even sides. Tracks MUST NOT be split between sides.

The record turns over by itself when the music reaches the next side: the surface simply changes, without an animation. An opt-in setting, off by default, makes playback wait at the end of each side (up to about 25 minutes) until the user turns the record with a button. The button MUST be shown only while playback waits for it. It has no label, and its picture shows a record being turned. Play also turns the record. The order of playback is unchanged.

Any loudness-dependent groove modulation is an artistic approximation, not an actual reconstruction of physical groove geometry.

## 11. Interface

| ID | Requirement |
|---|---|
| UI-001 | Browsing SHOULD resemble Apple Music in its album-oriented organisation. |
| UI-002 | Album artwork MUST be supported. |
| UI-003 | Recently played content MUST be available. |
| UI-004 | Genre-based browsing MUST be available. |
| UI-005 | Recommendations MUST learn from local listening behaviour. |
| UI-006 | Recommendation calculations and listening profiles MUST remain local. |
| UI-007 | Listening time-of-day MAY be used as a recommendation feature. |
| UI-008 | Now Playing MUST be able to fill the application window. It MUST tell the year of the album, and the format of the track that plays. |
| UI-009 | Native macOS fullscreen MUST be supported. |
| UI-010 | Virtual vinyl display MUST be optional. |
| UI-011 | The application MUST offer a file browser showing the folders selected for scanning (LIB-001). |
| UI-012 | In the file browser, a context menu MUST let the user mark one or more folders, including folders from different roots, to override album grouping (same album, separate albums or compilation). |
| UI-013 | A track context menu MUST offer "Reveal track folder in browser", opening its folder in the file browser. |
| UI-014 | Folder overrides are user corrections: stored in the database, kept across rescans, never written to audio files (META-002, LIB-005). |
| UI-015 | A separate "Show in Finder" command MUST reveal the track or folder in Finder. |
| UI-016 | Each root MUST be its own top-level entry. Roots with the same name MUST be distinguishable by path. |
| UI-017 | Overlapping or nested roots MUST NOT index a file twice. |
| UI-018 | An unavailable root (for example, an unmounted share) MUST be shown as offline, keeping its library data and overrides. |

## 12. Recommendations

Recommendations MUST be computed locally. They MAY use genre, artist and album relationships, listening history, recently played tracks, user behaviour and time-of-day listening patterns, and measurements of the music itself.

External AI services MUST NOT be used. Recommendations SHOULD be sufficiently explainable and deterministic to debug. The interface does not show the reasons (REC-008).

| ID | Requirement |
|---|---|
| REC-001 | An album's page MUST show a row of similar albums. |
| REC-002 | Similarity MUST combine several measurements of how the music sounds. It MUST NOT rest on tempo or genre alone. Genre counts a little: for albums of the same kind, and against albums of different kinds. A missing or unknown genre MUST count neither for nor against. An album MUST also fit how its artist sounds as a whole, so that artists with many albums do not appear everywhere. The method MUST NOT be adapted to one person's collection: no artist names, and no weights learned from it. |
| REC-003 | The row of similar albums MUST show at most one album by the same artist. |
| REC-004 | If no more albums are similar enough, the row MUST show fewer, instead of poor matches. A row with fewer than six albums is filled up to six with albums just past the limit. |
| REC-005 | The context menu of a similar album MUST offer "Not similar". It removes that pair in both directions, affects no other albums, survives rescans and can be undone. |
| REC-006 | Home MUST show recommended albums from the first start, also before there is any listening history. What suits the time of day MUST be learned from the user's own listening only. Kvil MUST NOT assume what suits an hour, and has no fixed periods of the day. The albums MUST NOT change while the user looks at them (UI-005, UI-007). |
| REC-007 | The recommendations in Home MUST mix albums the user knows with albums that are forgotten or never played. |
| REC-008 | The interface MUST NOT explain why an album is recommended. |
| REC-009 | Recommendations are whole albums, not single tracks. |
| REC-010 | In Home, how well an album suits the hour, how much the user likes it, and how long ago it was played decide together. Without history the hour counts for nothing, and its part grows with the history. Ratings, favorites and listening count. An album without a rating is unknown, never disliked. An estimate from similar rated albums MAY affect the order a little. Some places MUST be kept for albums without a rating or never played, whatever the user's habits are. |
| REC-011 | The context menu of a recommended album in Home MUST offer "Suggest less often". It can be undone. |
| REC-012 | An album that Home has shown often without the user choosing it SHOULD rest for a while. This MUST NOT count as dislike. |
| REC-013 | Ratings, favorites and listening MUST NOT affect which albums are similar (REC-001). |
| REC-014 | The user MUST be able to exempt an artist from all recommendations, from the menu of the artist or of an album. The artist's albums then never appear among similar albums or among the recommendations in Home. Nothing else changes: the artist stays in the library, and other artists are not affected. Compilations go by the album's artist. It survives rescans and can be undone. |
| REC-015 | An album that the user stops during the first or second song, and then never opens again, MUST count against that album in Home. It stops counting if the user opens the album again. |
| REC-016 | A small neural network MAY take part in the order in Home. It MUST run and learn on the user's Mac, from that user's listening only, and without new dependencies. Its part starts at zero, grows gradually and only as far as it predicts the user's recent listening better than the simple method, and shrinks when it does not. What it has learned MUST be deleted together with the listening history. |

How the similarity is computed is in `Specs/RECOMMENDATIONS.md`. It is not settled until a test with the user's own music has been judged by the user (TBD-021).

## 13. Security and privacy

| ID | Requirement |
|---|---|
| SEC-001 | Listening history and library data MUST NOT be uploaded. One exception: a search for album art that the user starts (META-024) MAY send an album's artist and title, or the MusicBrainz ID of its release or its CDs, to MusicBrainz and the Cover Art Archive, after the user has consented once (SEC-003). Nothing else about the library or the user is sent. The application identifies itself with its name, version and repository address. Opening a web page in the user's browser at their request (META-031) is not an upload by the application. |
| SEC-002 | Telemetry and analytics MUST NOT be used. |
| SEC-003 | External lookups MUST require explicit user consent. |
| SEC-004 | An optional application lock MAY be provided. |
| SEC-005 | If database encryption is offered, it MUST provide actual encryption at rest, not merely a password prompt. |
| SEC-006 | The database MUST be unencrypted by default. Enabling encryption MUST first show a dialog explaining the disadvantages. |

A password/PIN prompt alone does not encrypt a database. Encryption and key management require a separate technical specification.

## 14. Testing

- The project MUST be buildable from shell.
- Build scripts MUST support debug and production configurations.
- The application MUST be testable without WiiM hardware.
- TEST-001: Automated tests MUST NOT use real hardware, including WiiM devices and physical audio outputs. Use fakes or recorded fixtures.
- TEST-002: Where real hardware must be checked, the agent MUST give a human written test steps and ask for the results. Results MUST NOT be assumed.
- Audio measurement logic MUST have deterministic test fixtures.
- Album gain, queue gain and true-peak ceiling calculations MUST have unit tests.
- UPnP discovery, renderer state and volume handling MUST be independently testable.
- Original audio files MUST be verified unchanged by integration tests.

## 15. Open decisions

These are deliberately unresolved and MUST NOT be guessed.

| ID | Question |
|---|---|
| TBD-001 | Confirm default Integrated Loudness target. **Resolved (D-008).** |
| TBD-002 | Confirm whether Integrated Loudness normalization is subject to the same 0 dBTP ceiling by default. **Resolved: ceiling applies in all modes (D-009).** |
| TBD-003 | Confirm whether peak ceiling and padding are configurable independently in all normalization modes. **Resolved (D-009).** |
| TBD-004 | Define exact ReplayGain version and measurement implementation. **Resolved: ReplayGain 2.0 (D-015).** |
| TBD-005 | Define import rules for existing `.r128x.log` files. **Resolved: see 9.4 (D-017).** |
| TBD-006 | Finalise JSON schema and versioning policy. **Resolved: schema 1.0 (D-010).** |
| TBD-007 | Define reconciliation when sidecar and database disagree. **Resolved (D-011).** |
| TBD-008 | Establish supported codec/container combinations and WiiM renderer compatibility. **Assumed: all AVFoundation formats. The WiiM Amp Ultra's own list lacks ALAC and AIFF, so it is not used to rule files out (D-056). Verified on a WiiM Amp Ultra: ALAC, FLAC, AIFF, WAV and MP3 are gapless, AAC can glitch between tracks, and it plays up to 384 kHz, resampled to 192 kHz inside the device from 352.8 kHz up. It does not play 705.6 or 768 kHz (TBD-014).** |
| TBD-009 | Define threat model and implementation for optional database encryption. **Policy resolved (SEC-006); method and any dependency open.** |
| TBD-010 | Confirm whether manual vinyl flipping affects playback order or only visual presentation. **Resolved (D-012).** |
| TBD-011 | How is a file fingerprint computed (content hash, or size and modification time)? **Resolved: audio-data SHA-256 (D-016).** |
| TBD-012 | Do Cmd-Left and Cmd-Right move within the track or between tracks? Do Space and the plain arrows remain? **Resolved: they skip tracks. Space remains; plain arrows do not change the volume (D-046).** |
| TBD-013 | The mockup for UI-027 shows a repeat control, but QUE-002 forbids repeat. **Resolved: not intended. There is no repeat (D-046).** |
| TBD-014 | Should 705.6 and 768 kHz be supported, at least for local outputs? A WiiM Amp Ultra does not play them. Until decided they are refused (AUD-017). |
| TBD-015 | How does the user join two artists, such as "FooBar" and "Foo Bar", undo that, and separate two artists with the same name? **Partly resolved (D-065): the user chooses "Merge with", which is offered where there are close candidates.** Still open: what counts as close, and how to undo and separate. The database allows it from the start (META-021). |
| TBD-016 | Details of WIIM-029. **Resolved (D-064): when the network is back, Kvil picks up where it left off if the renderer is still playing the same playlist. If it has another input, is not playing or has another queue, Kvil stops.** Still open: how long Kvil waits for the network, and what it shows for the position meanwhile. |
| TBD-017 | How does the user say that an album belongs to several artists, so that it appears under each of them? Example: "Pete Namlook & Klaus Schulze & Bill Laswell". Tags cannot express this reliably, so Kvil must not split names by itself. Needs an addition to the database, which today has one artist for each album. |
| TBD-018 | (P10) What does a menu bar icon show about what is playing, and what can be controlled from it? Discussed with the user when P10 starts. |
| TBD-019 | (P11) What do widgets for the sidebar (Notification Center) and the desktop show, and what can be controlled from them? Discussed with the user when P11 starts. |
| TBD-020 | (P12) How do lights follow the album artwork? **Partly resolved (2026-12-29): see section 19.** Still open: covers that are black and white or very dark, whether lights that are off may be turned on, what happens when the user changes the lights while music plays, what happens on pause and if Kvil quits unexpectedly, and whether returning to how the lights were is the default. HomeKit is not planned: Apple does not offer it to native Mac apps, only through Mac Catalyst. The rest is discussed when P12 starts. |
| TBD-021 | (P7) Recommendations. **Partly resolved (D-079): similar albums on the album page, and a row in Home that follows the time of day (REC-001 to REC-013).** **Similarity is resolved (2026-12-27): a test chose the measurements and weights, and all files are analysed (`Specs/RECOMMENDATIONS.md`).** **Home learns from the user's own listening, without defaults for the time of day (D-088, REC-015, REC-016).** Still open: the numbers for Home, which automatic tests with made-up listeners decide. Language as a part of similarity is left for a future version. |
| TBD-022 | (P14) Languages. **Resolved (D-077): Norwegian Bokmål and Nynorsk come first, English is shown when no translation matches, and a choice applies the next time the application opens.** Measured values look the same in every language (UI-042). |
| TBD-023 | Linux and Windows. Whether Kvil should be released for either, and which first. macOS remains the only platform until this is decided. Much of the logic for the library, network and playback could be shared. The interface, the drawing of the record, the decoding of audio and the sound output would have to be replaced, probably with new dependencies. Suggested first step: a trial that runs the library module and its tests on Linux. A direction that is being considered, and the rules on copyright, are in `PORTING.md`. |
| TBD-024 | Search. **Resolved (2026-12-28), see `Specs/SEARCH.md`.** The usual direction of every `sort` is in `Documentation/User/Search.md`. `kind` starts with album art, and remembers the last choice. |
| TBD-025 | Client and server. Whether Kvil should be split into a server that has the library and clients that use it, on the same or other machines. Not planned. If it is, D-091 is the starting point: the server is never public. Open: how clients are paired and recognised, how the connection is encrypted, what a client may change, and whose listening history it is. |
| TBD-026 | Visualizers (section 21). Decided: they are choices beside the album art and the record, and the first two are Synthwave and Aurora (VIN-013, D-094, D-095). Open: which others, which choice counts when there are several, also on albums with several artists (TBD-017), and how they follow changes within a track. See `Specs/VISUALIZERS.md`. |
| TBD-027 | Mixtapes and mixes (section 20, SRCH-023). Open: whether a mixtape has a length like a cassette, what the deliberate friction is, whether a mix stays the same or changes, how energy is measured, and the details of `limit:`. See `Specs/MIXTAPES.md`. |
| TBD-028 | Syncing (section 20). Open: which players and phones, how it works, what happens to tracks that are no longer in a mix, and whether files may be converted to save space. A phone app is a separate, large decision. See `Specs/MIXTAPES.md`. |
| TBD-029 | Collections of albums that belong together but stay separate, such as a numbered series or an anthology, in an order that the user decides. Open: whether an album can be in several collections, where they are shown, whether a whole collection can be played in order, how much Kvil places by the numbers in the titles (also Roman numerals), and whether it may suggest collections. |

## 16. Agent implementation rules

1. Read this specification before implementing a feature.
2. Do not silently change a MUST requirement.
3. Do not invent answers to TBD items.
4. If a TBD decision blocks implementation, ask for clarification or implement independent portions only.
5. Preserve requirement IDs in implementation notes and test names where practical.
6. Update this specification when a requirement changes.
7. Add tests for behavioural requirements.
8. Do not introduce external dependencies without explicit approval.
9. Do not modify original audio files.
10. Do not add cloud services, telemetry or external AI.

## 17. Change control

- Patch version: clarifications and corrections that do not change behaviour.
- Minor version: new requirements or compatible feature additions.
- Major version: incompatible behavioural or architectural changes.

A requirement change MUST be reflected here before the corresponding implementation is considered complete.

## 18. Further requirements

| ID | Requirement |
|---|---|
| LIB-006 | Moved or renamed files, including moves between roots, MUST be detected by quick fingerprint (section 9.2) and keep their history, favorites and overrides. A copy that leaves the original in place is not a move. |
| LIB-007 | Moves found by a full rescan are logged, optionally with a notification. They MUST NOT block interaction or present dialogs. |
| LIB-013 | Duplicates stay visible and separate. Where the app must pick one, prefer lossless, then higher bitrate. |
| META-014 | Editions in different folders (for example, a box set copy) MUST NOT be merged just because tags match. A future duplicate search MAY relate them. |
| UI-020 | Windows MUST NOT use tabs. |
| UI-021 | The cover shown MUST be, in order: one the user chose, an image in the album's folder, the embedded one, one found online (META-024). Otherwise a plain cover with title and artist is shown. |
| UI-022 | The user MUST be able to choose a cover image for an album. It is stored by the app, in music folders only when the user asks for it (META-009). |
| UI-023 | An album counts as recently played once one of its tracks has played to its end. |
| UI-024 | Albums without a genre MUST be shown under "No genre". Genres MUST NOT be guessed. |
| UI-025 | The application has one browsing window. |
| UI-026 | The background of Now Playing MUST take on characteristics, such as the colours, of the album cover when there is one. |
| UI-027 | Now Playing and the album view MUST have large playback controls to the right of the cover, as in `Mockups/p4a-now-playing.png`. The mockup's "Cover Art" and repeat controls are not part of the design. On an album page these controls appear only while that album is playing; otherwise there is a Play button. The buttons and the volume MUST stay on one row, however small the window is. |
| UI-028 | The playback controls at the bottom of the window MUST use Liquid Glass and show the album cover. |
| UI-029 | The content area SHOULD resemble `Mockups/p4a-apple-music.png`. The sidebar MUST offer what this specification defines, not Apple Music's sections. |
| UI-030 | A Home view MUST show rows of albums, as in `Mockups/p4a-apple-music-home-view.png`: recently played, recently added and favorite albums, with favorite artists before the favorite albums, and recommendations once they exist (UI-005). |
| UI-031 | Preferences MUST offer light and dark appearance regardless of the system setting. The system setting is the default. Now Playing is always dark (UI-026). |
| UI-032 | An album counts as added when its first track entered the library. |
| UI-033 | The application MUST open at the section and page it was left at, and on Home the first time. The queue is restored as in QUE-003. The view that fills the window is not reopened. |
| UI-034 | Overriding a folder's grouping MUST include the folders with music below it at that moment. The application MUST name these and ask before applying. |
| UI-035 | Automatic grouping MUST undo the user's decisions about the chosen folders. Other folders of a shared decision keep it, and rejected suggestions may be asked again. |
| UI-036 | Track and album menus MUST offer Edit Info, for one track, several tracks or a whole album. Album menus MUST lead to the album's folders in the file browser. |
| UI-037 | Controls that are used often, such as the playback controls, MUST stay in a fixed place in the window, whatever a page contains. |
| UI-038 | The cover in the playback controls MUST open a page titled "Now Playing". It shows the playing album with its controls and tracks, and with the same header as the page of the album: genre, year, format, rating and buttons. After its last track, each queued album follows below a divider, with its own cover and tracks. The page moves on when the next album starts. Queued albums cannot be changed or started from there (QUE-002, QUE-003). The view that fills the window (UI-008, UI-026, UI-027, AUD-012), called Now Playing in those requirements, is named "Full Window Player" in the application. |
| UI-039 | The volume and position sliders MUST be monochrome, without the accent colour. The knob is enough to show that they can be moved. |
| UI-040 | The application MUST support translation of its interface. If there is a translation that matches the user's language preferences in macOS, it MUST be used by default. |
| UI-041 | Preferences MUST let the user choose another of the available languages, regardless of the system setting. |
| UI-042 | Measured values, such as loudness, gain and sample rates, MUST be written in the same way in every language and region: `.` before the decimals, and a narrow space (U+202F) between thousands. |
| UI-043 | The interface MUST say "album art" in English, never "cover". In Norwegian it says "omslagsbilde" (Bokmål) and "omslagsbilete" (Nynorsk). |
| UI-044 | The user MUST be able to rate an album from one to five stars, on its page and from its context menu. Clicking the star that is the current rating MUST remove the rating. Clicking another star changes it. Ratings are optional, survive rescans, and are stored by the application only, never in audio files. |
| UI-045 | Favorites MUST be shown with a heart, so that they are not confused with ratings (UI-044). |
| UI-046 | A row of albums that scrolls sideways MUST have buttons at its edges, over the album art, that move it. They appear while the pointer is over the row, and only towards albums outside the view. |
| UI-047 | A click on a section in the sidebar MUST show the section's own page, also when the section is already chosen and an album or another page is open in it. The artist, genre or folders chosen on that page stay chosen. |
| UI-048 | The heading of each row of albums in Home MUST open a page with all of its albums. Recently added albums have no section in the sidebar, so theirs is a page in Home, with the newest first. |
| UI-049 | Every control that is only a symbol MUST have a tooltip that says what it does, and a name for VoiceOver. Tooltips SHOULD appear after half a second, unless the user has chosen another delay for macOS. |
| UI-050 | The user MUST be able to drop an image on the album art of an album page: a file, or a picture dragged directly from a web page. The application MUST ask before it adds or replaces album art, and show the current and the new image with their sizes in pixels. It MUST NOT fetch an address that is dropped (SEC-001). |
| UI-019 | Favorites apply to albums and artists, and MUST be available from the media browser. A favorite artist does not make its albums favorites. Albums can also be rated (UI-044). |
| QUE-001 | Only whole EPs or LPs MAY be queued. Queueing single tracks MUST NOT be possible. |
| QUE-002 | There MUST be no reorder, shuffle or repeat. |
| QUE-003 | Queued items MUST NOT be removable by the user, and the queue MUST NOT be clearable. An album whose files are gone from the library MUST leave the queue, with a notice in the sidebar and in the overview of Music Folders. The playing album is not cut off, but leaves when playback stops. The playing album, its current track and the queued albums are restored after a quit, a crash or a restart of the Mac, if their files are still in the library. An offline folder does not count as gone (UI-018). Playback MUST NOT start by itself, and starts at the beginning of the track. The one concession: the user MAY restart the current album or mixtape. |
| QUE-004 | (Later) Mixtapes are a separate browser feature with deliberate user friction. See section 20. |
| AUD-014 | If the selected output becomes unavailable, playback MUST stop, the system default output MUST become selected without resuming, and an in-app notification MUST be shown. Modal or system-wide dialogs MUST NOT be used. |
| KEY-001 | In the file browser and artist views, typing MUST focus the closest match. |
| KEY-002 | Cmd-Up and Cmd-Down MUST change application or renderer volume in every view, within WIIM-013 limits. Arrows without Cmd MUST NOT change the volume. |
| KEY-003 | Media playback keys MUST work while the app runs, even with no window. |
| KEY-004 | macOS volume keys MUST NOT change WiiM volume. |
| KEY-005 | Playback shortcuts MUST be the media keys, the volume shortcuts in KEY-002, Cmd-Left and Cmd-Right for the previous and next track, and Space for play and pause. While text is being edited, Cmd with an arrow MUST keep its text meaning. |
| KEY-006 | Full screen MUST have the keyboard shortcut Ctrl-Cmd-F, and one item in the View menu. |
| KEY-007 | The full window player MUST have the keyboard shortcut Cmd-Shift-F, as in Apple Music. |
| KEY-008 | In the full window player, plain keys without a function MUST be silent, and Esc MUST close it, or first lead back from the picture alone (VIN-016). Shortcuts, Tab, and keys for a control that has the keyboard focus MUST still work. |
| WIIM-015 | The WiiM volume control MUST be unavailable until the volume has been read from the device. |
| WIIM-016 | When a WiiM is the selected output, the app MUST show what it is playing. |
| SRV-001 | An option, off by default, MUST let the UPnP Media Server keep running after the last window closes, discoverable by compatible streamers. Devices going offline is acceptable. |
| SRV-002 | The UPnP Media Server MUST be off by default, and MUST run only on networks where the user has turned it on. Elsewhere it MUST NOT announce itself or answer. It MUST answer only devices that are on those networks themselves, and not over a VPN (D-091). |
| SRV-003 | The UPnP Media Server MUST let a device use the library only after the user has allowed it, also a WiiM, because any device can call itself one. Devices on the network MAY see that Kvil exists, but nothing about the library. The first time a device tries to browse, Kvil MUST ask the user in a dialog that names the device, and MUST remember the answer. If the user cannot see the dialog, because no window is open or another app is in front, a notification from macOS MUST tell about it, if the user lets Kvil show notifications. A question without an answer MUST go away after a short time, without counting as a refusal, and the device MUST wait before it can bring up a new one. The user MUST be able to make Kvil ask again. A device that cannot be recognised again MUST be refused. Kvil MUST NOT list devices for approval, and MUST NOT announce itself to the whole network. |
| SRV-004 | The UPnP Media Server MUST follow the filters for lossy music and singles, MUST NOT count towards the play history, and MUST be read-only. |
| PERF-001 | MUST handle 8 TB with equal track counts of 24/192 ALAC and 128 kbps MP3 (roughly 100,000 tracks). |
| PERF-002 | Scanning and library size MUST NOT block or lag the UI, or delay playback at startup. Scans run in the background and resume after interruption. |
| PERF-003 | SSD writes MUST be limited: no decoded-audio cache on disk, batched database writes, no rewriting unchanged files. |
| PERF-004 | A performance regression is a blocking bug: work that makes Kvil slower or heavier MUST NOT be merged until it is fixed. The processor use measured in D-073 is the first baseline. |

**Out of scope now:** import from Apple Music or other apps. A future Apple Music network source MUST stay separate from local albums, neither merged nor de-duplicated.

**Future:** database export/import (Time Machine covers backup); DSD and CUE sheets. Designs SHOULD NOT rule them out, but AVFoundation takes priority.
| LIB-008 | After the initial scan of a network share, tracks and folders MAY be checked as they are accessed from the database, with cheap change checks until a rescan is needed. |
| SRCH-001 | Text search MUST be provided. |
| SRCH-002 | Ranking MUST remember chosen results and favour them over stricter matches. This history stays local. |
| SRCH-003 | Regular expressions MUST be supported, using Apple's built-in syntax, written between slashes, alone or as the value of an operator. There is no preference for them. |
| SRCH-004 | Choosing a track result opens its album. Search MUST NOT queue single tracks. |
| SRCH-005 | Search MUST be a view of its own, reachable from the sidebar without starting a search. |
| SRCH-006 | The Search view MUST have its own search field, in the middle from left to right. |
| SRCH-007 | The top of Search MUST show a brief history of searches. It stays on the Mac. The history is a row that scrolls sideways, with album art of half the usual height and the buttons of UI-046. |
| SRCH-008 | Going back MUST lead from an opened page to the results, and then to the top of Search. A click on Search in the sidebar MUST lead to a fresh Search page, with an empty field. |
| SRCH-009 | The search field at the top of the window MUST always be visible, and is a quicker way into Search. While the user types, it MUST show a short list of the best matches, including artists. |
| SRCH-010 | Choosing another section in the sidebar MUST clear the search and show that section. |
| SRCH-011 | Search MUST support operators, for tags, for what the user has set, and for measured values. They are listed in `Specs/SEARCH.md`. |
| SRCH-012 | Everything in a search MUST match. A minus in front excludes. |
| SRCH-013 | For a value that belongs to single tracks, an album MUST match when at least half of its tracks do. Exceptions are in `Specs/SEARCH.md`. |
| SRCH-014 | The user MUST be able to save a search with a name, and to edit and delete it. Its results follow the library. Saved searches are at the top of Search and in a group of their own in the sidebar. |
| SRCH-015 | Results MUST be presented in an organized and inviting manner: the best match beside the tracks, then a row of albums and a row of artists. |
| SRCH-016 | Loudness MUST be written without the minus in a search. How much an album is turned down MUST have an operator of its own. |
| SRCH-017 | A dynamics score MUST be calculated from values that are already stored. It resembles the DR value but MUST NOT be called that. |
| SRCH-018 | `sort` MUST order the results by a value, ascending (`sort:dynamics.asc`) or descending (`.desc`). Each value has a default direction, which the documentation for users MUST state. `dynamics` is descending. Without `kind`, the results MUST be grouped as in SRCH-015, with each group sorted by itself. |
| SRCH-019 | `kind` MUST limit the results to artists, albums, tracks or genres. The user MUST then be able to switch between a list and a view with album art. |
| SRCH-020 | `saved` MUST include a saved search in another search, as if it were written there in brackets. It follows the saved search when that is changed or renamed. |
| SRCH-021 | `sort:suggested` MUST give an order that stays the same all day and slowly changes over time, and that takes ratings and listening into account. Nothing is left out. |
| SRCH-022 | The user MUST be able to copy the first results on the page to the clipboard, as a table with the values that are shown. The user chooses how many, and Kvil MUST remember the number between searches. All that was found MUST also be possible to copy, also what is not shown. Measured values MUST be copied with two decimals, also where the page shows fewer. |
| SRCH-023 | (Later) A search for tracks MUST accept a total playing time, such as `limit:1h30m`, and then give only as many tracks as fit within it. Details are open (TBD-027). |
| PLAY-001 | Previous-track and next-track controls MUST exist. A control for seeking within a track MUST be provided, unless seeking is disabled (PLAY-007). |
| PLAY-002 | Pressing Play on another album MUST play it immediately. Queued albums remain queued (QUE-003). |
| PLAY-003 | Play buttons MUST switch to the album view. Individual tracks MUST NOT have play buttons. |
| PLAY-004 | Double-clicking a track MUST start its album from that track, with the rest of the album following. No tracks are queued individually. |
| PLAY-005 | Album tracks MUST play in disc, track number and file name order. Copies of a track in one album (same disc, number and title) MUST play once, using the copy chosen by LIB-013 unless the user picked another. |
| PLAY-006 | Singles MAY be played but not queued (QUE-001). Previous-track on the first track MUST restart the album. |
| PLAY-007 | Preferences MUST offer an option to disable seeking. The position slider then stays visible but does not react to input, in Kvil and in Control Center. Seeking is available by default. |
| PLAY-008 | An album that is shown in the playback bar but has not started MUST behave as if it were paused at 0:00: the position slider is visible, and can be moved before Play is pressed. |
| NORM-018 | If a track fails to scan, album gain MUST be calculated from the remaining tracks and the album flagged. |
| NORM-034 | A track that is completely silent, or too short for a loudness value, MUST be treated as a scan failure with that reason. It still plays. |
| NORM-035 | An album without any loudness values MUST play at its normal level, with an in-app notice, and be measured next. |
| NORM-036 | The full pass MUST run in the background, resume after an interruption, give way to playback, and be possible to pause. |
| NORM-037 | Each folder that holds tracks MUST get one sidecar (section 9.3), named after the folder. It is written when every track of the folder and of its albums is measured or has failed, and again only when its contents change. It replaces the old file in one step. |
| NORM-038 | A file with the sidecar's name that is not understood, is a link, or was made by a newer version MUST be left alone and reported. |
| NORM-039 | A sidecar that cannot be written MUST be reported with its full path and the reason, and tried again later. Playback is not affected. |

## 19. Lights

Asked for by the user (2026-12-25 and 2026-12-29). Planned as P12, and not started. Open questions are in TBD-020.

| ID | Requirement |
|---|---|
| LIGHT-001 | Lights in the home MUST be able to follow the colours of the album cover. |
| LIGHT-002 | The design MUST allow other kinds of light later. The Philips Hue Bridge comes first, and Home Assistant next. |
| LIGHT-003 | When the music stops, the lights MUST return to a scene that the user has chosen from the lighting system, or to how they were when playback started. |
| LIGHT-004 | There MUST be two modes. In the static mode, the lights keep the colours of the cover. In the dynamic mode, they fade gently between its colours over minutes. |
| LIGHT-005 | The dynamic mode MUST NOT be a light show. A control SHOULD let the user change its speed. |
| LIGHT-006 | The user MUST be able to pick rooms or groups that are already set up in the lighting system. |
| LIGHT-007 | Only interfaces that the maker or project documents may be used. |

## 20. Mixtapes, mixes and syncing

Asked for by the user (2026-12-30). Not started. Open questions are in TBD-027 and TBD-028.

| ID | Requirement |
|---|---|
| MIX-001 | The user MUST be able to put tracks together by hand in a mixtape, and play it (QUE-004). |
| MIX-002 | The menu that opens with a right-click on a track MUST have "Add to Mixtape", with the mixtapes that were used most recently. |
| MIX-003 | The user MUST be able to make a mix automatically from a search, for example for a mood or an energy. |
| MIX-004 | Kvil SHOULD offer mixes for activities, such as running, lifting weights or a quiet afternoon. |
| MIX-005 | Kvil SHOULD derive the energy of a track from its own measurements. |
| SYNC-001 | The user SHOULD be able to copy mixtapes and mixes to a portable music player or to a phone app. |
| SYNC-002 | Syncing MUST be a conscious decision by the user. It MUST NOT start by itself. |
| SYNC-003 | Syncing MUST NOT change the files in the library (PROD-006). |

Neither mixtapes nor mixes may be promoted as the default way to listen (PROD-003).

## 21. Visualizers

Asked for by the user (2026-12-30). Planned as P15, and not started. Open questions are in TBD-026.

| ID | Requirement |
|---|---|
| VIS-001 | Visualizers MUST be a proper feature that is easy to find, unlike the easter egg (VIN-016). Synthwave is the first, and the northern lights the second (VIN-013). |
| VIS-002 | The user MUST be able to choose a default visualizer, and another one for an album or an artist. Kvil MUST remember the choices. |
| VIS-003 | A visualizer SHOULD follow changes in the music through a track. |
| VIS-004 | Visualizers SHOULD use the groove data that Kvil already has. |
| VIS-005 | The northern lights ("Aurora") MUST be seen as by someone who lies on their back and looks north, just over the horizon, so that no landscape shows. The stars MUST be the real ones as seen from Kautokeino, whatever the place of the user, and MUST move and twinkle with the clock and not the music. Constellations MUST keep their shape as they move through the picture. The northern lights MUST be calm: quiet music gives a faint arc, and louder music more light over more of the sky. Strong sounds MAY run along the curtains, but MUST NOT flash. |
