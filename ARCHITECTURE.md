# Architecture

**Status:** The app shell exists. Do not treat the suggested subsystem boundaries below as approved module names.

## Current modules
Swift package, defined in `Package.swift`:
- `MusicaApp`: executable entry point and scenes only.
- `MusicaUI`: views and app lifecycle. Uses `Library` only through its public interface.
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

A scan lists files, compares size and modification time with the database, reads only what differs, then regroups. Files that disappear are marked missing, not deleted, so corrections and album identity survive moves, removed folders and offline drives.

Grouping always runs over the whole library, but only differences are written. An album keeps its database ID while it keeps most of its tracks.

Other subsystem design remains to be documented.
