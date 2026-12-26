# NordLite (window). -Shot saves a PNG preview without connecting anything.
param([ValidateSet('en','it')][string]$Lang, [string]$Shot, [switch]$FakeOn, [switch]$ShowSettings)
# English by default; -Lang it, or a local lang.txt containing "it", switches to Italian.
if (-not $Lang) { $Lang = if (Test-Path "$PSScriptRoot\lang.txt") { (Get-Content "$PSScriptRoot\lang.txt" -Raw).Trim() } else { 'en' } }
function T([string]$en, [string]$it) { if ($Lang -eq 'it') { $it } else { $en } }
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# Only one instance: opening the shortcut again just brings back the running window.
if (-not $Shot) {
    $created = $false
    $mutex = New-Object Threading.Mutex($true, 'NordLiteApp2', [ref]$created)
    $showSignal = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'NordLiteShow2')
    if (-not $created) { $showSignal.Set() | Out-Null; exit }
}

$dir      = $PSScriptRoot
$openvpn  = "$env:ProgramFiles\OpenVPN\bin\openvpn.exe"
$credFile = "$dir\credenziali.xml"
$authFile = "$dir\auth.tmp"
$logFile  = "$dir\openvpn.log"
$config   = "$dir\server.ovpn"
$exitName = 'NordLiteExit'
$api      = 'https://api.nordvpn.com/v1'
# NordLynx (WireGuard)
$wireguard = "$env:ProgramFiles\WireGuard\wireguard.exe"
$wgTool    = "$env:ProgramFiles\WireGuard\wg.exe"
$keyFile   = "$dir\wireguard.xml"      # private key, DPAPI-encrypted
$wgConf    = "$dir\nordlite.conf"      # only exists while the tunnel starts
$tunnel    = 'WireGuardTunnel$nordlite'
$settings  = "$dir\settings.json"

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="NordLite" Width="400" Height="760" ResizeMode="CanMinimize" Background="#0D1220"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" Foreground="#E8ECF4">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Background" Value="#1E2A47"/>
      <Setter Property="Foreground" Value="#E8ECF4"/><Setter Property="Padding" Value="12,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.82"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Round" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="g">
            <Ellipse Fill="{TemplateBinding Background}" Stroke="{TemplateBinding BorderBrush}" StrokeThickness="4"/>
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="g" Property="Opacity" Value="0.85"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="g" Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid>
    <DockPanel Margin="24,16">
      <Grid DockPanel.Dock="Top">
        <TextBlock Text="NordLite" FontSize="18" FontWeight="SemiBold" VerticalAlignment="Center"/>
        <Button x:Name="Gear" HorizontalAlignment="Right" Background="Transparent" Padding="8,6">
          <TextBlock Text="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="19" Foreground="#8C99B5"/>
        </Button>
      </Grid>
      <Button x:Name="Power" DockPanel.Dock="Top" Style="{StaticResource Round}" Width="138" Height="138" Margin="0,14,0,12">
        <TextBlock x:Name="Glyph" Text="&#xE785;" FontFamily="Segoe MDL2 Assets" FontSize="50" Foreground="White"/>
      </Button>
      <TextBlock x:Name="State" DockPanel.Dock="Top" FontSize="22" FontWeight="SemiBold" HorizontalAlignment="Center"/>
      <TextBlock x:Name="Hint" DockPanel.Dock="Top" FontSize="12" Foreground="#8C99B5" HorizontalAlignment="Center" Margin="0,2,0,12"/>
      <Border DockPanel.Dock="Top" Background="#151D33" CornerRadius="12" Padding="16,12">
        <StackPanel>
          <TextBlock x:Name="Info" FontSize="13" LineHeight="21"/>
          <Button x:Name="Speed" HorizontalAlignment="Left" Padding="10,4" Margin="0,8,0,0" FontSize="12"/>
        </StackPanel>
      </Border>
      <TextBlock DockPanel.Dock="Top" x:Name="Pick" Foreground="#8C99B5" FontSize="12" Margin="2,14,0,6"/>
      <TextBox x:Name="Search" DockPanel.Dock="Top" Background="#151D33" Foreground="White" CaretBrush="White" BorderThickness="0" Padding="10,8" FontSize="14"/>
      <Button x:Name="Quit" DockPanel.Dock="Bottom" Background="#A8323E" FontWeight="SemiBold" Margin="0,10,0,0"/>
      <ListBox x:Name="List" Margin="0,8,0,0" Background="Transparent" BorderThickness="0" Foreground="#E8ECF4" FontSize="14">
        <ListBox.ItemTemplate><DataTemplate>
          <StackPanel Orientation="Horizontal">
            <Image Source="{Binding flag}" Width="22" Height="15" Margin="0,0,9,0"/>
            <TextBlock Text="{Binding label}"/>
          </StackPanel>
        </DataTemplate></ListBox.ItemTemplate>
      </ListBox>
    </DockPanel>

    <Border x:Name="Panel" Background="#0D1220" Visibility="Collapsed">
      <DockPanel Margin="24,16">
        <StackPanel DockPanel.Dock="Top" Orientation="Horizontal">
          <Button x:Name="Back" Background="Transparent" Padding="6">
            <TextBlock Text="&#xE72B;" FontFamily="Segoe MDL2 Assets" FontSize="17"/>
          </Button>
          <TextBlock x:Name="TitleSettings" FontSize="18" FontWeight="SemiBold" Margin="8,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <TextBlock x:Name="ConnHdr" DockPanel.Dock="Top" Foreground="#8C99B5" FontSize="12" Margin="2,20,0,8"/>
        <CheckBox x:Name="Kill" DockPanel.Dock="Top" Foreground="#E8ECF4" FontSize="13" Margin="2,0,0,10"/>
        <Button x:Name="Turbo" DockPanel.Dock="Top" Margin="0,0,0,8"/>
        <Button x:Name="Creds" DockPanel.Dock="Top"/>
        <TextBlock x:Name="AppsHdr" DockPanel.Dock="Top" Foreground="#8C99B5" FontSize="12" Margin="2,24,0,6"/>
        <TextBlock x:Name="AppsHelp" DockPanel.Dock="Top" TextWrapping="Wrap" FontSize="12" Foreground="#C3CBDD" Margin="2,0,0,8"/>
        <Button x:Name="RemoveApp" DockPanel.Dock="Bottom" Margin="0,8,0,0"/>
        <Button x:Name="AddApp" DockPanel.Dock="Bottom" Background="#1F7A55" Margin="0,8,0,0"/>
        <ListBox x:Name="Apps" Background="#151D33" BorderThickness="0" Foreground="#E8ECF4" FontSize="13" DisplayMemberPath="label"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}; 'Power','State','Hint','Info','Search','List','Creds','Pick','Kill','Turbo','Glyph','Quit','Speed','Gear','Panel','Back','TitleSettings','ConnHdr','AppsHdr','AppsHelp','Apps','AddApp','RemoveApp' | ForEach-Object { $ui[$_] = $win.FindName($_) }
