#!/usr/bin/env bash
# scripts/sdk-root.sh against made-up Command Line Tools folders.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
unset SDKROOT
CLT="$TMP/CommandLineTools"
mkdir -p "$CLT/usr/lib/swift/host/plugins" "$CLT/SDKs/MacOSX14.4.sdk" "$CLT/SDKs/MacOSX26.5.sdk" "$CLT/SDKs/MacOSX26.10.sdk" "$CLT/SDKs/MacOSX27.3.sdk"
pick() { SDK_ROOT_DEVELOPER_DIR="${1:-$CLT}" SDK_ROOT_DEFAULT_VERSION="${2:-27.3}" "$HERE/sdk-root.sh" 2>"$TMP/err"; }
expect() { [[ "$2" == "$3" ]] || { echo "FAIL $1: got '$2', want '$3'"; exit 1; }; echo "PASS $1"; }

expect "27 without the plugin: the newest 26 SDK" "$(pick)" "$CLT/SDKs/MacOSX26.10.sdk"
expect "a default SDK before 27 stays" "$(pick "$CLT" 26.5)" ""
expect "SDKROOT set by the user stays" "$(SDKROOT=/x pick)" ""
mkdir -p "$TMP/Xcode.app/Contents/Developer"
expect "Xcode stays" "$(pick "$TMP/Xcode.app/Contents/Developer")" ""
touch "$CLT/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
expect "tools with the plugin stay" "$(pick)" ""
rm "$CLT/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"
rmdir "$CLT/SDKs/MacOSX26.5.sdk" "$CLT/SDKs/MacOSX26.10.sdk"
if pick >/dev/null; then echo "FAIL no 26 SDK should stop the build"; exit 1; fi
grep -q "Install Xcode" "$TMP/err" || { echo "FAIL the error does not say what to do"; exit 1; }
echo "PASS no 26 SDK: stops and says what to do"
