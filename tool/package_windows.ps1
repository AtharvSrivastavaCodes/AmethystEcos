# Builds the Windows release bundle on a Windows host with Visual Studio
# (Desktop development with C++) and the Flutter SDK.
#
# Usage (PowerShell from the repository root):
#   ./tool/package_windows.ps1
#
# Output:
#   dist/<version>/windows/AmethystEcos-<version>-win-x64.zip
#   dist/<version>/windows/AmethystEcos-<version>-win-x64.exe  (copy of the app
#     executable; run it from the extracted ZIP folder with the DLLs and data)

$ErrorActionPreference = "Stop"

$Version = (Select-String -Path "pubspec.yaml" -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' |
    Select-Object -First 1).Matches[0].Groups[1].Value
if (-not $Version) { throw "Could not read version from pubspec.yaml" }

flutter build windows --release

$ReleaseDir = "build/windows/x64/runner/Release"
if (-not (Test-Path "$ReleaseDir/amethystecos.exe")) {
    throw "Missing $ReleaseDir/amethystecos.exe. Run: flutter build windows --release"
}

$OutDir = "dist/$Version/windows"
$BundleName = "AmethystEcos-$Version-win-x64"
$BundleDir = Join-Path $OutDir $BundleName
$ZipPath = Join-Path $OutDir "$BundleName.zip"
$ExeName = "$BundleName.exe"

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
if (Test-Path $BundleDir) { Remove-Item -Recurse -Force $BundleDir }

Copy-Item -Recurse $ReleaseDir $BundleDir
Rename-Item (Join-Path $BundleDir "amethystecos.exe") $ExeName
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path (Join-Path $BundleDir "*") -DestinationPath $ZipPath
Copy-Item (Join-Path $BundleDir $ExeName) (Join-Path $OutDir $ExeName) -Force

Get-FileHash -Algorithm SHA256 $ZipPath, (Join-Path $OutDir $ExeName) |
    ForEach-Object { "{0}  {1}" -f $_.Hash.ToLower(), (Split-Path $_.Path -Leaf) } |
    Set-Content -Path (Join-Path $OutDir "SHA256SUMS")

Write-Host "Windows bundle: $ZipPath"