$ui.Pick.Text = T 'Pick a country' 'Scegli un paese'
. "$dir\apps.ps1"
$ui.TitleSettings.Text = T 'Settings' 'Impostazioni'
$ui.ConnHdr.Text = T 'CONNECTION' 'CONNESSIONE'
$ui.AppsHdr.Text = T 'BLOCK APPS WITHOUT VPN' 'BLOCCA APP SENZA VPN'
$ui.AppsHelp.Text = T 'These programs can only go online through the VPN. The block stays even when NordLite is closed, until you remove it here.' 'Questi programmi vanno online solo dentro la VPN. Il blocco resta anche con NordLite chiuso, finche non lo togli da qui.'
$ui.AddApp.Content = T 'Add an app (.exe)' 'Aggiungi un programma (.exe)'
$ui.RemoveApp.Content = T 'Remove selected' 'Togli il selezionato'
$ui.Speed.Content = T 'Speed test' 'Test velocita'
$script:speedText = ''
$ui.Quit.Content = T 'Disconnect and quit' 'Disconnetti e chiudi'
# never taller than the screen
$win.Height = [Math]::Min($win.Height, [Windows.SystemParameters]::WorkArea.Height)
$ui.Creds.Content = T 'Change credentials' 'Cambia credenziali'
$ui.Kill.Content = T 'Kill switch (block internet if the VPN drops)' 'Kill switch (blocca internet se la VPN cade)'
if (Test-Path $settings) { $ui.Kill.IsChecked = [bool](Get-Content $settings -Raw | ConvertFrom-Json).killSwitch }
$brush = { param($c) [Windows.Media.BrushConverter]::new().ConvertFromString($c) }

