# NordLite (window). -Shot saves a PNG preview without connecting anything.
param([ValidateSet('en','it')][string]$Lang = $(if ((Get-UICulture).TwoLetterISOLanguageName -eq 'it') { 'it' } else { 'en' }), [string]$Shot, [switch]$FakeOn)
function T([string]$en, [string]$it) { if ($Lang -eq 'it') { $it } else { $en } }
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$dir      = $PSScriptRoot
$openvpn  = "$env:ProgramFiles\OpenVPN\bin\openvpn.exe"
$credFile = "$dir\credenziali.xml"
$authFile = "$dir\auth.tmp"
$logFile  = "$dir\openvpn.log"
$config   = "$dir\server.ovpn"
$exitName = 'NordLiteExit'
$api      = 'https://api.nordvpn.com/v1'

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="NordLite" Width="400" Height="690" ResizeMode="CanMinimize"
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
      <TextBlock Text="&#xE7E8;" FontFamily="Segoe MDL2 Assets" FontSize="54" Foreground="White"/>
    </Button>
    <TextBlock x:Name="State" DockPanel.Dock="Top" FontSize="24" FontWeight="SemiBold" HorizontalAlignment="Center"/>
    <TextBlock x:Name="Hint" DockPanel.Dock="Top" FontSize="12" Foreground="#8C99B5" HorizontalAlignment="Center" Margin="0,2,0,14"/>
    <Border DockPanel.Dock="Top" Background="#18213A" CornerRadius="12" Padding="16,12">
      <TextBlock x:Name="Info" FontSize="13" LineHeight="21"/>
    </Border>
    <TextBlock DockPanel.Dock="Top" x:Name="Pick" Foreground="#8C99B5" FontSize="12" Margin="2,16,0,6"/>
    <TextBox x:Name="Search" DockPanel.Dock="Top" Background="#18213A" Foreground="White" CaretBrush="White" BorderThickness="0" Padding="10,8" FontSize="14"/>
    <Button x:Name="Creds" DockPanel.Dock="Bottom" Background="Transparent" BorderThickness="0" Foreground="#6C7A99" Cursor="Hand" Margin="0,8,0,0"/>
    <ListBox x:Name="List" Margin="0,8,0,0" Background="Transparent" BorderThickness="0" Foreground="#E8ECF4" FontSize="14" DisplayMemberPath="label"/>
  </DockPanel>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}; 'Power','State','Hint','Info','Search','List','Creds','Pick' | ForEach-Object { $ui[$_] = $win.FindName($_) }
$ui.Pick.Text = T 'Pick a country' 'Scegli un paese'
$ui.Creds.Content = T 'Change credentials' 'Cambia credenziali'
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

function Show-Busy($text) {
    $ui.State.Text = $text
    $ui.State.Foreground = & $brush '#F5B942'
    $ui.Power.Background = & $brush '#8A6A22'
    $ui.Power.BorderBrush = & $brush '#F5B942'
    $ui.Power.IsEnabled = $ui.List.IsEnabled = $false
    # let the window repaint before the network calls
    $win.Dispatcher.Invoke([action]{}, 'Background')
}

function Update-View([string]$message) {
    $on = if ($Shot) { [bool]$FakeOn } else { [bool](Get-Vpn) }
    $ui.Power.IsEnabled = $ui.List.IsEnabled = $true
    $ui.Power.Background  = & $brush $(if ($on) { '#1FA971' } else { '#2A3450' })
    $ui.Power.BorderBrush = & $brush $(if ($on) { '#5CF0B4' } else { '#4A5878' })
    $ui.State.Text = if ($on) { T 'PROTECTED' 'PROTETTO' } else { T 'NOT PROTECTED' 'NON PROTETTO' }
    $ui.State.Foreground = & $brush $(if ($on) { '#5CF0B4' } else { '#8C99B5' })
    $ui.Hint.Text = if ($message) { $message } elseif ($on) { T 'Press to turn off and close' 'Premi per spegnere e chiudere' } else { T 'Press for the recommended server' 'Premi per il server consigliato' }

    $me = $null
    try { $me = Invoke-RestMethod "$api/helpers/ips/insights" -TimeoutSec 4 } catch {}
    $server = '-'
    if ($on -and (Get-Content $config -Raw -ErrorAction SilentlyContinue) -match 'CN=([\w-]+)\.nordvpn') { $server = $Matches[1] }
    $country = if ($me) { $me.country } else { '?' }
    $ip = if ($Shot) { 'xx.xx.xx.xx' } elseif ($me) { $me.ip } else { T 'unreachable' 'non raggiungibile' }
    $ui.Info.Text = "Server:  $server`n$(T 'Country' 'Paese'):  $country`nIP:  $ip"
}

