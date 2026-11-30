#!/bin/bash
# Builds a portable copy of Exchange Admin for a flash drive: the app with PowerShell 7
# and the ExchangeOnlineManagement + ImportExcel modules sealed inside its signature, so
# it runs on an Apple silicon Mac with nothing installed and refuses to start if any of
# it is altered. Its data stays on each Mac (~/Documents/Exchange Admin), never on the drive.
#
#   App/Native/portable.sh                          → dist/Exchange Admin Portable/
#   App/Native/portable.sh --dest /Volumes/MYUSB    → also copies the folder to the drive
#   App/Native/portable.sh --sign "Developer ID Application: Contoso (TEAMID)"
#
# Uses this Mac's PowerShell install and the newest installed versions of the modules.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SIGN="-"
DEST=""
while [ $# -gt 0 ]; do
  case "$1" in
    --sign) SIGN="$2"; shift 2 ;;
    --dest) DEST="$2"; shift 2 ;;
    *) echo "Unknown option $1"; exit 2 ;;
  esac
done

PWSH="$(command -v pwsh || true)"
[ -n "$PWSH" ] || { echo "PowerShell 7 isn't installed on this Mac."; exit 1; }
PSHOME_DIR="$(dirname "$(readlink -f "$PWSH")")"
file "$PSHOME_DIR/pwsh" | grep -q arm64 || { echo "The installed PowerShell isn't the Apple silicon build."; exit 1; }
MODULES="$("$PWSH" -NoLogo -NoProfile -c 'foreach ($m in "ExchangeOnlineManagement","ImportExcel") { $x = Get-Module -ListAvailable $m | Sort-Object Version -Descending | Select-Object -First 1; if (-not $x) { throw "$m is not installed" }; $x.ModuleBase }')"

OUT="$REPO/dist/Exchange Admin Portable"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

echo "▸ Building the app"
"$HERE/build.sh" --sign "$SIGN" --out "$STAGE" | sed 's/^/  /'
APP="$STAGE/Exchange Admin.app"
RUNTIME="$APP/Contents/Resources/Runtime"

echo "▸ Sealing PowerShell $("$PWSH" -NoLogo -NoProfile -c '$PSVersionTable.PSVersion.ToString()') and modules inside"
ditto --norsrc --noextattr "$PSHOME_DIR" "$RUNTIME/PowerShell"
while IFS= read -r base; do
  [ -n "$base" ] || continue
  name="$(basename "$(dirname "$base")")"; ver="$(basename "$base")"
  echo "  $name $ver"
  ditto --norsrc --noextattr "$base" "$RUNTIME/Modules/$name/$ver"
done <<< "$MODULES"
# Re-sign only the outer app: PowerShell's own files keep Microsoft's signatures (its
# JIT entitlements must not be replaced), and the app's seal now covers every file.
SIGN_ARGS=(--force --options runtime -s "$SIGN")
[ "$SIGN" != "-" ] && SIGN_ARGS+=(--timestamp)
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"
echo "  Signature verified"

echo "▸ Laying out $OUT"
rm -rf "$OUT"; mkdir -p "$OUT"
ditto --norsrc --noextattr "$APP" "$OUT/Exchange Admin.app"
cp "$HERE/Portable/Readme.txt" "$OUT/"
du -sh "$OUT" | sed 's/^/  /'

if [ -n "$DEST" ]; then
  [ -d "$DEST" ] || { echo "$DEST isn't mounted."; exit 1; }
  TARGET="$DEST/Exchange Admin Portable"
  echo "▸ Copying to $TARGET"
  mkdir -p "$TARGET"
  rm -rf "$TARGET/Exchange Admin.app"
  ditto --norsrc --noextattr "$OUT/Exchange Admin.app" "$TARGET/Exchange Admin.app"
  cp "$OUT/Readme.txt" "$TARGET/"
  dot_clean -m "$TARGET/Exchange Admin.app" 2>/dev/null || true   # drop AppleDouble ._ files on FAT/exFAT drives
  codesign --verify --deep --strict "$TARGET/Exchange Admin.app" && echo "  Signature verified on the drive"
fi
echo "✅ Done"
