#!/bin/bash
# Rebuilds the README images (docs/hero.png, docs/tour.gif, docs/screenshots/*) from a
# test build of the app driven against the fake tenant. No real tenant or workbook is used.
#
#   App/Native/Showcase/make-showcase.sh SHOTS_DIR
#
# SHOTS_DIR holds the PNG snapshots from a test run (see App/Native/Sources/TestDriver.swift).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
SHOTS="${1:?usage: make-showcase.sh SHOTS_DIR}"
DOCS="$REPO/docs"
mkdir -p "$DOCS/screenshots"

FLAGS=()
DEV="$(xcode-select -p)"
if [ -z "${SDKROOT:-}" ] && [ "$DEV" = "/Library/Developer/CommandLineTools" ]; then
  SDK="$(ls -d "$DEV"/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
  [ -n "$SDK" ] && FLAGS+=(-sdk "$SDK")
fi
BIN="${TMPDIR:-/tmp}/xa-showcase"
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} -o "$BIN" "$HERE/showcase.swift"
"$BIN" "$SHOTS" "$DOCS"

# Gallery screenshots at a README-friendly width
for f in 01-home 02-bulk-form 03-preview 04-pro-locked 06-message-trace 07-compromise-check 08-category; do
  sips -Z 1600 "$SHOTS/$f.png" --out "$DOCS/screenshots/$f.png" >/dev/null
done
sips -Z 1100 "$SHOTS/09-import-2.png" --out "$DOCS/screenshots/09-import.png" >/dev/null
sips -Z 1000 "$SHOTS/05-upgrade-2.png" --out "$DOCS/screenshots/05-upgrade.png" >/dev/null
sips -Z 1600 "$DOCS/hero.png" --out "$DOCS/hero.png" >/dev/null
echo "✅ $DOCS"
