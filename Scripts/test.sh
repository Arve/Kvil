#!/bin/bash
# Runs the unit tests and checks both app bundles, in parallel.
# Never launches the app or uses real hardware (TEST-001).
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
logs="$root/.build/logs"
mkdir -p "$logs"

# Three builds run at once; share the cores between them.
jobs=$(( $(sysctl -n hw.ncpu) / 3 ))
[ "$jobs" -ge 1 ] || jobs=1
export KVIL_BUILD_JOBS=$jobs

expect() { # requirement, description, expected, actual
    if [ "$3" = "$4" ]; then
        echo "ok    $1: $2"
    else
        echo "FAIL  $1: $2 (expected '$3', got '$4')"
        failed=1
    fi
}

unit_tests() {
    local args=(--package-path "$root" --scratch-path "$root/.build/test" --jobs "$jobs")
    # SwiftPM sometimes omits the Swift Testing macro folder, which fails the build.
    local plugins
    plugins="$(dirname "$(xcrun --find swift)")/../lib/swift/host/plugins/testing"
    [ ! -d "$plugins" ] || args+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
    # The compiler lists the texts that can be translated. Only changed files are listed again.
    local texts="$root/.build/test/texts"
    mkdir -p "$texts"
    args+=(-Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$texts")
    swift test "${args[@]}" && "$root/Scripts/check-translations.py" "$texts"
}

check_bundle() { # configuration, filename
    local app="$root/build/$1/$2.app" failed=0
    local binary="$app/Contents/MacOS/Kvil" plist="$app/Contents/Info.plist"
    local entitlements sandbox=off

    "$root/Scripts/build.sh" "$1" || return 1

    expect TECH-001 "$1 is Apple silicon only" arm64 "$(lipo -archs "$binary" | xargs)"
    expect TECH-001 "$1 binary minimum macOS" 27.2.1 \
        "$(vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')"
    expect TECH-001 "$1 Info.plist minimum macOS" 27.2.1 \
        "$(plutil -extract LSMinimumSystemVersion raw "$plist")"
    expect TECH-010 "$1 bundle name" Kvil "$(plutil -extract CFBundleName raw "$plist")"
    local icon="$app/Contents/Resources/$(plutil -extract CFBundleIconFile raw "$plist").icns"
    expect TECH-010 "$1 app icon is bundled at full size" 1024 \
        "$(sips -g pixelWidth "$icon" 2>/dev/null | awk '/pixelWidth/ {print $2}')"
    cmp -s "$root/Resources/turn-record.svg" "$app/Contents/Resources/turn-record.svg"
    expect VIN-010 "$1 has the picture for turning the record" 0 $?
    expect UI-040 "$1 has the translations" "en nb nn" \
        "$(cd "$app/Contents/Resources" && echo *.lproj | sed 's/\.lproj//g')"
    expect TECH-007 "$1 bundle identifier" io.github.arve.kvil \
        "$(codesign -dv "$app" 2>&1 | sed -n 's/^Identifier=//p')"
    codesign --verify --strict "$app"
    expect TECH-007 "$1 signature is valid" 0 $?
    if entitlements=$(codesign -d --entitlements - --xml "$app" 2>/dev/null); then
        case "$entitlements" in *com.apple.security.app-sandbox*) sandbox=present ;; esac
    else
        sandbox=unreadable
    fi
    expect TECH-011 "$1 has no sandbox entitlement" off "$sandbox"
    return $failed
}

check_usage() {
    local failed=0 status
    "$root/Scripts/build.sh" nonsense 2>/dev/null
    status=$?
    expect TECH-006 "build.sh rejects unknown configurations" 2 $status
    return $failed
}

# macOS keeps a settings file for every test, and a test that crashes leaves its folder. Only names that
# the tests make are matched, and not the latest, which another run may be using.
clean_up() {
    local h='[0-9A-F]' id
    id="$h$h$h$h$h$h$h$h-$h$h$h$h-$h$h$h$h-$h$h$h$h-$h$h$h$h$h$h$h$h$h$h$h$h"
    find "$HOME/Library/Preferences" -maxdepth 1 -type f -mmin +10 \
        \( -name "kvil-test-$id.plist" -o -name "kvil-test-kvil-$id.plist" \) -delete
    find "$(getconf DARWIN_USER_TEMP_DIR)" -maxdepth 1 -type d -mmin +60 -name "kvil-$id" \
        -exec rm -rf {} +
}

unit_tests >"$logs/unit.log" 2>&1 & unit=$!
check_bundle debug Kvil-debug >"$logs/debug.log" 2>&1 & debug=$!
check_bundle production Kvil >"$logs/production.log" 2>&1 & production=$!

result=0
check_usage || result=1
report() { # name, pid
    if wait "$2"; then
        echo "PASS  $1"
        grep -E '^ok |Test run with|are translated' "$logs/$1.log"
    else
        echo "FAIL  $1 (full log: $logs/$1.log)"
        cat "$logs/$1.log"
        result=1
    fi
}
report unit $unit
report debug $debug
report production $production
clean_up
exit $result
