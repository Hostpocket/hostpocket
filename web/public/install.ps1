# Tether installer for Windows — terminal one-liner:
#
#   irm https://tether-topaz-ten.vercel.app/install.ps1 | iex
#
# Downloads the prebuilt app from GitHub Releases, installs it under
# %LOCALAPPDATA%\Tether, adds Start Menu + Desktop shortcuts, and launches it.
# One-time — the app then keeps itself updated (WinSparkle).
$ErrorActionPreference = 'Stop'
$rel  = 'https://web-logs.vercel.app/dl/windows.zip?src=installer'  # anonymous count, then redirects to GitHub Releases
$dest = Join-Path $env:LOCALAPPDATA 'Tether'
$tmp  = Join-Path $env:TEMP ('tether-' + [guid]::NewGuid().ToString('N') + '.zip')

Write-Host "> Downloading Tether for Windows..." -ForegroundColor Green
Invoke-WebRequest -Uri $rel -OutFile $tmp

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

Write-Host "> Launching Tether..." -ForegroundColor Green
Start-Process $exe.FullName
Write-Host "> Done. Tether will update itself automatically from now on." -ForegroundColor Green
