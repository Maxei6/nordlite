# NordLite (window). -Shot saves a PNG preview without connecting anything.
param([ValidateSet('en','it')][string]$Lang = $(if ((Get-UICulture).TwoLetterISOLanguageName -eq 'it') { 'it' } else { 'en' }), [string]$Shot, [switch]$FakeOn)
function T([string]$en, [string]$it) { if ($Lang -eq 'it') { $it } else { $en } }
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# Only one instance: opening the shortcut again just brings back the running window.
if (-not $Shot) {
    $created = $false
    $mutex = New-Object Threading.Mutex($true, 'NordLiteApp', [ref]$created)
    $showSignal = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'NordLiteShow')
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
        Title="NordLite" Width="400" Height="790" ResizeMode="CanMinimize"
        WindowStartupLocation="CenterScreen" FontFamily="Segoe UI" Foreground="#E8ECF4">
  <Window.Background>
    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#141B2D" Offset="0"/><GradientStop Color="#0A0E18" Offset="1"/>
    </LinearGradientBrush>
  </Window.Background>
  <Window.Resources>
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
  <DockPanel Margin="26,18">
    <TextBlock DockPanel.Dock="Top" Text="N O R D L I T E" FontSize="13" FontWeight="Bold" Foreground="#6C7A99" HorizontalAlignment="Center"/>
    <Button x:Name="Power" DockPanel.Dock="Top" Style="{StaticResource Round}" Width="150" Height="150" Margin="0,22,0,14">
      <TextBlock x:Name="Glyph" Text="&#xE785;" FontFamily="Segoe MDL2 Assets" FontSize="54" Foreground="White"/>
    </Button>
    <TextBlock x:Name="State" DockPanel.Dock="Top" FontSize="24" FontWeight="SemiBold" HorizontalAlignment="Center"/>
    <TextBlock x:Name="Hint" DockPanel.Dock="Top" FontSize="12" Foreground="#8C99B5" HorizontalAlignment="Center" Margin="0,2,0,14"/>
    <Border DockPanel.Dock="Top" Background="#18213A" CornerRadius="12" Padding="16,12">
      <TextBlock x:Name="Info" FontSize="13" LineHeight="21"/>
    </Border>
    <CheckBox x:Name="Kill" DockPanel.Dock="Top" Foreground="#E8ECF4" FontSize="13" Margin="2,12,0,0"/>
    <Button x:Name="Turbo" DockPanel.Dock="Top" Background="#24406B" Foreground="White" BorderThickness="0" Padding="8,7" Cursor="Hand" Margin="0,10,0,0"/>
    <TextBlock DockPanel.Dock="Top" x:Name="Pick" Foreground="#8C99B5" FontSize="12" Margin="2,16,0,6"/>
    <TextBox x:Name="Search" DockPanel.Dock="Top" Background="#18213A" Foreground="White" CaretBrush="White" BorderThickness="0" Padding="10,8" FontSize="14"/>
    <Button x:Name="Quit" DockPanel.Dock="Bottom" Background="#A8323E" Foreground="White" BorderThickness="0" Padding="8,9" FontWeight="SemiBold" Cursor="Hand" Margin="0,8,0,0"/>
    <Button x:Name="Creds" DockPanel.Dock="Bottom" Background="Transparent" BorderThickness="0" Foreground="#6C7A99" Cursor="Hand" Margin="0,8,0,0"/>
    <ListBox x:Name="List" Margin="0,8,0,0" Background="Transparent" BorderThickness="0" Foreground="#E8ECF4" FontSize="14" DisplayMemberPath="label"/>
  </DockPanel>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}; 'Power','State','Hint','Info','Search','List','Creds','Pick','Kill','Turbo','Glyph','Quit' | ForEach-Object { $ui[$_] = $win.FindName($_) }
$ui.Pick.Text = T 'Pick a country' 'Scegli un paese'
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
    $ui.Turbo.Content = if ($turbo) { T 'NordLynx active (change token)' 'NordLynx attivo (cambia token)' } else { T 'Enable NordLynx (faster)' 'Attiva NordLynx (piu veloce)' }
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
}

function Update-List {
    $q = $ui.Search.Text.Trim()
    $ui.List.ItemsSource = @($script:countries | Where-Object { -not $q -or $_.label -like "*$q*" -or $_.name -like "*$q*" -or $_.code -eq $q })
}

function Show-Cities($country) {
    $items = @([pscustomobject]@{ label = (T '< back' '< indietro'); back = $true })
    $items += [pscustomobject]@{ label = "$($country.label): $(T 'best city' 'citta migliore')"; countryId = $country.id; cityId = 0 }
    $items += $country.cities | Sort-Object name | ForEach-Object { [pscustomobject]@{ label = "    $($_.name)"; countryId = $country.id; cityId = $_.id } }
    $ui.List.ItemsSource = @($items)
}

