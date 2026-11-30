#!/bin/bash
# Double-click to clear users_distro.xlsx back to a blank template (backup kept).
# Runs ResetDistroWorkbook.ps1 from this folder (works wherever the ExchangeAdminScripts folder lives).
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/microsoft/powershell/7:$PATH"
cd "$(dirname "$0")" || exit 1

if ! command -v pwsh >/dev/null 2>&1; then
  echo "❌ PowerShell 7 (pwsh) isn't installed. Double-click Setup.command first."
  read -r -p "Press Enter to close"
  exit 1
fi

pwsh -NoLogo -NoProfile -File "./ResetDistroWorkbook.ps1" "$@"
echo
read -r -p "Done. Press Enter to close this window"