function Update-List {
    $q = $ui.Search.Text.Trim()
    $ui.List.ItemsSource = @($script:countries | Where-Object { -not $q -or $_.label -like "*$q*" -or $_.name -like "*$q*" -or $_.code -eq $q })
}

function Start-Connection([int]$countryId) {
    if (-not (Test-Path $openvpn)) { Update-View (T 'OpenVPN missing: run nord.ps1' 'Manca OpenVPN: avvia nord.ps1'); return }
    if (-not (Test-Path $credFile)) { Set-Credentials }
    if (-not (Test-Path $credFile)) { Update-View (T 'Credentials needed' 'Servono le credenziali'); return }
    try {
        Show-Busy (T 'CONNECTING...' 'CONNESSIONE...')
        Disconnect-Vpn
        $filter = 'filters%5Bservers_technologies%5D%5Bidentifier%5D=openvpn_udp&limit=1'
        if ($countryId) { $filter += "&filters%5Bcountry_id%5D=$countryId" }
        $servers = Invoke-RestMethod "$api/servers/recommendations?$filter" -TimeoutSec 10
        $server = @($servers)[0].hostname
        if (-not $server) { throw (T 'no server available' 'nessun server disponibile') }
        $ui.Hint.Text = $server
        Invoke-WebRequest "https://downloads.nordcdn.com/configs/files/ovpn_udp/servers/$server.udp.ovpn" -OutFile $config -UseBasicParsing -TimeoutSec 15

        $cred = Import-Clixml $credFile
        [IO.File]::WriteAllLines($authFile, [string[]]@($cred.UserName, $cred.GetNetworkCredential().Password))
        Remove-Item $logFile -ErrorAction SilentlyContinue
        $script:proc = Start-Process $openvpn -WindowStyle Hidden -PassThru -ArgumentList "--config `"$config`" --auth-user-pass `"$authFile`" --log `"$logFile`" --service $exitName 0"
        $script:ticks = 0
        $timer.Start()
    } catch {
        Remove-Item $authFile -ErrorAction SilentlyContinue
        Update-View "$(T 'Error' 'Errore'): $($_.Exception.Message)"
    }
}

# Poll the log every half second until the connection succeeds or fails.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(500)
$timer.Add_Tick({
    $script:ticks++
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
    if (-not (Get-Vpn)) { Start-Connection 0; return }
    Show-Busy (T 'TURNING OFF...' 'SPENGO...')
    Disconnect-Vpn
    if (Get-Vpn) { Update-View (T 'Could not turn it off' 'Non sono riuscito a spegnere') } else { $win.Close() }
})
$ui.List.Add_SelectionChanged({
    $c = $ui.List.SelectedItem
    if ($c) { $ui.List.SelectedItem = $null; Start-Connection $c.id }
})
$ui.Search.Add_TextChanged({ Update-List })
$ui.Creds.Add_Click({ Set-Credentials })
# closed mid-connection: leave no process or password behind
$win.Add_Closing({ if ($timer.IsEnabled) { $timer.Stop(); Disconnect-Vpn; Remove-Item $authFile -ErrorAction SilentlyContinue } })

try {
    $all = Invoke-RestMethod "$api/servers/countries" -TimeoutSec 8
    $script:countries = @($all | ForEach-Object {
        $label = if ($Lang -eq 'it' -and $italiano.ContainsKey($_.code)) { $italiano[$_.code] } else { $_.name }
        [pscustomobject]@{ id = $_.id; code = $_.code; name = $_.name; label = $label }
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
    $win.ShowDialog() | Out-Null
}
