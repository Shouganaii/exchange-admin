#!/bin/bash
# Renders the 30-second promo video from test-build screenshots (demo tenant only).
#
#   App/Native/Showcase/make-video.sh SHOTS_DIR [OUT.mp4]
#
# Output defaults to dist/Exchange-Admin-promo.mp4 (plus a poster frame PNG beside it).
# The video is silent; add a royalty-free music track in any video editor.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
SHOTS="${1:?usage: make-video.sh SHOTS_DIR [OUT.mp4]}"
OUT="${2:-$REPO/dist/Exchange-Admin-promo.mp4}"
mkdir -p "$(dirname "$OUT")"

FLAGS=()
DEV="$(xcode-select -p)"
if [ -z "${SDKROOT:-}" ] && [ "$DEV" = "/Library/Developer/CommandLineTools" ]; then
  SDK="$(ls -d "$DEV"/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
  [ -n "$SDK" ] && FLAGS+=(-sdk "$SDK")
fi
BIN="${TMPDIR:-/tmp}/xa-video"
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} -o "$BIN" "$HERE/video.swift"
"$BIN" "$SHOTS" "$OUT" "${OUT%.mp4}-poster.png"
