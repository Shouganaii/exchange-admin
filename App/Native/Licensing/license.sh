#!/bin/bash
# Issues and checks Exchange Admin Pro license keys.
#
#   license.sh keygen                       create the signing key (once) in your login Keychain
#   license.sh public                       print the public key to put in Sources/License.swift
#   license.sh issue --name "Jane Doe" --email jane@example.com [--plan pro|team] [--seats 1] [--months 12]
#   license.sh verify XA1.…                 check a key the way the app does
#
# The private signing key lives only in your Keychain (item "Exchange Admin license signing").
# Never commit it, paste it into chat or put it on a website. Back it up in your password
# manager: if it's lost, you can't issue keys that existing copies of the app accept.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SERVICE="Exchange Admin license signing"
ACCOUNT="ed25519"
BIN="${TMPDIR:-/tmp}/xa-license-tool"

build() {
  local flags=()
  local dev; dev="$(xcode-select -p)"
  if [ -z "${SDKROOT:-}" ] && [ "$dev" = "/Library/Developer/CommandLineTools" ]; then
    local sdk; sdk="$(ls -d "$dev"/SDKs/MacOSX26*.sdk 2>/dev/null | sort -V | tail -1)"
    [ -n "$sdk" ] && flags+=(-sdk "$sdk")
  fi
  if [ ! -x "$BIN" ] || [ "$HERE/LicenseTool.swift" -nt "$BIN" ] || [ "$HERE/../Sources/License.swift" -nt "$BIN" ]; then
    swiftc -O -parse-as-library ${flags[@]+"${flags[@]}"} -o "$BIN" "$HERE/LicenseTool.swift" "$HERE/../Sources/License.swift"
  fi
}

private_key() {
  security find-generic-password -s "$SERVICE" -a "$ACCOUNT" -w 2>/dev/null || {
    echo "No signing key in your Keychain yet. Run: $0 keygen" >&2; exit 1; }
}

build
case "${1:-}" in
  keygen)
    if security find-generic-password -s "$SERVICE" -a "$ACCOUNT" >/dev/null 2>&1; then
      echo "A signing key already exists. Replacing it would invalidate every key you've issued." >&2; exit 1
    fi
    security add-generic-password -s "$SERVICE" -a "$ACCOUNT" -w "$("$BIN" keygen)" -U
    echo "✅ Signing key saved in your login Keychain (\"$SERVICE\")."
    echo "Public key (put this in Sources/License.swift → LicenseKey.publicKey):"
    private_key | "$BIN" public
    ;;
  public)  private_key | "$BIN" public ;;
  issue)   shift; private_key | "$BIN" issue "$@" ;;
  verify)  shift; "$BIN" verify "$@" ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac
