#!/usr/bin/env bash
# Builds aibtw and wraps it in an ad-hoc signed .app: dist/tower/<name>.app.
# VARIANT=dev (default) has its own bundle id, so it never shares the released
# app's record of what was looked at. VARIANT=release is what gets published.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VARIANT="${VARIANT:-dev}"
VERSION="$(tr -d '[:space:]' < "$ROOT/TOWER_VERSION")"
if [[ "$VARIANT" == release ]]; then
  CONFIG=release NAME="AI Barracks Tower" ID=com.aibarracks.aibtw LABEL="$VERSION"
else
  CONFIG=debug NAME="aibtw-dev" ID=com.aibarracks.aibtw.dev LABEL=dev
fi
APP="$ROOT/dist/tower/$NAME.app"

# Same workaround as package-app.sh (docs/known-issues.md #9).
if [[ -z "${SWIFTPM_CUSTOM_LIBS_DIR:-}" ]] \
   && [[ -n "$(find /Library/Developer/CommandLineTools/usr/lib/swift/pm -name '*.private.swiftinterface' -print -quit 2>/dev/null)" ]]; then
  "$ROOT/scripts/make-toolchain-fix.sh" >&2
  export SWIFTPM_CUSTOM_LIBS_DIR="$ROOT/.toolchain-fix"
fi
swift build -c "$CONFIG" --package-path "$ROOT" --disable-keychain --product AIBTower
BIN="$(swift build -c "$CONFIG" --package-path "$ROOT" --disable-keychain --show-bin-path)/AIBTower"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AIBTower"
cp "$ROOT/Packaging/TowerIcon.icns" "$APP/Contents/Resources/TowerIcon.icns"
cp "$ROOT/Packaging/Info.plist" "$APP/Contents/Info.plist"
set_plist() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$APP/Contents/Info.plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :$1 $3 $2" "$APP/Contents/Info.plist"; }
set_plist CFBundleExecutable AIBTower string
set_plist CFBundleIdentifier "$ID" string
set_plist CFBundleName "$NAME" string
set_plist CFBundleDisplayName "$NAME" string
set_plist CFBundleShortVersionString "$VERSION" string
set_plist CFBundleVersion "$(git -C "$ROOT" rev-list --count HEAD)" string
set_plist CFBundleIconFile TowerIcon string
set_plist AIBVersionLabel "$LABEL" string
set_plist AIBSourceCommit "$(git -C "$ROOT" rev-parse HEAD)" string
set_plist AIBSourceDirty "$([[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no | grep -v '\.DS_Store$' || true)" ]] && echo false || echo true)" bool
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
"$APP/Contents/MacOS/AIBTower" --selftest | tail -1
echo "built: $APP ($LABEL, build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"))"
