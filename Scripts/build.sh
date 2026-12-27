#!/bin/bash
# Builds, bundles and signs Kvil.app (TECH-003, TECH-006, TECH-007, TECH-008).
set -euo pipefail

usage() {
    echo "Usage: $0 debug|production" >&2
    echo "  KVIL_SIGN_IDENTITY  signing identity (default: ad-hoc)" >&2
    echo "  KVIL_BUILD_JOBS     maximum parallel compile jobs" >&2
    exit 2
}

[ $# -eq 1 ] || usage
case "$1" in
    debug) swift_config=debug ;;
    production) swift_config=release ;;
    *) usage ;;
esac
config=$1

root=$(cd "$(dirname "$0")/.." && pwd)
identity=${KVIL_SIGN_IDENTITY:--}
jobs=${KVIL_BUILD_JOBS:-$(sysctl -n hw.ncpu)}

# Each configuration has its own scratch folder, so both can build at once.
swift_args=(--package-path "$root" --scratch-path "$root/.build/$config"
    --configuration "$swift_config" --product KvilApp --jobs "$jobs")
swift build "${swift_args[@]}"
binary="$(swift build "${swift_args[@]}" --show-bin-path)/KvilApp"

out="$root/build/$config"
app="$out/Kvil.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Kvil"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$root"/Resources/*.svg "$app/Contents/Resources/"
cp -R "$root"/Resources/*.lproj "$app/Contents/Resources/"  # UI-040
iconutil --convert icns --output "$app/Contents/Resources/AppIcon.icns" \
    "$root/Resources/AppIcon.iconset"

sign_args=(--force --sign "$identity")
if [ "$config" = production ]; then
    sign_args+=(--options runtime)
    [ "$identity" = - ] || sign_args+=(--timestamp)
fi
codesign "${sign_args[@]}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
