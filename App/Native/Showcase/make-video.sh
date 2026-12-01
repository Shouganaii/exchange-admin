#!/bin/bash
# Renders the 30-second promo video from test-build screenshots (demo tenant only).
#
#   App/Native/Showcase/make-video.sh SHOTS_DIR [OUT.mp4]
#
# Output defaults to dist/Exchange-Admin-promo.mp4 (silent), plus -music.mp4 with the original
# soundtrack, the soundtrack as a WAV, and a poster frame PNG.
# To use a different track, replace the audio of the silent copy in any video editor.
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

# Original soundtrack (synthesized in soundtrack.swift, so no music license is needed),
# added to a second copy: OUT-music.mp4, plus the music alone as a WAV for editing.
swiftc -O ${FLAGS[@]+"${FLAGS[@]}"} -o "$BIN-soundtrack" "$HERE/soundtrack.swift"
"$BIN-soundtrack" "$OUT" "${OUT%.mp4}-music.mp4" "$(dirname "$OUT")/Exchange-Admin-soundtrack.wav"
