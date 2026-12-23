# Architecture

**Status:** The app shell exists. Do not treat the suggested subsystem boundaries below as approved module names.

## Current modules
Swift package, defined in `Package.swift`:
- `MusicaApp`: executable entry point and scenes only.
- `MusicaUI`: views and app lifecycle.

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

Detailed design decisions remain to be documented.
