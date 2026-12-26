# Creates the NordLite desktop shortcut (runs as administrator: OpenVPN needs it to set routes).
param([ValidateSet('en','it')][string]$Lang)
$lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'NordLite.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
$s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$s.Arguments = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSScriptRoot\gui.ps1`""
if ($Lang) { $s.Arguments += " -Lang $Lang" }
$s.WorkingDirectory = $PSScriptRoot
. "$PSScriptRoot\icon.ps1"
$ico = "$PSScriptRoot\nordlite.ico"
# the file is in use while NordLite is open, so only create it once
if (-not (Test-Path $ico)) { Save-LockIcon $ico }
$s.IconLocation = "$ico,0"
$s.Save()
$bytes = [IO.File]::ReadAllBytes($lnk)
$bytes[0x15] = $bytes[0x15] -bor 0x20   # "Run as administrator" flag
[IO.File]::WriteAllBytes($lnk, $bytes)
Write-Host "Shortcut created: $lnk"
