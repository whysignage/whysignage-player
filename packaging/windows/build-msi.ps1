param(
    [string]$Version = "2.25.0"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path "$PSScriptRoot\..\.."
Set-Location $RepoRoot

flutter build windows --release

$ReleaseDir = Join-Path $RepoRoot "build\windows\x64\runner\Release"
if (-not (Test-Path $ReleaseDir)) {
    throw "Flutter Windows Release bundle missing at $ReleaseDir"
}

$OutMsi = Join-Path $RepoRoot "whysignage-player-$Version-x64.msi"
wix build "$PSScriptRoot\whysignage-player.wxs" `
    -d "ReleaseDir=$ReleaseDir" `
    -o $OutMsi

Write-Host "Built installer: $OutMsi"
