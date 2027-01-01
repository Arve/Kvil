# Needlecam (abandoned)

> **Warning: this flickers strongly and fast.** It can be harmful to people with photosensitive epilepsy. No setting has been shown to be safe.

An experiment from 2027-01-01: a ride inside the groove of a record, drawn from the samples of the music and in time with it. It was abandoned because it is too chaotic, and because of the flicker. It is kept on this branch only, and is not meant to be merged. Kvil does not use it.

**What can be changed:** downsampling (1:1 to 1:4096), camera height, field of view, and looking up or down. Points keep their distance along the groove, so fewer points also mean a slower ride.

- `Sources/Groove`: the sound with fewer and fewer points, and the drawing with Metal.
- `Sources/Needlecam`: the app, and `--measure` and `--pictures` for checking it without a sound.
- `Sources/ABTest`: a copy of `Tools/ABTest` with silent playback at half speed and a steadier clock.

**To run it:** `mkdir -p Data`, then `python3 playlist.py` and `./build.sh`, and open the app. The list is made from the most played tracks in Kvil's own library, which is only read. The list and the results hold names and paths, so git ignores them.

**To test it:** `swift test`. The tests use synthetic sound. With only the Command Line Tools, SwiftPM may need the plugin path that `Scripts/test.sh` uses.