$italiano = @{ IT='Italia'; CH='Svizzera'; DE='Germania'; FR='Francia'; ES='Spagna'; GB='Regno Unito'; US='Stati Uniti'; NL='Paesi Bassi'
    BE='Belgio'; JP='Giappone'; SE='Svezia'; NO='Norvegia'; DK='Danimarca'; PL='Polonia'; GR='Grecia'; PT='Portogallo'; BR='Brasile'; TR='Turchia'; IE='Irlanda' }
$script:countries = @()

function Get-Vpn {
    Get-CimInstance Win32_Process -Filter "Name='openvpn.exe'" | Where-Object { $_.CommandLine -like "*$exitName*" }
}

function Disconnect-Vpn {
    $p = Get-Vpn
    if (-not $p) { return }
    try { [Threading.EventWaitHandle]::OpenExisting($exitName).Set() | Out-Null } catch {}
    $p | ForEach-Object { Wait-Process -Id $_.ProcessId -Timeout 10 -ErrorAction SilentlyContinue }
    Get-Vpn | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
    Clear-DnsClientCache
}

function Set-Credentials {
    $c = Get-Credential -Message (T 'NordVPN: paste your service credentials (Ctrl+V)' 'NordVPN: incolla le service credentials (Ctrl+V)')
    if ($c -and $c.Password.Length) {
        New-Object System.Management.Automation.PSCredential($c.UserName.Trim().TrimStart('\'), $c.Password) | Export-Clixml $credFile
    }
}

# Tray icon (next to the clock): visible only while the VPN is on.
. "$dir\icon.ps1"
$ico = "$dir\nordlite.ico"
if (-not (Test-Path $ico)) { Save-LockIcon $ico }
$win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$ico)
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = [System.Drawing.Icon]::FromHandle((New-LockBitmap 32).GetHicon())
$tray.Text = T 'NordLite: VPN on' 'NordLite: VPN accesa'

function Show-Window { $win.Show(); $win.WindowState = 'Normal'; $win.Activate() | Out-Null }

function Stop-Protection {
    $timer.Stop()
    Show-Busy (T 'TURNING OFF...' 'SPENGO...')
    Disconnect-All
    # the window stays open (or comes back from the tray) after turning off
    Show-Window
    if (Test-On) { Update-View (T 'Could not turn it off' 'Non sono riuscito a spegnere') } else { Update-View }
}

# Turns everything off and ends NordLite; stays open if something could not be stopped.
function Exit-App {
    $timer.Stop()
    Show-Busy (T 'CLOSING...' 'CHIUSURA...')
    Disconnect-All
    if (Test-On) { Show-Window; Update-View (T 'Could not turn it off' 'Non sono riuscito a spegnere') } else { $win.Close() }
}

function Get-Tunnel { Get-Service -Name $tunnel -ErrorAction SilentlyContinue }
function Test-Turbo { (Test-Path $keyFile) -and (Test-Path $wireguard) }
function Test-On { [bool](Get-Tunnel) -or [bool](Get-Vpn) }

function Disconnect-All {
    if (Get-Tunnel) {
        Start-Process $wireguard -ArgumentList '/uninstalltunnelservice nordlite' -Wait
        for ($i = 0; $i -lt 40 -and (Get-Tunnel); $i++) { Start-Sleep -Milliseconds 250 }
        Clear-DnsClientCache
    }
    Remove-Item $wgConf, $authFile -ErrorAction SilentlyContinue
    Disconnect-Vpn
}

# One-time setup: install WireGuard and fetch your NordLynx key with a Nord access token.
function Enable-Turbo {
    try {
        if (-not (Test-Path $wireguard)) {
            $answer = [Windows.MessageBox]::Show((T 'Install WireGuard (free, open source) with winget?' 'Installo WireGuard (gratis e open source) con winget?'), 'NordLite', 'YesNo')
            if ($answer -ne 'Yes') { return }
            Start-Process winget -ArgumentList 'install --id WireGuard.WireGuard -e --accept-source-agreements --accept-package-agreements' -Wait
            if (-not (Test-Path $wireguard)) { throw (T 'WireGuard install failed' 'installazione di WireGuard non riuscita') }
            Start-Sleep -Seconds 3
            # no manager app or tray icon in the background
            Start-Process $wireguard -ArgumentList '/uninstallmanagerservice' -Wait
        }
        $c = Get-Credential -UserName 'token' -Message (T 'Paste your NordVPN ACCESS TOKEN as the password' 'Incolla il tuo ACCESS TOKEN NordVPN come password')
        if (-not $c -or -not $c.Password.Length) { return }
        $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("token:$($c.GetNetworkCredential().Password.Trim())"))
        $r = Invoke-RestMethod "$api/users/services/credentials" -Headers @{ Authorization = "Basic $basic" } -TimeoutSec 10
        if (-not $r.nordlynx_private_key) { throw (T 'no NordLynx key returned' 'nessuna chiave NordLynx ricevuta') }
        ConvertTo-SecureString $r.nordlynx_private_key -AsPlainText -Force | Export-Clixml $keyFile
        Update-View (T 'NordLynx ready. Reconnect to use it.' 'NordLynx pronto. Ricollegati per usarlo.')
    } catch { Update-View "$(T 'Error' 'Errore'): $($_.Exception.Message)" }
}

