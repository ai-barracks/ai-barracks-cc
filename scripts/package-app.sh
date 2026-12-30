#!/usr/bin/env bash
# Build AIBCCPoC with SwiftPM (Command Line Tools only) and wrap it in an
# ad-hoc signed .app. The PoC must always run as an .app so TSM/IME and
# resource lookup behave like a shipped app (acceptance-criteria §8).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# VARIANT=dev (default): AIBCC-PoC.app, the build self-tests and the bench
# drive. VARIANT=release: the shipped v2 (own bundle id, so it installs
# next to v1 and never shares the dev build's daemon or settings).
VARIANT="${VARIANT:-dev}"
MIN_FREE_GB="${MIN_FREE_GB:-3}"
DATA_VOLUME="${DATA_VOLUME:-/System/Volumes/Data}"
EXEC_NAME="AIBCCPoC"
DAEMON_NAME="AIBCCPtyDaemon"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
if [[ "$VARIANT" == release ]]; then
  CONFIG="${CONFIG:-release}"
  APP_NAME="AI Barracks CommandCenter 2"
  BUNDLE_ID="com.aibarracks.commandcenter2"
  DISPLAY_NAME="AI Barracks CommandCenter 2"
  SHORT_NAME="CommandCenter 2"
  DIST="$ROOT/dist/release"
else
  CONFIG="${CONFIG:-debug}"
  APP_NAME="AIBCC-PoC"
  DIST="$ROOT/dist"
fi
APP="$DIST/$APP_NAME.app"

free_gb() {
  df -g "$DATA_VOLUME" | awk 'NR==2 { print $4 }'
}

require_disk() {
  local stage="$1" free
  free="$(free_gb)"
  if (( free < MIN_FREE_GB )); then
    echo "abort($stage): ${free}GB free < ${MIN_FREE_GB}GB" >&2
    exit 2
  fi
  echo "disk($stage): ${free}GB free"
}

use_toolchain_fix() {
  # Stale 2024 private interfaces in the CLT break manifest compilation on
  # this Mac (docs/known-issues.md #9). Route SwiftPM to a sanitized mirror.
  if [[ -z "${SWIFTPM_CUSTOM_LIBS_DIR:-}" ]] \
     && [[ -n "$(find /Library/Developer/CommandLineTools/usr/lib/swift/pm -name '*.private.swiftinterface' -print -quit 2>/dev/null)" ]]; then
    "$ROOT/scripts/make-toolchain-fix.sh" >&2
    export SWIFTPM_CUSTOM_LIBS_DIR="$ROOT/.toolchain-fix"
  fi
}

use_buildable_sdk() {
  # The Command Line Tools' macOS 27 SDK cannot build SwiftUI (see the script).
  local sdk
  sdk="$("$ROOT/scripts/sdk-root.sh")"
  if [[ -n "$sdk" ]]; then export SDKROOT="$sdk"; fi
}

build_binary() {
  # Build first as its own command so a compile failure stops the script
  # instead of being masked by a later successful --show-bin-path.
  # --disable-keychain: without it SwiftPM blocks on a keychain lookup for
  # github.com while downloading the binary artifact (observed 2026-10-31).
  swift build -c "$CONFIG" --package-path "$ROOT" --disable-keychain
}

bin_path() {
  swift build -c "$CONFIG" --package-path "$ROOT" --disable-keychain --show-bin-path
}

