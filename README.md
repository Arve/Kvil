# Kvil

Kvil (nynorsk for "rest") is a local-first macOS music player for focused, album-oriented listening. It works without cloud services, telemetry or an account, and never modifies your original audio files.

**Pronunciation:** /kʋiːl/. In English, say "kveel": one syllable that rhymes with "feel", with the *k* pronounced.

**Status:** early development. The app scans music folders and groups albums. You can browse by album, artist, genre and folder, search, correct metadata, and play albums without gaps on any output of the Mac or on a WiiM. Volume normalization is optional. The full window player shows the album as a turning vinyl record, drawn from the music itself. If you turn it on, the WiiM Home app can browse the library through Kvil's media server. Next are more local recommendations.

## Build and test
Requires an Apple silicon Mac with macOS 27.2.1 or later and Xcode Command Line Tools.

To use Kvil:

```sh
Scripts/build.sh production
open build/production/Kvil.app
```

To work on it, make a debug build. It has another file name, so that you do not open it by mistake:

```sh
Scripts/build.sh debug
open build/debug/Kvil-debug.app
```

To run the tests:

```sh
Scripts/test.sh
```

## Start here
1. Read `AGENTS.md`.
2. Read `SPECIFICATION.md`.
3. Read `TASKS.md`.
4. Before implementing a feature, read its relevant file under `Specs/`.

The specification is a draft. Items marked `TBD` must not be guessed by an implementation agent.

## Documentation hierarchy
- `AGENTS.md`: instructions for coding agents.
- `SPECIFICATION.md`: product-wide requirements.
- `ARCHITECTURE.md`: modules, their boundaries and how they work.
- `DECISIONS.md`: settled decisions and rationale.
- `TASKS.md`: current implementation status.
- `PORTING.md`: ideas for Linux and Windows, and the rules on copyright for such work. Nothing is planned yet.
- `SECURITY.md`: how to report a security problem privately.
- `Specs/`: subsystem details.
- `Documentation/User/`: documentation for users, such as [how to search](Documentation/User/Search.md).
- `Schemas/`: machine-readable data contracts.
- `Sources/`, `Resources/`: application code and bundle metadata. `Resources/turn-record.svg` is the picture on the button that turns the record over; the app uses the file as it is, in one colour.
- `Scripts/`: build, signing and test scripts, and toolchain setup.
- `Tests/`: test fixtures and testing rules.
- `ThirdParty/`: approved vendored source.

## Licence
Copyright (C) 2026 Arve (https://github.com/Arve).

This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3, as published by the Free Software Foundation. It comes without any warranty. See `LICENSE`.

**The name and icon as trademarks.** Under section 7(e) of the licence, no rights are granted under trademark law to use the name Kvil or its icon. Under section 7(c), modified versions must be marked in reasonable ways as different from the original. Forks are welcome; please give them a name and an icon of their own.

The copyright holder may also distribute Kvil under other terms, for example through an app store. That does not change your rights to this source code under the GPL.

`ThirdParty/libebur128` has its own licence, in `ThirdParty/libebur128/COPYING`.

The stars in `Sources/KvilVinyl/StarData.swift` come from the [HYG database](https://codeberg.org/astronexus/hyg) 4.4 by David Nash, under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). They were selected, rounded and packed for Kvil, and that file is under the same licence.

Code from others is not accepted for now.