function Start-NordLynx($server) {
    $public = ($server.technologies | Where-Object identifier -eq 'wireguard_udp').metadata | Where-Object name -eq 'public_key'
    $secure = Import-Clixml $keyFile
    $private = (New-Object System.Management.Automation.PSCredential('k', $secure)).GetNetworkCredential().Password
    # A single /0 route makes WireGuard enable its kill switch; two halves route everything without it.
    $allowed = if ($ui.Kill.IsChecked) { '0.0.0.0/0, ::/0' } else { '0.0.0.0/1, 128.0.0.0/1, ::/1, 8000::/1' }
    $text = "[Interface]`nPrivateKey = $private`nAddress = 10.5.0.2/32`nDNS = 103.86.96.100, 103.86.99.100`n`n" +
            "[Peer]`nPublicKey = $($public.value)`nAllowedIPs = $allowed`nEndpoint = $($server.station):51820`nPersistentKeepalive = 25`n"
    [IO.File]::WriteAllText($wgConf, $text)
    Start-Process $wireguard -ArgumentList "/installtunnelservice `"$wgConf`"" -Wait
}

function Show-Busy($text) {
    $ui.State.Text = $text
    $ui.State.Foreground = & $brush '#F5B942'
    $ui.Power.Background = & $brush '#8A6A22'
    $ui.Power.BorderBrush = & $brush '#F5B942'
    $ui.Power.IsEnabled = $ui.List.IsEnabled = $ui.Turbo.IsEnabled = $ui.Kill.IsEnabled = $false
    # let the window repaint before the network calls
    $win.Dispatcher.Invoke([action]{}, 'Background')
}

function Update-View([string]$message) {
    $on = if ($Shot) { [bool]$FakeOn } else { Test-On }
    $turbo = Test-Turbo
    $tray.Visible = $on -and -not $Shot
    $ui.Glyph.Text = [string][char]$(if ($on) { 0xE72E } else { 0xE785 })
    $ui.Power.IsEnabled = $ui.List.IsEnabled = $ui.Turbo.IsEnabled = $true
    $ui.Kill.IsEnabled = $turbo
    $ui.Turbo.Content = if ($turbo) { T 'NordLynx on' 'NordLynx attivo' } else { T 'Enable NordLynx' 'Attiva NordLynx' }
    $ui.Power.Background  = & $brush $(if ($on) { '#1FA971' } else { '#2A3450' })
    $ui.Power.BorderBrush = & $brush $(if ($on) { '#5CF0B4' } else { '#4A5878' })
    $ui.State.Text = if ($on) { T 'PROTECTED' 'PROTETTO' } else { T 'NOT PROTECTED' 'NON PROTETTO' }
    $ui.State.Foreground = & $brush $(if ($on) { '#5CF0B4' } else { '#8C99B5' })
    $ui.Hint.Text = if ($message) { $message } elseif ($on) { T 'Press to turn off' 'Premi per spegnere' } else { T 'Press for the recommended server' 'Premi per il server consigliato' }

    $me = $null
    try { $me = Invoke-RestMethod "$api/helpers/ips/insights" -TimeoutSec 4 } catch {}
    $server = '-'
    if ($on -and (Get-Tunnel) -and (Test-Path $settings)) { $server = "$((Get-Content $settings -Raw | ConvertFrom-Json).server) (NordLynx)" }
    elseif ($on -and (Get-Content $config -Raw -ErrorAction SilentlyContinue) -match 'CN=([\w-]+)\.nordvpn') { $server = "$($Matches[1]) (OpenVPN)" }
    $country = if ($me) { $me.country } else { '?' }
    $ip = if ($Shot) { 'xx.xx.xx.xx' } elseif ($me) { $me.ip } else { T 'unreachable' 'non raggiungibile' }
    $ui.Info.Text = "Server:  $server`n$(T 'Country' 'Paese'):  $country`nIP:  $ip"
    if ($on) {
        $ms = Get-Ping '1.1.1.1'
        $quality = if ($ms -ge 999) { T 'not measurable' 'non misurabile' } elseif ($ms -lt 40) { T 'excellent' 'ottima' } elseif ($ms -lt 90) { T 'good' 'buona' } else { T 'slow' 'lenta' }
        $ping = if ($ms -lt 999) { "$ms ms, " } else { '' }
        $load = if (Test-Path $settings) { (Get-Content $settings -Raw | ConvertFrom-Json).load }
        $ui.Info.Text += "`n$(T 'Quality' 'Qualita'):  $ping$quality"
        if ($null -ne $load) { $ui.Info.Text += "`n$(T 'Server load' 'Carico server'):  $load%" }
    }
    if ($script:speedText) { $ui.Info.Text += "`n$(T 'Speed' 'Velocita'):  $script:speedText" }
}