function Start-Connection([int]$countryId, [int]$cityId) {
    $turbo = Test-Turbo
    if (-not $turbo) {
        if (-not (Test-Path $openvpn)) { Update-View (T 'OpenVPN missing: run nord.ps1' 'Manca OpenVPN: avvia nord.ps1'); return }
        if (-not (Test-Path $credFile)) { Set-Credentials }
        if (-not (Test-Path $credFile)) { Update-View (T 'Credentials needed' 'Servono le credenziali'); return }
    }
    try {
        Show-Busy (T 'CONNECTING...' 'CONNESSIONE...')
        Disconnect-All
        $tech = if ($turbo) { 'wireguard_udp' } else { 'openvpn_udp' }
        $filter = "filters%5Bservers_technologies%5D%5Bidentifier%5D=$tech&limit=1"
        if ($cityId) { $filter += "&filters%5Bcountry_city_id%5D=$cityId" }
        elseif ($countryId) { $filter += "&filters%5Bcountry_id%5D=$countryId" }
        $servers = Invoke-RestMethod "$api/servers/recommendations?$filter" -TimeoutSec 10
        $server = @($servers)[0].hostname
        if (-not $server) { throw (T 'no server available' 'nessun server disponibile') }
        $ui.Hint.Text = $server
        @{ killSwitch = [bool]$ui.Kill.IsChecked; server = ($server -replace '\..*') } | ConvertTo-Json | Set-Content $settings
        $script:turboRun = $turbo
        $script:ticks = 0
        if ($turbo) { Start-NordLynx @($servers)[0]; $timer.Start(); return }
        Invoke-WebRequest "https://downloads.nordcdn.com/configs/files/ovpn_udp/servers/$server.udp.ovpn" -OutFile $config -UseBasicParsing -TimeoutSec 15

        $cred = Import-Clixml $credFile
        [IO.File]::WriteAllLines($authFile, [string[]]@($cred.UserName, $cred.GetNetworkCredential().Password))
        Remove-Item $logFile -ErrorAction SilentlyContinue
        $script:proc = Start-Process $openvpn -WindowStyle Hidden -PassThru -ArgumentList "--config `"$config`" --auth-user-pass `"$authFile`" --log `"$logFile`" --service $exitName 0"
        $timer.Start()
    } catch {
        Disconnect-All
        Update-View "$(T 'Error' 'Errore'): $($_.Exception.Message)"
    }
}

# Poll the log every half second until the connection succeeds or fails.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(500)
$timer.Add_Tick({
    $script:ticks++
    if ($script:turboRun) {
        $hs = ''
        try { $hs = "$(& $wgTool show nordlite latest-handshakes)" } catch {}
        $ok = $hs -match '\s[1-9]\d*\s*$'
        if (-not ($ok -or $script:ticks -ge 24)) { return }
        $timer.Stop()
        # the service has read the config: remove the key from disk and do not restart it at boot
        Remove-Item $wgConf -ErrorAction SilentlyContinue
        if ($ok) { Set-Service -Name $tunnel -StartupType Manual; Update-View; return }
        Disconnect-All
        Update-View (T 'NordLynx: no answer from server' 'NordLynx: il server non risponde')
        return
    }
    $log = Get-Content $logFile -Raw -ErrorAction SilentlyContinue
    $ok = $log -match 'Initialization Sequence Completed'
    $bad = $log -match 'AUTH_FAILED'
    if (-not ($ok -or $bad -or $script:proc.HasExited -or $script:ticks -ge 80)) { return }
    $timer.Stop()
    Remove-Item $authFile -ErrorAction SilentlyContinue
    if ($ok) { Update-View; return }
    Disconnect-Vpn
    if ($bad) { Remove-Item $credFile; Update-View (T 'Wrong credentials, enter them again' 'Credenziali sbagliate, reinseriscile') }
    else { Update-View (T 'Not connected, see openvpn.log' 'Non connesso, vedi openvpn.log') }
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
    elseif ($c.PSObject.Properties['cities'] -and @($c.cities).Count -gt 1) { Show-Cities $c }
    elseif ($c.PSObject.Properties['cities']) { Start-Connection $c.id 0 }
    else { Start-Connection $c.countryId $c.cityId }
})
$ui.Turbo.Add_Click({ Enable-Turbo })
$ui.Quit.Add_Click({ Exit-App })
$ui.Kill.Add_Click({
    $old = if (Test-Path $settings) { (Get-Content $settings -Raw | ConvertFrom-Json).server } else { '-' }
    @{ killSwitch = [bool]$ui.Kill.IsChecked; server = $old } | ConvertTo-Json | Set-Content $settings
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

try {
    $all = Invoke-RestMethod "$api/servers/countries" -TimeoutSec 8
    $script:countries = @($all | ForEach-Object {
        $label = if ($Lang -eq 'it' -and $italiano.ContainsKey($_.code)) { $italiano[$_.code] } else { $_.name }
        [pscustomobject]@{ id = $_.id; code = $_.code; name = $_.name; label = $label; cities = $_.cities }
    } | Sort-Object label)
} catch {}
Update-List
Update-View

if ($Shot) {
    $win.ShowInTaskbar = $false; $win.WindowStartupLocation = 'Manual'; $win.Left = -3000
    $win.Show(); $win.UpdateLayout(); $win.Dispatcher.Invoke([action]{}, 'ApplicationIdle')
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
    $win.Show()
    [Windows.Threading.Dispatcher]::Run()
}