assemble_bundle() {
  local bin_dir="$1"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$bin_dir/$EXEC_NAME" "$APP/Contents/MacOS/$EXEC_NAME"
  # PTY daemon helper (the default backend; --backend=exec opts out); the app finds it next to itself.
  cp "$bin_dir/$DAEMON_NAME" "$APP/Contents/MacOS/$DAEMON_NAME"
  cp "$ROOT/Packaging/Info.plist" "$APP/Contents/Info.plist"
  cp "$ROOT/Packaging/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  local plist="$APP/Contents/Info.plist" buddy=/usr/libexec/PlistBuddy
  "$buddy" -c "Add :CFBundleIconFile string AppIcon" "$plist"
  "$buddy" -c "Set :CFBundleVersion $(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)" "$plist"
  # Binds an installed app to its source (Codex build-84 review: no commit
  # in the build record meant a release could not be tied to one).
  "$buddy" -c "Add :AIBSourceCommit string $(source_commit)" "$plist"
  "$buddy" -c "Add :AIBSourceDirty bool $(source_dirty)" "$plist"
  # What the sidebar shows: VERSION_LABEL=2.0.0-beta.10 for a published
  # build, else the VERSION file; "dev" for a development build.
  if [[ "$VARIANT" == release ]]; then
    "$buddy" -c "Add :AIBVersionLabel string ${VERSION_LABEL:-$VERSION}" "$plist"
  else
    "$buddy" -c "Add :AIBVersionLabel string dev" "$plist"
  fi
  if [[ "$VARIANT" == release ]]; then
    "$buddy" -c "Set :CFBundleIdentifier $BUNDLE_ID" "$plist"
    "$buddy" -c "Set :CFBundleName $SHORT_NAME" "$plist"
    "$buddy" -c "Set :CFBundleDisplayName $DISPLAY_NAME" "$plist"
    "$buddy" -c "Set :CFBundleShortVersionString $VERSION" "$plist"
  fi
  # aibcc://session?… (App/SessionLink.swift): the released app only, so a
  # development build never takes a link meant for it.
  if [[ "$VARIANT" == release ]]; then
    "$buddy" -c "Add :CFBundleURLTypes array" -c "Add :CFBundleURLTypes:0 dict" -c "Add :CFBundleURLTypes:0:CFBundleURLName string $BUNDLE_ID.session" \
      -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes array" -c "Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string aibcc" "$plist"
  fi
  # SwiftPM resource bundles (libghostty-spm Ghostty resources, terminfo).
  local bundle
  for bundle in "$bin_dir"/*.bundle; do
    [[ -e "$bundle" ]] && cp -R "$bundle" "$APP/Contents/Resources/"
  done
  cp -R "$ROOT/Renderer/dist" "$APP/Contents/Resources/MarkdownRenderer"
  cp -R "$ROOT/Fixtures" "$APP/Contents/Resources/Fixtures"
}

sign_bundle() {
  # Nested code is signed before the outer app; --deep is not used.
  local nested
  while IFS= read -r -d '' nested; do
    codesign --force --sign - "$nested"
  done < <(find "$APP/Contents" -type d -name '*.framework' -print0)
  codesign --force --sign - "$APP/Contents/MacOS/$DAEMON_NAME"
  codesign --force --sign - "$APP"
  codesign --verify --strict --verbose=1 "$APP"
}

source_commit() { git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown; }

# Tracked changes other than Finder's .DS_Store make the build unreproducible.
source_dirty() {
  if git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null | grep -qv '\.DS_Store$'; then
    echo true
  else
    echo false
  fi
}

write_build_info() {
  local ghostty_ref
  ghostty_ref="$(find "$ROOT/.build/checkouts" -maxdepth 2 -name Ghostty.ref -exec cat {} \; 2>/dev/null | head -1 || true)"
  cat > "$DIST/build-info.json" <<JSON
{
  "built_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "config": "$CONFIG",
  "variant": "$VARIANT",
  "version": "$VERSION",
  "version_label": "${VERSION_LABEL:-$VERSION}",
  "build": "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")",
  "source_commit": "$(source_commit)",
  "source_dirty": $(source_dirty),
  "executable_sha256": "$(shasum -a 256 "$APP/Contents/MacOS/$EXEC_NAME" | awk '{print $1}')",
  "swift": "$(swift --version 2>&1 | head -1 | sed 's/"/\\"/g')",
  "libghostty_spm": "2.2.2026103001",
  "ghostty_upstream_ref": "${ghostty_ref:-unknown}",
  "app_size_kb": $(du -sk "$APP" | awk '{print $1}'),
  "build_dir_size_kb": $(du -sk "$ROOT/.build" | awk '{print $1}'),
  "disk_free_gb": $(free_gb)
}
JSON
  cat "$DIST/build-info.json"
}

main() {
  require_disk start
  mkdir -p "$DIST"
  use_toolchain_fix
  use_buildable_sdk
  build_binary
  local bin_dir
  bin_dir="$(bin_path)"
  assemble_bundle "$bin_dir"
  sign_bundle
  write_build_info
  require_disk end
  echo "built: $APP"
}

main "$@"