function Update-List {
    $q = $ui.Search.Text.Trim()
    if ($q -match '^([a-z]{2})?\s*#?(\d+)$') {
        # "de123" or just "123" (then the country of the last server, else Italy)
        $prefix = $Matches[1]; $number = $Matches[2]
        if (-not $prefix) {
            $last = if (Test-Path $settings) { (Get-Content $settings -Raw | ConvertFrom-Json).server }
            $prefix = if ("$last" -match '^([a-z]{2})\d') { $Matches[1] } else { 'it' }
        }
        $code = if ($prefix -eq 'uk') { 'GB' } else { $prefix.ToUpper() }
        $country = $script:countries | Where-Object code -eq $code
        if ($country) {
            $ui.List.ItemsSource = @([pscustomobject]@{ label = "Server $($prefix.ToLower())$number"; flag = $country.flag; countryId = $country.id; hostname = "$($prefix.ToLower())$number.nordvpn.com" })
            return
        }
    }
    $ui.List.ItemsSource = @($script:countries | Where-Object { -not $q -or $_.label -like "*$q*" -or $_.name -like "*$q*" -or $_.code -eq $q })
}

function Show-Cities($country) {
    $items = @([pscustomobject]@{ label = (T '< back' '< indietro'); back = $true })
    $items += [pscustomobject]@{ label = "$($country.label): $(T 'best city' 'citta migliore')"; countryId = $country.id; cityId = 0 }
    $items += $country.cities | Sort-Object name | ForEach-Object { [pscustomobject]@{ label = "    $($_.name)"; countryId = $country.id; cityId = $_.id } }
    $ui.List.ItemsSource = @($items)
}

function Get-Ping([string]$address) {
    try {
        $r = (New-Object Net.NetworkInformation.Ping).Send($address, 800)
        if ($r.Status -eq 'Success') { return [int]$r.RoundtripTime }
    } catch {}
    999
}

