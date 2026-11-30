#!/bin/bash
# Builds Exchange Admin.app: the native SwiftUI window plus the PowerShell engine
# (App/Core.ps1, Host.ps1, Engine.ps1, Operations/, settings.json, Shared/, the
# workbook reset scripts) sealed
# inside the bundle, so code signing covers the scripts too.
#
#   App/Native/build.sh                     → builds "Exchange Admin.app" next to Setup.command (ad-hoc signed)
#   App/Native/build.sh --sign "Developer ID Application: Contoso (TEAMID)"
#   App/Native/build.sh --test --out DIR    → test build that can load the fake tenant (never distribute)
#
# Needs the Xcode command line tools (xcode-select --install).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
OUT="$REPO"
SIGN="-"
FLAGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --sign) SIGN="$2"; shift 2 ;;
    --out)  OUT="$2"; shift 2 ;;
    --test) FLAGS+=(-D XA_TESTING); shift ;;
    *) echo "Unknown option $1"; exit 2 ;;
  esac
done

APP="$OUT/Exchange Admin.app"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

# The Command Line Tools for macOS 27 don't include Xcode's SwiftUI macro plugin, which the
# macOS 27 SDK needs; with just those tools, build against the newest macOS 26 SDK they ship.
DEV="$(xcode-select -p)"
if [ -z "${SDKROOT:-}" ] && [ "$DEV" = "/Library/Developer/CommandLineTools" ]; then
  OLD_SDK="$(ls -d "$DEV"/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
  [ -n "$OLD_SDK" ] && FLAGS+=(-sdk "$OLD_SDK")
fi

echo "▸ Compiling"
for arch in arm64 x86_64; do
  swiftc -O -parse-as-library -target "$arch-apple-macos13.0" ${FLAGS[@]+"${FLAGS[@]}"} \
    -o "$BUILD/ExchangeAdmin-$arch" "$HERE"/Sources/*.swift
done
lipo -create -output "$BUILD/ExchangeAdmin" "$BUILD/ExchangeAdmin-arm64" "$BUILD/ExchangeAdmin-x86_64"

echo "▸ Assembling $APP"
STAGE="$BUILD/Exchange Admin.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources/Engine/App" "$STAGE/Contents/Resources/Engine/Shared"
cp "$BUILD/ExchangeAdmin" "$STAGE/Contents/MacOS/ExchangeAdmin"
cp "$HERE/Info.plist" "$STAGE/Contents/Info.plist"
cp "$HERE/AppIcon.icns" "$STAGE/Contents/Resources/AppIcon.icns"
cp "$HERE/theme.json" "$STAGE/Contents/Resources/theme.json"   # colors and motion (edit, then rebuild)
ENGINE="$STAGE/Contents/Resources/Engine"
cp "$REPO/App/Core.ps1" "$REPO/App/Host.ps1" "$REPO/App/Engine.ps1" "$REPO/App/Import.ps1" "$REPO/App/settings.example.json" "$ENGINE/App/"
cp -R "$REPO/App/Operations" "$ENGINE/App/Operations"
[ -f "$REPO/App/settings.json" ] && cp "$REPO/App/settings.json" "$ENGINE/App/settings.json"
cp "$REPO/Shared/ExchangeAdmin.psm1" "$ENGINE/Shared/"
mkdir -p "$ENGINE/DistributionList" "$ENGINE/SharedCalendar"
cp "$REPO/DistributionList/ResetDistroWorkbook.ps1" "$ENGINE/DistributionList/"
cp "$REPO/SharedCalendar/ResetCalendarWorkbook.ps1" "$ENGINE/SharedCalendar/"

echo "▸ Signing ($([ "$SIGN" = "-" ] && echo "ad-hoc" || echo "$SIGN"))"
SIGN_ARGS=(--force --deep --options runtime -s "$SIGN")
[ "$SIGN" != "-" ] && SIGN_ARGS+=(--timestamp)
codesign "${SIGN_ARGS[@]}" "$STAGE"
codesign --verify --deep --strict "$STAGE"

rm -rf "$APP"
mkdir -p "$OUT"
cp -R "$STAGE" "$APP"
echo "✅ Built $APP"
