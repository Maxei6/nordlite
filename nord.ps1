# NordLite (terminal): a minimal unofficial NordVPN launcher on top of OpenVPN.
param([ValidateSet('en','it')][string]$Lang)
# English by default; -Lang it, or a local lang.txt containing "it", switches to Italian.
if (-not $Lang) { $Lang = if (Test-Path "$PSScriptRoot\lang.txt") { (Get-Content "$PSScriptRoot\lang.txt" -Raw).Trim() } else { 'en' } }
function T([string]$en, [string]$it) { if ($Lang -eq 'it') { $it } else { $en } }
$ErrorActionPreference = 'Stop'
$dir      = $PSScriptRoot
$openvpn  = "$env:ProgramFiles\OpenVPN\bin\openvpn.exe"
$credFile = "$dir\credenziali.xml"   # password encrypted with DPAPI (readable by your Windows user only)
$authFile = "$dir\auth.tmp"          # only exists for the few seconds of the connection
$logFile  = "$dir\openvpn.log"
$exitName = 'NordLiteExit'
$api      = 'https://api.nordvpn.com/v1'

function Install-OpenVpn {
    Write-Host "`n$(T 'OpenVPN is missing (the free, open-source VPN engine).' 'Manca OpenVPN (il motore della VPN, gratuito e open source).')"
    if ((Read-Host (T 'Install it now with winget? (y/n)' 'Lo installo adesso con winget? (s/n)')) -ne (T 'y' 's')) { exit }
    winget install --id OpenVPNTechnologies.OpenVPN -e --accept-source-agreements --accept-package-agreements
    if (-not (Test-Path $openvpn)) { Read-Host (T 'Install failed. Press Enter to close' 'Installazione non riuscita. Invio per chiudere'); exit }

    # Nothing in the background: services to manual start, no tray icon at Windows startup.
    Get-Service 'OpenVPN*' -ErrorAction SilentlyContinue | ForEach-Object {
        Stop-Service $_ -Force -ErrorAction SilentlyContinue
        Set-Service $_.Name -StartupType Manual
    }
    Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'OPENVPN-GUI' -ErrorAction SilentlyContinue
}

