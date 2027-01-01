# Library subsystem specification

Refer to sections 5 and 9 of `../SPECIFICATION.md`.

Key invariants:
- Original audio files are immutable.
- Metadata corrections live in the application database.
- Selected folders are monitored and can be fully rescanned.
- Every successfully scanned track has complete R128 and ReplayGain results.
- Measurement failures are explicit; never fabricate results.
- Sidecar scan results and database records must be reconciled.

## Implementation notes (P2)
- Database: `~/Library/Application Support/Kvil/Library.sqlite`. Schema changes are appended to `LibraryStore.migrations`; never edit an existing migration.
- Scanned extensions: flac, m4a, mp3, aac, wav, wave, aif, aiff, aifc, caf.
- WAV: AVFoundation exposes title, artist and genre, but not album, album artist or disc number. Such tracks rely on inferred albums (5.2.2) or corrections.
- At launch, local folders are checked for changes. Network folders are checked when accessed through `Library.checkFolder`, on rescan, or when they come back online (LIB-008).
- Sibling folders with the same disc number, or clashing disc and track numbers, are suggested rather than merged.
- An unmounted folder is recognised by its missing path or a different volume identifier.
- Folders are listed eight at a time, because each listing on a network share waits for a reply. Never block a Swift concurrency thread while waiting for this; it deadlocks under load.
- Tracks stay "not measured" until P5.

## Implementation notes (P4)
- Schema 2 makes one scan reread ALAC and AAC files without a genre, to pick up the older iTunes `gnre` tag.
- Scaled covers are cached in `~/Library/Caches/Kvil/Covers`; chosen covers are in `~/Library/Application Support/Kvil/Covers`. "No cover" is remembered too, until the files change or the album is opened.
- Images in a folder count in any format that macOS can read. The usual names come first (`cover`, `folder`, `front`, `album`, `artwork`), or else the only image there is. A damaged image counts as none (META-023).
- Album art found online is in `~/Library/Application Support/Kvil/FoundArt`, with a row in `found_art` (schema 8). A row without a file means that the user removed it, so a search of folders leaves that album alone.
- All text tags are in `tags`, each distinct name and value once, and `track_tags` (schema 18, META-028). Names are in capitals, as macOS reports them: `TXXX:MUSICBRAINZ ALBUM ID` in MP3 and AIFF, `COM.APPLE.ITUNES.MUSICBRAINZ ALBUM ID` in M4A, `MUSICBRAINZ_ALBUMID` in FLAC.
- `CoverStore.identifiers` collects the IDs for a search (META-029). `RipLog` reads logs only then, and not in folders that hold other albums too. `disc_releases` keeps what MusicBrainz has said about a disc. A disc that it does not know is asked about again next time.
- Album art is saved in music folders by `FolderArt` (META-009), as an exact copy of what Kvil keeps, which is always JPEG and at most 1400 pixels. Kvil keeps its own copy. The file is opened with `O_EXCL`, so macOS refuses to replace one. If the same image is there already, nothing is reported.
- `Album/CD1` and `Album/CD2` get one image in `Album`. `Album - CD1` and `Album - CD2` get one each, because the folder above them holds other albums. Other albums in several folders are skipped, and so are folders that hold more than one album, or that are above what the user has added.
- `AlbumArt.json`, beside the database, holds the log of the last run and what each online search answered. An answer counts only while the album has the same artist and title.
- Opening an album on a network folder checks that folder for changes, at most every five minutes (LIB-008).
- Schema 3 records which version of the tag reader last read each file. Raise `AudioFileReader.version` when more tags are read, and the next scan rereads older files once.
- **Scan Everything Again** (LIB-014) needs no table of its own. `tag_reader = 0` makes the next scan read a file again, and `sound_version = -1` makes the full pass measure it from the beginning. New loudness values then win over those beside the music, because the database record matches the file (9.2). Tracks that failed are tried again.
- A correction equal to the tag is not stored. A batch of corrections is applied completely or not at all, with one regrouping.
- Folder rules match exact folders. The UI adds the subfolders before making a rule, so folders added later are not covered.
- The full pass (`Loudness.swift`, `AudioMeasurer.swift`) reads each file into memory once, for fingerprint, loudness and groove data. It uses six files at a time, or one while music plays, and stops while a scan runs. Results are saved in batches of up to eight.
- A file that decodes to at least half a second less than it declares is a scan failure, because some decoders stop at damaged data without an error.
- Any change of size or date discards a measurement, because only the full fingerprint proves that the audio is the same.
- Logs match files by exact name. Unmatched rows are tried again when files in the folder change; known rows are not, because the audio may have changed since.
- Sidecars (`Sidecar.swift`) are only written with `Library(writesSidecars:)`. The same results always give the same bytes, and the database keeps a digest of each file without its time, so unchanged files are not written again. All folders are checked when Kvil starts, after a scan of a whole music folder, and after albums have been regrouped. A scan of a single folder checks only that one, and while Kvil measures, only the folders of the albums just measured are checked. Changes that Kvil makes itself cause no scan.
- Values read from a sidecar are kept in `log_values` with their fingerprint. When the pass finds the same fingerprint, those values are used.
- When a folder is renamed, the sidecar with the old name stays. Kvil never deletes files beside the music.
- `Library(measuresLoudness:)` is off by default so that other tests do not wait for it.
- Favorites and chosen covers follow an album when it is merged into another.
- Languages set by the user are in `album_languages` (schema 10, META-026), as ISO 639 codes with spaces between. `zxx` means instrumental. `is_own` marks an album tagged by itself, which tagging its artist or folder leaves alone. Languages of single tracks are in `track_languages` (schema 11, META-027). Without a row there, the track follows its album. Ratings are in `ratings` (schema 9).
- Schema 6 gives artists an identity (D-063). `LibraryStore.assignArtists` runs after every grouping and when the library is opened. Spellings are compared exactly since schema 7 (D-065). To join artists by hand, point a row of `artist_spellings` at another artist and set `by_user`. To separate artists with the same name, set `artist_id` and `artist_by_user` on the album. The next run does the rest, and never changes these rows.
