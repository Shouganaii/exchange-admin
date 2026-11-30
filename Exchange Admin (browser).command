#!/bin/bash
# Browser version of Exchange Admin, with a visible console. The native
# Exchange Admin.app is the recommended way to run it on a Mac (no network port);
# use this only for troubleshooting. Close the window or press Ctrl+C to stop.
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/microsoft/powershell/7:$PATH"
cd "$(dirname "$0")" || exit 1
if ! command -v pwsh >/dev/null 2>&1; then
  echo "❌ PowerShell 7 (pwsh) isn't installed. Double-click Setup.command first."
  read -r -p "Press Enter to close"; exit 1
fi
pwsh -NoLogo -NoProfile -File "./App/Server.ps1"
