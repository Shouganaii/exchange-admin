#!/bin/bash
# ────────────────────────────────────────────────────────────────
# One-time setup. Double-click after copying the ExchangeAdminScripts folder
# to a new Mac (safe to run again at any time).
#
#   1. Installs PowerShell 7 via Homebrew if it's missing
#   2. Installs the ExchangeOnlineManagement + ImportExcel modules
#   3. Builds Exchange Admin.app (needs the Xcode command line tools; skipped if
#      they're missing and a built app is already here)
#   4. Makes every launcher double-clickable (and clears the download quarantine)
#   5. Builds or upgrades both workbooks to the current layout, keeping your rows
# ────────────────────────────────────────────────────────────────
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/microsoft/powershell/7:$PATH"
cd "$(dirname "$0")" || exit 1
HERE="$(pwd)"

step() { printf "\n\033[36m▸ %s\033[0m\n" "$1"; }
ok()   { printf "  \033[32m✅ %s\033[0m\n" "$1"; }
fail() { printf "  \033[31m❌ %s\033[0m\n" "$1"; read -r -p "Press Enter to close"; exit 1; }

echo "──────────────────────────────────────────────"
echo "  Exchange Admin Tools: setup"
echo "  Folder: $HERE"
echo "──────────────────────────────────────────────"

step "PowerShell 7"
if command -v pwsh >/dev/null 2>&1; then
  ok "Found $(pwsh -NoLogo -NoProfile -c '$PSVersionTable.PSVersion.ToString()')"
elif command -v brew >/dev/null 2>&1; then
  echo "  Installing with Homebrew (you may be asked for your Mac password)..."
  brew install --cask powershell || fail "Homebrew install failed. Install manually: https://aka.ms/powershell"
  ok "Installed"
else
  fail "PowerShell 7 isn't installed and Homebrew isn't available. Install it from https://aka.ms/powershell, then run Setup again."
fi

step "PowerShell modules"
pwsh -NoLogo -NoProfile -c '
  foreach ($m in "ExchangeOnlineManagement","ImportExcel") {
    $have = Get-Module -ListAvailable $m | Sort-Object Version -Descending | Select-Object -First 1
    if ($have) { Write-Host "  ✅ $m $($have.Version)" -ForegroundColor Green; continue }
    Write-Host "  📦 Installing $m..." -ForegroundColor Yellow
    Install-Module $m -Scope CurrentUser -Force -AllowClobber
    Write-Host "  ✅ $m installed" -ForegroundColor Green
  }' || fail "Module install failed"

step "Exchange Admin.app"
chmod +x "$HERE/App/Native/build.sh"
if xcrun --find swiftc >/dev/null 2>&1; then
  echo "  Building (seals the engine scripts and settings.json inside the app)..."
  "$HERE/App/Native/build.sh" >/dev/null || fail "Build failed. Run App/Native/build.sh in Terminal to see why."
  ok "Built and signed"
elif [ -d "$HERE/Exchange Admin.app" ]; then
  ok "Using the app that's already here (install the Xcode command line tools to rebuild it: xcode-select --install)"
else
  fail "The Xcode command line tools are needed to build the app. Run: xcode-select --install, then run Setup again."
fi

step "Launchers"
find "$HERE" -name "*.command" -exec chmod +x {} \;
chmod +x "$HERE/App/Tests/run-tests.sh" 2>/dev/null
xattr -dr com.apple.quarantine "$HERE" 2>/dev/null
ok "All launchers are ready"

step "Workbooks (layout upgrade, rows kept)"
pwsh -NoLogo -NoProfile -File "./DistributionList/ResetDistroWorkbook.ps1" -KeepData -Force
pwsh -NoLogo -NoProfile -File "./SharedCalendar/ResetCalendarWorkbook.ps1" -KeepData -Force

echo
echo "──────────────────────────────────────────────"
echo "  All set. Double-click 'Exchange Admin.app' to start the app."
echo "  Tip: drag it to your Dock for one-click access."
echo "  Security settings: copy App/settings.example.json to App/settings.json,"
echo "  then run Setup again so the policy is sealed into the app."
echo "──────────────────────────────────────────────"
read -r -p "Press Enter to close"
