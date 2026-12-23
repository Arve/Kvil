# Scripts

Build and signing scripts will be added when the app target and build system are established.

Required eventual behaviour:
- Debug and production build selection.
- Shell-based build using Xcode command-line tools.
- Ad-hoc signing for local builds.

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
