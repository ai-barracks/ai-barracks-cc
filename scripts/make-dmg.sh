#!/usr/bin/env bash
# Wraps the release app (VARIANT=release ./scripts/package-app.sh) in a
# compressed DMG with an /Applications link. Local only: publishing is a
# separate, explicit step (docs/RELEASE.md).
# "make-dmg.sh tower" does the same for aibtw (package-tower.sh, docs/TOWER.md).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "${1:-}" == tower ]]; then
  VERSION="$(tr -d '[:space:]' < "$ROOT/TOWER_VERSION")"
  APP="$ROOT/dist/tower/AI Barracks Tower.app"
  DMG="$ROOT/dist/tower/AI-Barracks-Tower-$VERSION.dmg"
  VOLUME="aibtw $VERSION" BUILD=package-tower.sh
else
  VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
  APP="$ROOT/dist/release/AI Barracks CommandCenter 2.app"
  DMG="$ROOT/dist/release/AI-Barracks-CommandCenter-$VERSION.dmg"
  VOLUME="CommandCenter $VERSION" BUILD=package-app.sh
fi

[[ -d "$APP" ]] || { echo "build first: VARIANT=release ./scripts/$BUILD" >&2; exit 1; }
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/aibcc-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
shasum -a 256 "$DMG"
