# Per-app kill switch: the chosen program may not use the physical network adapters,
# so it only gets online through the VPN. Plain Windows Firewall rules: they keep
# working while NordLite is closed and after a reboot, until you remove them.
$ruleGroup = 'NordLite'

function Get-PhysicalAliases { @(Get-NetAdapter -Physical | ForEach-Object Name) }

function Get-BlockedApps {
    @(Get-NetFirewallRule -Group $ruleGroup -ErrorAction SilentlyContinue | ForEach-Object {
        $program = ($_ | Get-NetFirewallApplicationFilter).Program
        [pscustomobject]@{ rule = $_.Name; path = $program; label = [IO.Path]::GetFileName($program) }
    })
}

function Add-BlockedApp([string]$path) {
    if (Get-BlockedApps | Where-Object path -eq $path) { return }
    New-NetFirewallRule -DisplayName "NordLite: $([IO.Path]::GetFileName($path))" -Group $ruleGroup `
        -Direction Outbound -Action Block -Program $path -InterfaceAlias (Get-PhysicalAliases) | Out-Null
}

function Remove-BlockedApp([string]$rule) { Remove-NetFirewallRule -Name $rule }

# Adapters can be added later (dock, USB network card): refresh the existing rules.
function Update-BlockedApps {
    $rules = Get-NetFirewallRule -Group $ruleGroup -ErrorAction SilentlyContinue
    if ($rules) { $rules | Set-NetFirewallRule -InterfaceAlias (Get-PhysicalAliases) }
}
