# Installs NordLite into Program Files and creates the desktop shortcut.
# Windows asks for administrator rights once, here. After that the shortcut starts
# NordLite elevated through a scheduled task, without any prompt.
#   install.ps1 [-Lang it]     install or update
#   install.ps1 -Uninstall     remove program, task, shortcut and app blocks
param([ValidateSet('en','it')][string]$Lang, [switch]$Uninstall, [switch]$Quiet)
$ErrorActionPreference = 'Stop'

$me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($Lang) { $arguments += " -Lang $Lang" }
    if ($Uninstall) { $arguments += ' -Uninstall' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments -Wait
    exit
}

# only admins can write here: required, because this code runs elevated without a prompt
$dest = "$env:ProgramFiles\NordLite"
$lnk  = Join-Path ([Environment]::GetFolderPath('Desktop')) 'NordLite.lnk'

try {
    # close running NordLite windows (the VPN connection itself stays as it is)
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*NordLite*gui.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Get-Process NordLite -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 500

    if ($Uninstall) {
        Unregister-ScheduledTask -TaskName NordLite -Confirm:$false -ErrorAction SilentlyContinue
        Get-NetFirewallRule -Group NordLite -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        Remove-Item $lnk -ErrorAction SilentlyContinue
        Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host 'NordLite removed.'
        return
    }

    New-Item $dest -ItemType Directory -Force | Out-Null
    foreach ($f in 'gui.ps1', 'apps.ps1', 'icon.ps1', 'nord.ps1', 'install.ps1') { Copy-Item "$PSScriptRoot\$f" $dest -Force }
    # keep saved credentials and settings from a previous run in this folder
    foreach ($f in 'credenziali.xml', 'wireguard.xml', 'settings.json', 'lang.txt') {
        if ((Test-Path "$PSScriptRoot\$f") -and -not (Test-Path "$dest\$f")) { Copy-Item "$PSScriptRoot\$f" $dest }
    }
    if ($Lang) { Set-Content "$dest\lang.txt" $Lang }

    . "$dest\icon.ps1"
    Save-LockIcon "$dest\nordlite.ico"

    # Tiny windowless launcher. "run" (from the task) starts the app; no argument asks the task to run.
    $code = @'
using System;
using System.Diagnostics;
using System.IO;
class Launcher {
    static void Main(string[] args) {
        string system = Environment.SystemDirectory;
        var start = new ProcessStartInfo();
        start.UseShellExecute = false;
        start.CreateNoWindow = true;
        if (args.Length > 0 && args[0] == "run") {
            start.FileName = Path.Combine(system, @"WindowsPowerShell\v1.0\powershell.exe");
            start.Arguments = "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "gui.ps1") + "\"";
            // never load modules from user-writable folders while elevated
            start.EnvironmentVariables["PSModulePath"] = Path.Combine(system, @"WindowsPowerShell\v1.0\Modules");
            Process.Start(start).WaitForExit();
        } else {
            start.FileName = Path.Combine(system, "schtasks.exe");
            start.Arguments = "/run /tn NordLite";
            Process.Start(start);
        }
    }
}
'@
    Remove-Item "$dest\NordLite.exe" -ErrorAction SilentlyContinue
    Add-Type -TypeDefinition $code -OutputAssembly "$dest\NordLite.exe" -OutputType WindowsApplication

    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    Register-ScheduledTask -TaskName NordLite -Force `
        -Action (New-ScheduledTaskAction -Execute "$dest\NordLite.exe" -Argument 'run') `
        -Principal (New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest) `
        -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances Parallel -ExecutionTimeLimit ([TimeSpan]::Zero)) | Out-Null

    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    $s.TargetPath = "$dest\NordLite.exe"
    $s.Arguments = ''
    $s.WorkingDirectory = $dest
    $s.IconLocation = "$dest\nordlite.ico,0"
    $s.Save()
    # an older shortcut had "run as administrator" set: clear it
    $bytes = [IO.File]::ReadAllBytes($lnk)
    $bytes[0x15] = $bytes[0x15] -band 0xDF
    [IO.File]::WriteAllBytes($lnk, $bytes)
    Write-Host "NordLite installed. Open it from the desktop." -ForegroundColor Green
}
catch { Write-Host "Install failed: $($_.Exception.Message)" -ForegroundColor Red }
if (-not $Quiet) { Read-Host 'Press Enter to close' | Out-Null }
