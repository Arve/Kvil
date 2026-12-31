# Scripts

## build.sh
`Scripts/build.sh debug|production` builds, bundles and signs `build/debug/Kvil-debug.app` or `build/production/Kvil.app` using Command Line Tools.

- Signing is ad-hoc by default. Set `KVIL_SIGN_IDENTITY` to use a certificate.
- Production builds are optimised and use the hardened runtime.
- The app icon is generated from `Resources/AppIcon.iconset`. `Resources/AppIcon-1024.png` is the full-size artwork and is not used by the build.
- `KVIL_BUILD_JOBS` limits parallel compile jobs.

Notarization is not covered yet (P9).

## test.sh
`Scripts/test.sh` runs the unit tests and builds and checks both bundles, all in parallel. It exits non-zero if anything fails. Logs are in `.build/logs/`. It never launches the app. At the end it deletes settings files and temporary folders that earlier test runs left behind.

With Command Line Tools, the linker may warn about missing search paths under `CommandLineTools/Developer`. SwiftPM adds these paths itself, and they are harmless. Leave them, rather than hiding linker warnings.

Command Line Tools lack the plugin for SwiftUI's `@State` macro. Use `@ViewState` instead (`Sources/KvilUI/ViewState.swift`).

## Metal compiler setup
Needed for compiling `.metal` files in P8, not for P1. Command Line Tools alone do not include the compiler. The Xcode GUI is not required (TECH-004), but Xcode must be installed.

Run in Terminal:

```sh
XCODE=/Applications/Xcode.app/Contents/Developer
sudo "$XCODE/usr/bin/xcodebuild" -license
sudo "$XCODE/usr/bin/xcodebuild" -runFirstLaunch
"$XCODE/usr/bin/xcodebuild" -downloadComponent MetalToolchain
```

Verify:

```sh
DEVELOPER_DIR="$XCODE" xcrun metal --version
```

A version number means it works. `xcrun --find metal` is not enough: it can succeed while the toolchain is missing.

Setting `DEVELOPER_DIR` per command avoids changing the system-wide `xcode-select` setting.

## Translations
Write new texts in English in the code, as `Text("…")` or `String(localized: "…")`, and add them to `Localizable.strings` in each folder `Resources/<language>.lproj`. Words that depend on a number go through `LibraryText.count` and into `Localizable.stringsdict`. `Scripts/test.sh` names what is missing (`check-translations.py`). To add a language, copy the folder `Resources/nb.lproj`, and add its code to the check in `Scripts/test.sh`.

## The stars
`Scripts/pack-stars.py` makes the text in `Sources/KvilVinyl/StarData.swift` from `hyg_v44.csv`, which is in the [HYG database](https://codeberg.org/astronexus/hyg). It is only needed if the list changes.
