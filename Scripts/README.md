# Scripts

## build.sh
`Scripts/build.sh debug|production` builds, bundles and signs `build/<configuration>/Musica.app` using Command Line Tools.

- Signing is ad-hoc by default. Set `MUSICA_SIGN_IDENTITY` to use a certificate.
- Production builds are optimised and use the hardened runtime.
- The app icon is generated from `Resources/AppIcon.iconset`. `Resources/AppIcon-1024.png` is the full-size artwork and is not used by the build.
- `MUSICA_BUILD_JOBS` limits parallel compile jobs.

Notarization is not covered yet (P9).

## test.sh
`Scripts/test.sh` runs the unit tests and builds and checks both bundles, all in parallel. It exits non-zero if anything fails. Logs are in `.build/logs/`. It never launches the app.

With Command Line Tools, the linker may warn about missing search paths under `CommandLineTools/Developer`. SwiftPM adds these paths itself, and they are harmless. Leave them, rather than hiding linker warnings.

Command Line Tools lack the plugin for SwiftUI's `@State` macro. Use `@ViewState` instead (`Sources/MusicaUI/ViewState.swift`).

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
