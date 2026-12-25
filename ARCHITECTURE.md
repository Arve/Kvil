# Architecture

**Status:** Describes what is built. Recommendations have no module yet; do not treat the suggested subsystem boundaries below as approved module names.

## Current modules
Swift package, defined in `Package.swift`:
- `MusicaApp`: executable entry point and scenes only.
- `MusicaVinyl`: draws the record with Metal. Knows nothing about the library or playback.
- `MusicaUI`: views and app lifecycle. Uses `Library` only through its public interface, and `MusicaNetwork` only for the media server.
- `MusicaPlayback`: queue, decoding, outputs and volume. No UI, and no dependency on the library.
- `MusicaNetwork`: finds and controls WiiM devices and serves files to them. Knows nothing about the queue or the library.
- `MusicaLibrary`: roots, scanning, metadata, album grouping and the database. No UI.

Add other modules when their phase begins.

## Architectural constraints
- Keep playback independent of UI.
- Keep output sinks modular and capability-driven.
- Separate library metadata, measurements, normalization policy and output capability.
- Keep WiiM UPnP server and control point responsibilities distinct.
- Keep Metal vinyl rendering separate from audio processing.
- Do not add dependencies without approval.

## Suggested subsystem boundaries
- App lifecycle and UI
- Library scanning and metadata
- Persistent database
- Audio decoding and playback
- Output sink abstraction
- Normalization and measurement
- UPnP Media Server
- UPnP Control Point / WiiM integration
- Recommendations
- Metal vinyl renderer

## Library module
- `Library` (actor): the public interface. One worker runs scans in order, so there is a single writer.
- `FolderWalk`: lists audio files. Skips hidden items and symbolic links.
- `AudioFileReader`: reads tags, audio properties and the quick fingerprint. Opens files read-only.
- `AlbumGrouper`: pure function from tracks, roots and folder rules to albums and suggestions.
- `LibraryStore` (actor): owns the SQLite connection. Writes in batches and only what changed.
- `FolderMonitor`: FSEvents wrapper.
- `AudioMeasurer`: the full pass over one file: fingerprint, R128 loudness and groove data. Uses the vendored libebur128 (`CEBUR128`).
- `Sidecar`: writes and reads the `.r128x.json` file of each folder.
- `LoudnessLog`: reads `.r128x.log` files from other programs.

A scan lists files, compares size and modification time with the database, reads only what differs, then regroups. Files that disappear are marked missing, not deleted, so corrections and album identity survive moves, removed folders and offline drives.

- `Search`, `SearchIndex`: in-memory search and ranking.
- `CoverStore` (actor): finds, scales and caches covers, two at a time so they never crowd out playback. Reads FLAC pictures itself, because AVFoundation does not report them.

Grouping always runs over the whole library, but only differences are written. An album keeps its database ID while it keeps most of its tracks.

## UI module
- `AppSession`: owns the library model, player, browser state, media keys and window state. Lives as long as the app.
- `Browser`: section, navigation path, search text and type-to-find.
- `KeyAction`: decides what keys without a menu shortcut do. Space is not a menu shortcut, because that would block spaces in the search field.
- `MediaCenter`: macOS media keys and Control Center, faked in tests. The position is sent only when it jumps; macOS moves the slider in between. When seeking is off, the position is still sent but the seek command is disabled.
- `CoverBackdrop`: the playing album's cover, blurred once at a small size and scaled up, behind Now Playing.
- `PlaybackBar`: one per page, as a bottom inset. A single bar over the navigation stack ends up behind opened pages.
- `FolderTree`: the file browser's folders, built from the library and never from the disk.
- `InfoEditor`: the state of the Edit Info sheet. Only fields the user changed are saved.
- `Browser.Place`: the section and pages, saved at every change and restored at launch.

## Playback module
- `Player` (main actor): the public interface. Owns the queue, output selection, volumes and notices.
- `Normalization`: turns an album's loudness into one gain (section 8).
- `PlaybackQueue`: value type with the album and queue rules.
- `OutputSink`: protocol that plays a list of tracks and declares capabilities. It works at track level, so a WiiM is a sink too.
- `LocalSink`: plays on this Mac. Each start decodes on its own dispatch queue, so slow reads never delay controls. Up to 20 seconds are held in memory.
- `SinkClock`: where playback is, as heard. An output sets it at every buffer and it moves by itself in between, so nothing has to report time. `Player.position` reads it when a view asks.
- Seeking starts a new run partway into the current track, with the rest of the queue behind it. Events and clock readings of the old run are then ignored.
- `DecodePipeline`: turns files into one continuous stream of buffers.
- `EngineRenderer`: `AVAudioEngine` on one device. App volume is a gain on the player.
- `AudioDeviceSource`: lists outputs and reports changes. Faked in tests.

When headphones are unplugged, macOS can change the default output before removing the old one. `Player` waits 0.5 seconds before following the default, so music does not jump to the speakers.

## WiiM output
- `WiiMFinder`: finds devices with Bonjour. `WiiMDirectory` is its protocol, faked in tests.
- `WiiMDevice`: control point for one device. Its playlist service plays (D-058), UPnP controls, and the WiiM API gives status and volume (D-054).
- `MediaServer`: serves the original files, read-only. It runs only while a WiiM is chosen, and only for tracks handed to the device, under random addresses.
- `NetworkOutput`: an `OutputSink` with devices, a volume of its own and reports about what else it plays.
- `WiiMSink`: commands only note what is wanted. One worker compares that with the device and sends one request at a time.
- `Player` uses the local sink or the network output, depending on the chosen output. Changing between them starts a new run at the same place.
- A WiiM in use stays listed when Bonjour loses sight of it. When it counts as lost is in D-060.

## Media server for other players
Separate from `MediaServer`, which lends files to a WiiM that Musica controls.
- `LibraryServer`: runs the server and applies the rules. `LibrarySharing` is its protocol, faked in tests.
- `SharingPolicy`: the rules as a value: where the server is open (D-067). WiiM devices come from `Player`.
- `DeviceAccess`, `Neighbours`: ask once about other devices, remember the answer, and recognise and name devices (D-069).
- `SearchSocket`, `ServerSearch`: hear searches on UDP port 1900 and answer them.
- `ServerDescription`: the UPnP documents and actions. The library is still empty there.
- `SharingModel`, `SharingPrompt`: the switch in Settings, and the dialog about a new device.

Other subsystem design remains to be documented.

## Things that move
SwiftUI lays out the whole window for every change, so views that change several times a second are AppKit or Metal views that need no layout: `PositionControl` and `VinylDisplay` (D-073).

## Vinyl
- `VinylLayout`: speed and sides. `VinylGrooves`: turns the stored levels into a surface: one row of levels for each turn, and a profile from the centre to the edge.
- `VinylShader`: finds the turn of the music under each pixel, so louder passages look rougher. The light stands still while the record turns.
- `VinylLight`: where the user points, as direction and height. `VinylLabel`: the cover, or colours and text.
- `VinylDisplay`: the view on screen. It draws only while something moves. `RecordView` in `MusicaUI` gives it the playing side and the light.
- Waiting between sides happens in `Player`, which does not know about records: `MusicaUI` tells it which tracks end a side (`sideEnds`), and the output gets the music only up to there (D-074).
