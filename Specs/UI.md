# UI subsystem specification

Refer to sections 3 and 11 of `../SPECIFICATION.md`.

Key invariants:
- Focused album listening is the primary experience.
- Playlists and random queues are not promoted as the default.
- Album artwork, recently played and genre browsing are supported.
- Now Playing can fill the application window and supports native fullscreen.
- Fullscreen Now Playing prevents sleep/screensaver activation while active, unless turned off in preferences.
- The album page, bottom bar and Home follow `Mockups/p4a-apple-music.png` and `Mockups/p4a-apple-music-home-view.png`, but the sidebar does not (UI-029, UI-030).
- The bottom bar floats over the content. Every page keeps `PlaybackBar.room` free, so its end can scroll clear of the bar.
- Now Playing follows `Mockups/p4a-now-playing.png` (UI-026, UI-027). The vinyl record comes in P8; until then the cover takes its place.