# The servers to try, best first: NordVPN's recommendations ranked by ping + load.
function Get-Candidates([int]$countryId, [int]$cityId, [string]$hostname, [string]$tech) {
    $filter = "filters%5Bservers_technologies%5D%5Bidentifier%5D=$tech"
    if ($cityId) { $filter += "&filters%5Bcountry_city_id%5D=$cityId" }
    elseif ($countryId) { $filter += "&filters%5Bcountry_id%5D=$countryId" }
    $limit = if ($hostname) { 8000 } else { 6 }
    $r = Invoke-RestMethod "$api/servers/recommendations?$filter&limit=$limit" -TimeoutSec 30
    $list = @($r)
    if ($hostname) { return @($list | Where-Object hostname -eq $hostname) }
    $tasks = @(foreach ($s in $list) { (New-Object Net.NetworkInformation.Ping).SendPingAsync($s.station, 800) })
    try { [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks) } catch {}
    $ranked = for ($i = 0; $i -lt $list.Count; $i++) {
        $ok = -not $tasks[$i].IsFaulted -and $tasks[$i].Result.Status -eq 'Success'
        $ms = if ($ok) { $tasks[$i].Result.RoundtripTime } else { 999 }
        [pscustomobject]@{ server = $list[$i]; score = $ms + $list[$i].load }
    }
    @($ranked | Sort-Object score | ForEach-Object { $_.server })
}

function Start-Connection([int]$countryId, [int]$cityId, [string]$hostname) {
    $turbo = Test-Turbo
    if (-not $turbo) {
        if (-not (Test-Path $openvpn)) { Update-View (T 'OpenVPN missing: run nord.ps1' 'Manca OpenVPN: avvia nord.ps1'); return }
        if (-not (Test-Path $credFile)) { Set-Credentials }
        if (-not (Test-Path $credFile)) { Update-View (T 'Credentials needed' 'Servono le credenziali'); return }
    }
    try {
        Show-Busy (T 'CONNECTING...' 'CONNESSIONE...')
        Disconnect-All
        $script:speedText = ''
        $script:turboRun = $turbo
        $tech = if ($turbo) { 'wireguard_udp' } else { 'openvpn_udp' }
        $script:queue = @(Get-Candidates $countryId $cityId $hostname $tech)
        if (-not $script:queue) { throw (T 'server not found' 'server non trovato') }
        Connect-Next
    } catch {
        Disconnect-All
        Update-View "$(T 'Error' 'Errore'): $($_.Exception.Message)"
    }
}

function Connect-Next {
    $target = $script:queue[0]
    $script:queue = @($script:queue | Select-Object -Skip 1)
    $server = $target.hostname
    Show-Busy (T 'CONNECTING...' 'CONNESSIONE...')
    $ui.Hint.Text = $server
    @{ killSwitch = [bool]$ui.Kill.IsChecked; server = ($server -replace '\..*'); load = $target.load } | ConvertTo-Json | Set-Content $settings
    $script:ticks = 0
    if ($script:turboRun) { Start-NordLynx $target; $timer.Start(); return }

    try {
        Invoke-WebRequest "https://downloads.nordcdn.com/configs/files/ovpn_udp/servers/$server.udp.ovpn" -OutFile $config -UseBasicParsing -TimeoutSec 15
    } catch {
        if (-not $script:queue) { throw }
        Connect-Next
        return
    }
    $cred = Import-Clixml $credFile
    [IO.File]::WriteAllLines($authFile, [string[]]@($cred.UserName, $cred.GetNetworkCredential().Password))
    Remove-Item $logFile -ErrorAction SilentlyContinue
    $script:proc = Start-Process $openvpn -WindowStyle Hidden -PassThru -ArgumentList "--config `"$config`" --auth-user-pass `"$authFile`" --log `"$logFile`" --service $exitName 0"
    $timer.Start()
}

# Downloads 25 MB from Cloudflare and reports the throughput, with or without VPN.
function Test-Speed {
    $ui.Speed.IsEnabled = $false
    $ui.Speed.Content = T 'Measuring...' 'Misuro...'
    $uri = [Uri]'https://speed.cloudflare.com/__down?bytes=25000000'
    # never reuse a connection opened before the VPN was switched on or off
    [Net.ServicePointManager]::FindServicePoint($uri).ConnectionLeaseTimeout = 0
    $script:speedMode = if (Test-On) { T 'with VPN' 'con VPN' } else { T 'without VPN' 'senza VPN' }
    $script:client = New-Object Net.WebClient
    $script:watchSpeed = [Diagnostics.Stopwatch]::StartNew()
    $script:client.Add_DownloadDataCompleted({
        param($source, $result)
        $deadline.Stop()
        $value = if ($result.Cancelled -or $result.Error) { T 'test failed' 'test non riuscito' } else { '{0:N0} Mbit/s' -f ($result.Result.Length * 8 / 1e6 / $script:watchSpeed.Elapsed.TotalSeconds) }
        $script:speedText = "$value ($script:speedMode)"
        $ui.Speed.IsEnabled = $true
        $ui.Speed.Content = T 'Speed test' 'Test velocita'
        if (-not $timer.IsEnabled) { Update-View }
    })
    $script:client.DownloadDataAsync($uri)
    $deadline.Start()
}
$deadline = New-Object Windows.Threading.DispatcherTimer
$deadline.Interval = [TimeSpan]::FromSeconds(30)
$deadline.Add_Tick({ $deadline.Stop(); $script:client.CancelAsync() })

