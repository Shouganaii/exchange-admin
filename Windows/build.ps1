<#
  Builds Exchange Admin for Windows: dist\windows\ExchangeAdmin.exe, one self-contained file.

    pwsh Windows/build.ps1               release build
    pwsh Windows/build.ps1 -Test         test build (ExchangeAdmin-Test.exe: can load the fake tenant; never distribute)

  Needs the .NET 8 SDK and PowerShell 7 (to download the modules from the PowerShell Gallery).
  Steps: stage Payload\ (engine scripts, interface, modules) → write manifest.sha256 (checked
  at every launch) → dotnet publish as a single file.
#>
param(
    [switch]$Test,
    [string]$Out = (Join-Path $PSScriptRoot ".." "dist" "windows"),
    [switch]$SkipModules   # reuse modules already in Payload\Modules
)
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$repo = Split-Path $here
$payload = Join-Path $here "Payload"

Write-Host "▸ Staging the engine and interface"
$keepModules = $SkipModules -and (Test-Path (Join-Path $payload "Modules"))
Get-ChildItem $payload -ErrorAction SilentlyContinue | Where-Object { -not ($keepModules -and $_.Name -eq "Modules") } | Remove-Item -Recurse -Force
$app = New-Item -ItemType Directory -Force (Join-Path $payload "Engine" "App")
foreach ($f in "Core.ps1", "Host.ps1", "Engine.ps1", "Import.ps1", "settings.example.json") { Copy-Item (Join-Path $repo "App" $f) $app }
Copy-Item (Join-Path $repo "App" "Operations") (Join-Path $app "Operations") -Recurse
$settings = Join-Path $repo "App" "settings.json"
if (Test-Path $settings) { Copy-Item $settings $app }   # organization policy, sealed into the exe
foreach ($d in "Shared", "DistributionList", "SharedCalendar") { New-Item -ItemType Directory -Force (Join-Path $payload "Engine" $d) | Out-Null }
Copy-Item (Join-Path $repo "Shared" "ExchangeAdmin.psm1") (Join-Path $payload "Engine" "Shared")
Copy-Item (Join-Path $repo "DistributionList" "ResetDistroWorkbook.ps1") (Join-Path $payload "Engine" "DistributionList")
Copy-Item (Join-Path $repo "SharedCalendar" "ResetCalendarWorkbook.ps1") (Join-Path $payload "Engine" "SharedCalendar")
Copy-Item (Join-Path $repo "App" "ui") (Join-Path $payload "ui") -Recurse

if (-not $keepModules) {
    Write-Host "▸ Downloading ExchangeOnlineManagement and ImportExcel (pinned versions)"
    $mods = New-Item -ItemType Directory -Force (Join-Path $payload "Modules")
    Save-Module ExchangeOnlineManagement -RequiredVersion 3.10.1 -Path $mods -Repository PSGallery
    Save-Module ImportExcel -RequiredVersion 7.8.10 -Path $mods -Repository PSGallery
    # Windows PowerShell 5.1 half of the Exchange module: never loaded by PowerShell 7
    Get-ChildItem (Join-Path $mods "ExchangeOnlineManagement") -Directory -Recurse -Filter netFramework | Remove-Item -Recurse -Force
    Get-ChildItem $mods -Recurse -Filter PSGetModuleInfo.xml | Remove-Item -Force
}

Write-Host "▸ Writing the integrity manifest"
$lines = Get-ChildItem $payload -Recurse -File | Sort-Object FullName | ForEach-Object {
    "{0}  {1}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash, [IO.Path]::GetRelativePath($payload, $_.FullName).Replace('/', '\')
}
Set-Content (Join-Path $here "manifest.sha256") $lines -Encoding utf8NoBOM
Write-Host "  $($lines.Count) files"

Write-Host "▸ Publishing ($(if ($Test) { 'test' } else { 'release' }) build)"
$flag = if ($Test) { "true" } else { "false" }
dotnet publish (Join-Path $here "ExchangeAdmin.csproj") -c Release -o $Out "-p:XaTesting=$flag" --nologo
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }
$exe = Get-ChildItem $Out -Filter "ExchangeAdmin*.exe" | Sort-Object LastWriteTime -Descending | Select-Object -First 1
Write-Host ("✅ {0} ({1:N0} MB)" -f $exe.FullName, ($exe.Length / 1MB))
Write-Host ("   SHA-256 {0}" -f (Get-FileHash $exe.FullName -Algorithm SHA256).Hash)