function Set-Credentials {
    Write-Host "`n$(T 'You need the service credentials (NOT your account email and password).' 'Servono le service credentials (NON email e password del tuo account).')"
    Write-Host (T 'Find them at my.nordaccount.com > NordVPN > Manual setup.' 'Le trovi su my.nordaccount.com > NordVPN > Configurazione manuale.')
    Write-Host (T 'A small window opens: you can paste with Ctrl+V.' 'Si apre una finestrella: li puoi incollare con Ctrl+V.')
    $cred = Get-Credential -Message (T 'NordVPN: paste your service credentials' 'NordVPN: incolla le service credentials')
    if (-not $cred -or -not $cred.Password.Length) { Write-Host (T 'Cancelled, nothing saved.' 'Annullato, niente salvato.') -ForegroundColor Yellow; return }
    $clean = New-Object System.Management.Automation.PSCredential($cred.UserName.Trim().TrimStart('\'), $cred.Password)
    $clean | Export-Clixml $credFile
}

function Get-Vpn {
    Get-CimInstance Win32_Process -Filter "Name='openvpn.exe'" |
        Where-Object { $_.CommandLine -like "*$exitName*" }
}

function Disconnect-Vpn {
    $p = Get-Vpn
    if (-not $p) { return }
    Write-Host (T 'Disconnecting...' 'Disconnessione...')
    try { [System.Threading.EventWaitHandle]::OpenExisting($exitName).Set() | Out-Null } catch {}
    $p | ForEach-Object { Wait-Process -Id $_.ProcessId -Timeout 10 -ErrorAction SilentlyContinue }
    Get-Vpn | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    Clear-DnsClientCache
}

function Connect-Vpn([int]$countryId) {
    if (-not (Test-Path $credFile)) { Set-Credentials }
    if (-not (Test-Path $credFile)) { return }
    Disconnect-Vpn

    $filter = 'filters%5Bservers_technologies%5D%5Bidentifier%5D=openvpn_udp&limit=1'
    if ($countryId) { $filter += "&filters%5Bcountry_id%5D=$countryId" }
    $servers = Invoke-RestMethod "$api/servers/recommendations?$filter"
    if (-not @($servers)[0].hostname) { Write-Host (T 'No server available.' 'Nessun server disponibile.') -ForegroundColor Red; return }
    $server = @($servers)[0].hostname
    $config = "$dir\server.ovpn"
    Invoke-WebRequest "https://downloads.nordcdn.com/configs/files/ovpn_udp/servers/$server.udp.ovpn" -OutFile $config -UseBasicParsing

    Write-Host "$(T 'Connecting to' 'Connessione a') $server..."
    $cred = Import-Clixml $credFile
    [IO.File]::WriteAllLines($authFile, [string[]]@($cred.UserName, $cred.GetNetworkCredential().Password))
    Remove-Item $logFile -ErrorAction SilentlyContinue
    try {
        $p = Start-Process $openvpn -WindowStyle Hidden -PassThru -ArgumentList "--config `"$config`" --auth-user-pass `"$authFile`" --log `"$logFile`" --service $exitName 0"
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Seconds 1
            $log = Get-Content $logFile -Raw -ErrorAction SilentlyContinue
            if ($log -match 'Initialization Sequence Completed') { Write-Host (T 'Connected.' 'Connesso.') -ForegroundColor Green; return }
            if ($log -match 'AUTH_FAILED') {
                Write-Host (T 'Wrong credentials: enter them again (option 4).' 'Credenziali sbagliate: rifalle dal menu (voce 4).') -ForegroundColor Red
                Remove-Item $credFile
                break
            }
            if ($p.HasExited) { break }
        }
        Write-Host "$(T 'Not connected. Details in' 'Non connesso. Dettagli in') $logFile" -ForegroundColor Red
        Disconnect-Vpn
    }
    finally { Remove-Item $authFile -ErrorAction SilentlyContinue }
}

function Find-Country {
    $all = Invoke-RestMethod "$api/servers/countries"
    $italiano = @{
        italia='IT'; svizzera='CH'; germania='DE'; francia='FR'; spagna='ES'; inghilterra='GB'; 'regno unito'='GB'
        'stati uniti'='US'; america='US'; usa='US'; olanda='NL'; 'paesi bassi'='NL'; austria='AT'; belgio='BE'
        giappone='JP'; svezia='SE'; norvegia='NO'; danimarca='DK'; polonia='PL'; grecia='GR'; portogallo='PT'
        brasile='BR'; turchia='TR'; irlanda='IE'; canada='CA'; albania='AL'; croazia='HR'; romania='RO'
    }
    while ($true) {
        $q = "$(Read-Host "`n $(T 'Search country (name or code, empty = back)' 'Cerca paese (nome o sigla, vuoto = indietro)')")".Trim()
        if (-not $q) { return }
        $code = if ($italiano.ContainsKey($q)) { $italiano[$q] } else { $q }
        $found = @($all | Where-Object { $_.code -eq $code })
        if (-not $found) { $found = @($all | Where-Object { $_.name -like "*$q*" } | Sort-Object name) }
        if (-not $found) { Write-Host " $(T 'No match for' 'Niente per') '$q'. $(T 'Try the English name.' 'Prova in inglese.')" -ForegroundColor Yellow; continue }
        if ($found.Count -eq 1) { return $found[0] }
        for ($i = 0; $i -lt $found.Count; $i++) { Write-Host ("  {0,3}) {1}" -f ($i + 1), $found[$i].name) }
        $n = (Read-Host (T ' Number' ' Numero')) -as [int]
        if ($n -ge 1 -and $n -le $found.Count) { return $found[$n - 1] }
    }
}

function Show-Dashboard {
    $on = [bool](Get-Vpn)
    $color = if ($on) { 'Green' } else { 'DarkGray' }
    $me = $null
    try { $me = Invoke-RestMethod "$api/helpers/ips/insights" -TimeoutSec 5 } catch {}
    $server = '-'
    if ($on -and (Get-Content "$dir\server.ovpn" -Raw -ErrorAction SilentlyContinue) -match 'CN=([\w-]+)\.nordvpn') { $server = $Matches[1] }

    Clear-Host
    Write-Host @'

    _   _               _ _     _ _
   | \ | | ___  _ __ __| | |   (_) |_ ___
   |  \| |/ _ \| '__/ _` | |   | | __/ _ \
   | |\  | (_) | | | (_| | |___| | ||  __/
   |_| \_|\___/|_|  \__,_|_____|_|\__\___|
'@ -ForegroundColor Cyan

    if ($on) {
        Write-Host @'

             .------.
            / .----. \
           | |      | |
          .| |______| |.
          |     ()     |
          |     ||     |
          '------------'
'@ -ForegroundColor Green
        Write-Host "           $(T 'PROTECTED' 'PROTETTO')" -ForegroundColor Green
    } else {
        Write-Host @'

             .------.
            / .----. \
           | |      | |
           | |      '-'
          .| |_________.
          |     ()     |
          '------------'
'@ -ForegroundColor DarkGray
        Write-Host "         $(T 'NOT PROTECTED' 'NON PROTETTO')" -ForegroundColor DarkGray
    }

    $stato = if ($on) { T 'ON' 'ACCESA' } else { T 'OFF' 'SPENTA' }
    Write-Host "`n  +------------------------------------------+" -ForegroundColor $color
    foreach ($row in @(
        @('VPN', $stato), @('Server', $server),
        @((T 'Country' 'Paese'), $(if ($me) { $me.country } else { '?' })),
        @('IP', $(if ($me) { $me.ip } else { T 'unreachable' 'non raggiungibile' })))) {
        Write-Host ("  |  {0,-8} {1,-31}|" -f $row[0], $row[1]) -ForegroundColor $color
    }
    Write-Host "  +------------------------------------------+" -ForegroundColor $color
    Write-Host "`n   [1] $(T 'Fastest server' 'Server piu veloce')"
    Write-Host "   [2] $(T 'Connect to another country (search)' 'Connetti altro paese (cerca)')"
    Write-Host "   [3] $(T 'Turn VPN OFF and close' 'SPEGNI la VPN e chiudi')" -ForegroundColor Red
    Write-Host "   [4] $(T 'Change credentials' 'Cambia credenziali')"
    Write-Host "   [0] $(T 'Close this window (VPN stays as it is)' 'Chiudi la finestra (la VPN resta com e)')`n" -ForegroundColor DarkGray
}

if (-not (Test-Path $openvpn)) { Install-OpenVpn }

while ($true) {
    Show-Dashboard
    try {
        switch (Read-Host (T ' Choice' ' Scelta')) {
            '1' { Connect-Vpn 0 }
            '2' { $c = Find-Country; if ($c) { Connect-Vpn $c.id } }
            '3' { Disconnect-Vpn; if (-not (Get-Vpn)) { exit } }
            '4' { Set-Credentials }
            '0' { exit }
        }
    } catch { Write-Host "$(T 'Error' 'Errore'): $($_.Exception.Message)" -ForegroundColor Red }
    Read-Host "`n $(T 'Press Enter for the menu' 'Invio per tornare al menu')" | Out-Null
}