# Poll every half second until the connection succeeds; otherwise try the next server.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(500)
$timer.Add_Tick({
    $script:ticks++
    $bad = $false
    if ($script:turboRun) {
        $hs = ''
        try { $hs = "$(& $wgTool show nordlite latest-handshakes)" } catch {}
        $ok = $hs -match '\s[1-9]\d*\s*$'
        $failed = $script:ticks -ge 12
    } else {
        $log = Get-Content $logFile -Raw -ErrorAction SilentlyContinue
        $ok = $log -match 'Initialization Sequence Completed'
        $bad = $log -match 'AUTH_FAILED'
        $failed = $bad -or $script:proc.HasExited -or $script:ticks -ge 40
    }
    if (-not ($ok -or $failed)) { return }
    $timer.Stop()
    # already read at startup: keep no key or password on disk
    Remove-Item $authFile, $wgConf -ErrorAction SilentlyContinue
    if ($ok) {
        if ($script:turboRun) { Set-Service -Name $tunnel -StartupType Manual }
        Update-View
        return
    }
    Disconnect-All
    if ($bad) { Remove-Item $credFile; Update-View (T 'Wrong credentials, enter them again' 'Credenziali sbagliate, reinseriscile') }
    elseif ($script:queue) {
        try { Connect-Next } catch { Disconnect-All; Update-View "$(T 'Error' 'Errore'): $($_.Exception.Message)" }
    }
    else { Update-View (T 'No server answered' 'Nessun server ha risposto') }
})

$ui.Power.Add_Click({
    if (-not (Test-On)) { Start-Connection 0 0; return }
    Stop-Protection
})
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.Items.Add((T 'Open' 'Apri')).Add_Click({ Show-Window })
$menu.Items.Add((T 'Turn VPN off' 'Spegni la VPN')).Add_Click({ Stop-Protection })
$menu.Items.Add((T 'Disconnect and quit' 'Disconnetti e chiudi')).Add_Click({ Exit-App })
$tray.ContextMenuStrip = $menu
$tray.Add_MouseClick({ if ($_.Button -eq 'Left') { Show-Window } })
$ui.List.Add_SelectionChanged({
    $c = $ui.List.SelectedItem
    if (-not $c) { return }
    $ui.List.SelectedItem = $null
    if ($c.back) { Update-List }
    elseif ($c.PSObject.Properties['hostname']) { Start-Connection $c.countryId 0 $c.hostname }
    elseif ($c.PSObject.Properties['cities'] -and @($c.cities).Count -gt 1) { Show-Cities $c }
    elseif ($c.PSObject.Properties['cities']) { Start-Connection $c.id 0 }
    else { Start-Connection $c.countryId $c.cityId }
})
$ui.Turbo.Add_Click({ Enable-Turbo })
$ui.Quit.Add_Click({ Exit-App })
$ui.Speed.Add_Click({ Test-Speed })

