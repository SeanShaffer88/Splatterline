# Builds Splatterline Windows release artifacts:
#   - Splatterline-Portable.zip   (always)
#   - Splatterline-Setup.exe      (if Inno Setup's iscc.exe is available)
#   - Splatterline-Setup.msi      (if the WiX Toolset v4+ wix.exe is available)
#
# Usage:  powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1

param(
    [string]$GodotExe = "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe",
    [string]$ProjectDir = (Resolve-Path "$PSScriptRoot\.."),
    [string]$OutDir = "",
    [string]$Version = "0.1.0"
)

$ErrorActionPreference = "Stop"
if (-not $OutDir) { $OutDir = Join-Path $ProjectDir "dist" }
$portable = Join-Path $OutDir "portable_x64"
New-Item -ItemType Directory -Force -Path $portable | Out-Null

if (-not (Test-Path $GodotExe)) { throw "Godot not found at $GodotExe (pass -GodotExe)." }

# 1. Export embedded-PCK Windows x64 binary.
$log = Join-Path $OutDir "export.log"
$exe = Join-Path $portable "Splatterline.exe"
$proc = Start-Process -FilePath $GodotExe -ArgumentList @("--headless", "--path", "`"$ProjectDir`"", "--export-release", "`"Windows Desktop`"", "`"$exe`"", "--log-file", "`"$log`"") -Wait -PassThru -NoNewWindow
if (-not (Test-Path $exe)) { Get-Content $log -Tail 30; throw "Export failed (exit $($proc.ExitCode)). See $log" }

# Ship licences for bundled third-party assets next to the binary.
New-Item -ItemType Directory -Force -Path (Join-Path $portable "licenses") | Out-Null
Copy-Item (Join-Path $ProjectDir "assets\characters\LICENSE-Kenney.txt") (Join-Path $portable "licenses\Kenney-CC0.txt") -Force
Copy-Item (Join-Path $ProjectDir "assets\fonts\OFL.txt") (Join-Path $portable "licenses\AtkinsonHyperlegible-OFL.txt") -Force

# 2. Splatterline-Portable.zip
$zip = Join-Path $OutDir "Splatterline-Portable.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $portable "*") -DestinationPath $zip
Write-Host "Built $zip"

# 3. Splatterline-Setup.exe via Inno Setup.
$iscc = Get-Command iscc.exe -ErrorAction SilentlyContinue
if (-not $iscc) {
    foreach ($p in @("C:\Program Files\Inno Setup 7\ISCC.exe", "C:\Program Files (x86)\Inno Setup 6\ISCC.exe")) {
        if (Test-Path $p) { $iscc = Get-Item $p; break }
    }
}
if ($iscc) {
    $isccPath = if ($iscc -is [System.Management.Automation.CommandInfo]) { $iscc.Source } else { $iscc.FullName }
    & $isccPath "/DAppVersion=$Version" "/DSourceDir=$portable" "/O$OutDir" "/FSplatterline-Setup" (Join-Path $ProjectDir "packaging\Splatterline.iss")
    if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed ($LASTEXITCODE)" }
    Write-Host "Built $(Join-Path $OutDir 'Splatterline-Setup.exe')"
} else {
    Write-Warning "Inno Setup (iscc.exe) not found: skipped Splatterline-Setup.exe"
}

# 4. Splatterline-Setup.msi via WiX Toolset v4+.
$wix = Get-Command wix.exe -ErrorAction SilentlyContinue
if ($wix) {
    & $wix.Source build (Join-Path $ProjectDir "packaging\Splatterline.wxs") -arch x64 -d "SourceDir=$portable" -d "Version=$Version" -o (Join-Path $OutDir "Splatterline-Setup.msi")
    if ($LASTEXITCODE -ne 0) { throw "WiX build failed ($LASTEXITCODE)" }
    Write-Host "Built $(Join-Path $OutDir 'Splatterline-Setup.msi')"
} else {
    Write-Warning "WiX Toolset (wix.exe) not found: skipped Splatterline-Setup.msi. Install with: dotnet tool install --global wix"
}

Write-Host "Release artifacts are in $OutDir"
