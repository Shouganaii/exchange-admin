#!/bin/bash
# Packages Exchange Admin as a drag-to-install disk image: dist/Exchange Admin <version>.dmg
#
#   App/Native/package.sh                                   → ad-hoc signed (fine on this Mac)
#   App/Native/package.sh --sign "Developer ID Application: Contoso (TEAMID)" --notarize PROFILE
#                                                           → signed and notarized for other Macs
#
# PROFILE is a notarytool keychain profile, created once with:
#   xcrun notarytool store-credentials PROFILE --apple-id you@contoso.com --team-id TEAMID
# The installed app keeps its workbooks in ~/Documents/Exchange Admin and its
# activity log in ~/Library/Application Support/Exchange Admin.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SIGN="-"
PROFILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --sign)     SIGN="$2"; shift 2 ;;
    --notarize) PROFILE="$2"; shift 2 ;;
    *) echo "Unknown option $1"; exit 2 ;;
  esac
done
if [ -n "$PROFILE" ] && [ "$SIGN" = "-" ]; then echo "Notarizing needs --sign with a Developer ID certificate."; exit 2; fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$HERE/Info.plist")"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
DIST="$REPO/dist"
DMG="$DIST/Exchange Admin $VERSION.dmg"
mkdir -p "$DIST"

echo "▸ Building the app"
"$HERE/build.sh" --sign "$SIGN" --out "$STAGE" | sed 's/^/  /'

echo "▸ Laying out the disk image"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me first.txt" <<TXT
Exchange Admin $VERSION

Install
  Drag "Exchange Admin" onto the Applications folder, then open it from Applications.

Needs
  • macOS 13 or later
  • PowerShell 7: https://aka.ms/powershell (or: brew install --cask powershell)
  • An Exchange Online admin account (Recipient Management or higher)
  The first launch installs the ExchangeOnlineManagement and ImportExcel PowerShell
  modules for your user from the PowerShell Gallery if they're missing (one time, ~1 minute).

Where things are kept
  • Workbooks (users_distro.xlsx, users_calendar.xlsx): ~/Documents/Exchange Admin
  • Activity log and Excel reports: ~/Library/Application Support/Exchange Admin

Nothing runs in the background and the app opens no network port. Quitting it signs
you out of Exchange Online.
TXT

echo "▸ Creating $DMG"
rm -f "$DMG"
hdiutil create -volname "Exchange Admin" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG" -quiet
if [ "$SIGN" != "-" ]; then codesign --force --timestamp -s "$SIGN" "$DMG"; fi

if [ -n "$PROFILE" ]; then
  echo "▸ Notarizing (a few minutes)"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

shasum -a 256 "$DMG" | sed 's/^/  sha256 /'
echo "✅ $DMG"
