#!/usr/bin/env bash
# Prints the SDK to build with, or nothing to keep the default.
#
# From the macOS 27 SDK on, SwiftUI's @State is a macro whose plugin
# (libSwiftUIMacros) ships with Xcode but not with the Command Line Tools
# (27.3, 2026-12-29), so nothing that uses it compiles there. The newest
# macOS 26 SDK beside it needs no plugin. An SDKROOT already set, Xcode, and
# tools that have the plugin are left alone.
set -euo pipefail
[[ -z "${SDKROOT:-}" ]] || exit 0
DEVELOPER="${SDK_ROOT_DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
[[ "$DEVELOPER" == *CommandLineTools* ]] || exit 0
[[ -z "$(find "$DEVELOPER/usr/lib/swift/host/plugins" -name 'libSwiftUIMacros*' -print -quit 2>/dev/null)" ]] || exit 0
VERSION="${SDK_ROOT_DEFAULT_VERSION:-$(xcrun --show-sdk-version 2>/dev/null || true)}"
MAJOR="${VERSION%%.*}"
[[ "$MAJOR" =~ ^[0-9]+$ ]] && (( MAJOR >= 27 )) || exit 0
SDK="$(find "$DEVELOPER/SDKs" -maxdepth 1 -name 'MacOSX26.*.sdk' 2>/dev/null | sort -V | tail -1)"
if [[ -z "$SDK" ]]; then
  echo "error: the Command Line Tools' macOS $VERSION SDK cannot build SwiftUI (no libSwiftUIMacros), and there is no macOS 26 SDK in $DEVELOPER/SDKs. Install Xcode, or set SDKROOT to a macOS 26 SDK." >&2
  exit 1
fi
echo "building with $(basename "$SDK"): the default macOS $VERSION SDK needs a SwiftUI plugin these tools lack" >&2
echo "$SDK"
