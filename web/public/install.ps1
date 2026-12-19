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

# Close a running copy, then replace.
Get-Process tether -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500
if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force -Path $dest | Out-Null

Write-Host "> Installing to $dest ..." -ForegroundColor Green
Expand-Archive -Path $tmp -DestinationPath $dest -Force
Remove-Item $tmp -Force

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
Start-Process $exe.FullName
Ping 'ok'
Write-Host "> Done. Hostpocket updates itself automatically from now on." -ForegroundColor Green
Write-Host "> Reopen it anytime from the Start Menu or the 'Tether' desktop shortcut." -ForegroundColor Green
Write-Host "> On your phone: scan the QR in the app, or open https://hostpocket-app.vercel.app/?src=installer" -ForegroundColor Green