function Update-Apps { $ui.Apps.ItemsSource = @(Get-BlockedApps) }
$ui.Gear.Add_Click({
    Update-Apps
    $ui.Panel.Visibility = 'Visible'
    if ((Get-NetFirewallProfile | Where-Object { -not $_.Enabled })) {
        $ui.AppsHelp.Text = T 'WARNING: Windows Firewall is off on some networks, blocks may not apply.' 'ATTENZIONE: il firewall di Windows e spento su alcune reti, il blocco potrebbe non valere.'
    }
})
$ui.Back.Add_Click({ $ui.Panel.Visibility = 'Collapsed'; Update-View })
$ui.AddApp.Add_Click({
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = 'Programs (*.exe)|*.exe'
    $dialog.InitialDirectory = $env:ProgramFiles
    if (-not $dialog.ShowDialog($win)) { return }
    # blocking these would break the VPN or NordLite itself
    if ([IO.Path]::GetFileName($dialog.FileName) -in 'openvpn.exe', 'wireguard.exe', 'powershell.exe', 'svchost.exe') {
        [Windows.MessageBox]::Show((T 'This program cannot be blocked.' 'Questo programma non si puo bloccare.'), 'NordLite') | Out-Null
        return
    }
    Add-BlockedApp $dialog.FileName
    Update-Apps
})
$ui.RemoveApp.Add_Click({ if ($ui.Apps.SelectedItem) { Remove-BlockedApp $ui.Apps.SelectedItem.rule; Update-Apps } })
# an unexpected error must never take the window down
$win.Dispatcher.Add_UnhandledException({
    param($source, $problem)
    $problem.Handled = $true
    $ui.Hint.Text = "$(T 'Error' 'Errore'): $($problem.Exception.Message)"
    "$(Get-Date -Format s) $($problem.Exception)" | Add-Content "$dir\errors.log"
    $ui.Power.IsEnabled = $ui.List.IsEnabled = $true
})
$ui.Kill.Add_Click({
    $old = if (Test-Path $settings) { Get-Content $settings -Raw | ConvertFrom-Json }
    @{ killSwitch = [bool]$ui.Kill.IsChecked; server = $old.server; load = $old.load } | ConvertTo-Json | Set-Content $settings
    if (Test-On) { $ui.Hint.Text = T 'Reconnect to apply the kill switch' 'Ricollegati per applicare il kill switch' }
})
$ui.Search.Add_TextChanged({ Update-List })
$ui.Creds.Add_Click({ Set-Credentials })
# closed mid-connection: leave no process or password behind
# X while the VPN is on hides the window to the tray; while off it quits.
$win.Add_Closing({
    if ($timer.IsEnabled) { $timer.Stop(); Disconnect-All }
    elseif (Test-On) { $_.Cancel = $true; $win.Hide(); $tray.Visible = $true }
})
$win.Add_Closed({ $tray.Visible = $false; $tray.Dispose(); $win.Dispatcher.InvokeShutdown() })

# Network calls happen after the window is on screen, so it opens at once.
function Initialize-Data {
    try {
        $all = Invoke-RestMethod "$api/servers/countries" -TimeoutSec 8
        $script:countries = @($all | ForEach-Object {
            $label = if ($Lang -eq 'it' -and $italiano.ContainsKey($_.code)) { $italiano[$_.code] } else { $_.name }
            [pscustomobject]@{ id = $_.id; code = $_.code; name = $_.name; label = $label; cities = $_.cities; flag = "https://flagcdn.com/w40/$($_.code.ToLower()).png" }
        } | Sort-Object label)
    } catch {}
    Update-List
    Update-View
}

if ($ShowSettings) { $ui.Panel.Visibility = 'Visible'; $ui.Apps.ItemsSource = @(Get-BlockedApps) }

if ($Shot) {
    Initialize-Data
    $win.ShowInTaskbar = $false; $win.WindowStartupLocation = 'Manual'; $win.Left = -3000
    $win.Show(); 1..30 | ForEach-Object { Start-Sleep -Milliseconds 100; $win.Dispatcher.Invoke([action]{}, 'ApplicationIdle') }; $win.UpdateLayout()
    $w = [int]$win.ActualWidth; $h = [int]$win.ActualHeight
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $bmp.Render($win)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $fs = [IO.File]::Create($Shot); $enc.Save($fs); $fs.Close(); $win.Close()
} else {
    $watch = New-Object Windows.Threading.DispatcherTimer
    $watch.Interval = [TimeSpan]::FromMilliseconds(500)
    $watch.Add_Tick({ if ($showSignal.WaitOne(0)) { Show-Window; if (-not $timer.IsEnabled) { Update-View } } })
    $watch.Start()
    Show-Busy (T 'LOADING...' 'CARICO...')
    $win.Show()
    $null = $win.Dispatcher.BeginInvoke([action]{
        Initialize-Data
        try { Update-BlockedApps } catch {}
    }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
    [Windows.Threading.Dispatcher]::Run()
}
