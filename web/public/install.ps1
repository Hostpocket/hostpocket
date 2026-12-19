# Tether installer for Windows — terminal one-liner:
#
#   irm https://hostpocket.vercel.app/install.ps1 | iex
#
# Downloads the prebuilt app from GitHub Releases, installs it under
# %LOCALAPPDATA%\Tether, adds Start Menu + Desktop shortcuts, and launches it.
# One-time — the app then keeps itself updated (WinSparkle).
$ErrorActionPreference = 'Stop'
$dl   = 'https://hostpocket-stats.vercel.app/dl'
$rel  = "$dl/windows.zip?src=installer"  # anonymous count, then redirects to GitHub Releases
# Opted out → fetch straight from GitHub: no analytics request at all.
if ($env:DO_NOT_TRACK -or $env:HOSTPOCKET_NO_TELEMETRY) {
  $rel = 'https://github.com/ggaryaman12/tether-releases/releases/latest/download/tether-windows.zip'
  # Windows has its own latest version: a release may not cover every system.
  try {
    $v = (Invoke-RestMethod -TimeoutSec 8 -Uri 'https://raw.githubusercontent.com/ggaryaman12/tether-releases/main/versions.json').windows
    if ($v -match '^[0-9.]+$') { $rel = "https://github.com/ggaryaman12/tether-releases/releases/download/v$v/tether-windows.zip" }
  } catch {}
}
$stage = 'start'

# Anonymous install progress (start / downloaded / ok / fail + failing stage).
# No IP stored. Opt out: set DO_NOT_TRACK=1 or HOSTPOCKET_NO_TELEMETRY=1.
function Ping($step, $at = '') {
  if ($env:DO_NOT_TRACK -or $env:HOSTPOCKET_NO_TELEMETRY) { return }
  try {
    $osv = [Environment]::OSVersion.Version.Build
    $arch = $env:PROCESSOR_ARCHITECTURE
    Invoke-WebRequest -UseBasicParsing -TimeoutSec 3 -Uri "$dl/install-${step}?via=ps1&os=windows&arch=$arch&osv=$osv&at=$at" | Out-Null
  } catch {}
}
trap { Ping 'fail' $stage; break }
Ping 'start'
$dest = Join-Path $env:LOCALAPPDATA 'Tether'
$tmp  = Join-Path $env:TEMP ('tether-' + [guid]::NewGuid().ToString('N') + '.zip')

Write-Host "> Downloading Tether for Windows..." -ForegroundColor Green
$stage = 'download'
Invoke-WebRequest -Uri $rel -OutFile $tmp
Ping 'downloaded'
$stage = 'install'

# Unpack into a staging folder and validate BEFORE touching the current
# install, so a bad or partial download never destroys a working copy.
$stagingDir = Join-Path $env:LOCALAPPDATA ('Tether-new-' + [guid]::NewGuid().ToString('N'))   # same volume as $dest, so the swap is a rename
Expand-Archive -Path $tmp -DestinationPath $stagingDir -Force
Remove-Item $tmp -Force
if (-not (Get-ChildItem -Path $stagingDir -Recurse -Filter 'tether.exe' | Select-Object -First 1)) {
  Remove-Item -Recurse -Force $stagingDir
  throw 'tether.exe not found in archive'
}

# Close a running copy, then swap old -> backup, new -> place.
Get-Process tether -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
Write-Host "> Installing to $dest ..." -ForegroundColor Green
$backup = "$dest.old"
if (Test-Path $backup) { Remove-Item -Recurse -Force $backup }
if (Test-Path $dest) { Move-Item $dest $backup }
try {
  Move-Item $stagingDir $dest
} catch {
  if (Test-Path $backup) { Move-Item $backup $dest }   # roll back
  throw
}

$exe = Get-ChildItem -Path $dest -Recurse -Filter 'tether.exe' | Select-Object -First 1
if (-not $exe) { throw 'tether.exe not found in archive' }

# Start Menu + Desktop shortcuts.
$ws = New-Object -ComObject WScript.Shell
foreach ($dir in @(
    [Environment]::GetFolderPath('Programs'),
    [Environment]::GetFolderPath('Desktop'))) {
  $lnk = $ws.CreateShortcut((Join-Path $dir 'Tether.lnk'))
  $lnk.TargetPath = $exe.FullName
  $lnk.WorkingDirectory = $exe.DirectoryName
  $lnk.Save()
}

$stage = 'launch'
Write-Host "> Launching Hostpocket..." -ForegroundColor Green
try {
  Start-Process $exe.FullName
} catch {
  # The old copy stays until the new one has started.
  if (Test-Path $backup) { Remove-Item -Recurse -Force $dest; Move-Item $backup $dest; Write-Host '> Your previous version is back in place.' }
  throw
}
if (Test-Path $backup) { Remove-Item -Recurse -Force $backup -ErrorAction SilentlyContinue }
Ping 'ok'
Write-Host "> Done. Hostpocket updates itself automatically from now on." -ForegroundColor Green
Write-Host "> Reopen it anytime from the Start Menu or the 'Tether' desktop shortcut." -ForegroundColor Green
Write-Host "> On your phone: scan the QR in the app, or open https://hostpocket-app.vercel.app/?src=installer" -ForegroundColor Green
