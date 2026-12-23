# Виджет «Часы и погода» для рабочего стола. Удаление: выключить автозапуск в меню,
# закрыть виджет, удалить эту папку и ярлык на рабочем столе.
param([string]$Snapshot)  # путь PNG: сохранить картинку виджета и выйти (для проверки)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$mutex = New-Object Threading.Mutex($false, 'Local\ClockWeatherDesktopWidget')
if (-not $Snapshot -and -not $mutex.WaitOne(0)) { exit }

Add-Type -ReferencedAssemblies PresentationCore, PresentationFramework, WindowsBase, System.Xaml -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;
public static class DesktopPin {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string name);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetLong(IntPtr h, int i, IntPtr v);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [StructLayout(LayoutKind.Sequential)]
    struct WINDOWPOS { public IntPtr hwnd, after; public int x, y, cx, cy; public uint flags; }
    static readonly IntPtr Bottom = new IntPtr(1);

    static IntPtr Hook(IntPtr h, int msg, IntPtr w, IntPtr l, ref bool handled) {
        if (msg == 0x0046) { // WM_WINDOWPOSCHANGING: всегда ниже остальных окон
            var p = (WINDOWPOS)Marshal.PtrToStructure(l, typeof(WINDOWPOS));
            p.after = Bottom;
            p.flags &= ~0x0004u;
            Marshal.StructureToPtr(p, l, false);
        }
        return IntPtr.Zero;
    }

    public static void Pin(IntPtr h) {
        // Владелец окна - рабочий стол, поэтому Win+D его не сворачивает.
        SetLong(h, -8, FindWindow("Progman", null));
        // TOOLWINDOW: нет в панели задач и Alt+Tab.
        SetLong(h, -20, new IntPtr(GetLong(h, -20).ToInt64() | 0x80));
        HwndSource.FromHwnd(h).AddHook(new HwndSourceHook(Hook));
        SetWindowPos(h, Bottom, 0, 0, 0, 0, 0x0013);
    }
}
'@

$ui = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Часы и погода" Width="340" SizeToContent="Height" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize"
        ShowInTaskbar="False" ShowActivated="False" FontFamily="Segoe UI">
  <Border x:Name="Card" CornerRadius="20" Background="#F2182338" BorderBrush="#2B3A57" BorderThickness="1" Padding="20,10,20,16">
    <StackPanel>
      <StackPanel Orientation="Horizontal">
        <TextBlock x:Name="Hm" Foreground="#F2F6FF" FontSize="64" FontWeight="Light"/>
        <TextBlock x:Name="Sec" Foreground="#FFC857" FontSize="22" VerticalAlignment="Bottom" Margin="6,0,0,13"/>
      </StackPanel>
      <TextBlock x:Name="Date" Foreground="#9FB0CE" FontSize="14"/>
      <Border BorderBrush="#2B3A57" BorderThickness="0,1,0,0" Margin="0,12,0,0" Padding="0,10,0,0">
        <StackPanel Orientation="Horizontal">
          <TextBlock x:Name="Icon" Foreground="#FFC857" FontFamily="Segoe UI Symbol" FontSize="34" VerticalAlignment="Center"/>
          <TextBlock x:Name="Temp" Text="—°" Foreground="#F2F6FF" FontSize="30" Margin="12,0,12,0" VerticalAlignment="Center"/>
          <StackPanel VerticalAlignment="Center" Width="190">
            <TextBlock x:Name="Place" Text="Погода" Foreground="#F2F6FF" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <TextBlock x:Name="Desc" Foreground="#9FB0CE" FontSize="12" TextWrapping="Wrap"/>
          </StackPanel>
        </StackPanel>
      </Border>
      <Border BorderBrush="#2B3A57" BorderThickness="0,1,0,0" Margin="0,10,0,0" Padding="0,6,0,0">
      <StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
          <TextBlock x:Name="NetIcon" Text="&#xE701;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#9FB0CE" VerticalAlignment="Center"/>
          <TextBlock x:Name="NetText" Text="Wi-Fi: проверка…" Foreground="#9FB0CE" Margin="10,0,0,0" MaxWidth="260" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" Margin="0,4,0,0">
          <TextBlock x:Name="BtIcon" Text="&#xE702;" FontFamily="Segoe MDL2 Assets" FontSize="14" Foreground="#9FB0CE" VerticalAlignment="Center"/>
          <TextBlock x:Name="BtText" Text="Bluetooth: проверка…" Foreground="#9FB0CE" Margin="10,0,0,0" MaxWidth="260" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </StackPanel>
      </Border>
    </StackPanel>
  </Border>
</Window>
'@
$window = [Windows.Markup.XamlReader]::Parse($ui)
$el = @{}
foreach ($n in 'Card','Hm','Sec','Date','Icon','Temp','Place','Desc','NetIcon','NetText','BtIcon','BtText') { $el[$n] = $window.FindName($n) }

$settingsPath = Join-Path $PSScriptRoot 'settings.json'
$settings = @{ city = $null; lat = $null; lon = $null; left = $null; top = $null; locked = $false }
if (Test-Path $settingsPath) {
    $saved = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in $saved.PSObject.Properties) { $settings[$p.Name] = $p.Value }
}
function Save-Settings { $settings | ConvertTo-Json | Set-Content $settingsPath -Encoding UTF8 }

$ru = [Globalization.CultureInfo]::GetCultureInfo('ru-RU')
function Update-Clock {
    $now = Get-Date
    $el.Hm.Text = $now.ToString('HH:mm')
    $el.Sec.Text = $now.ToString('ss')
    $d = $now.ToString('dddd, d MMMM', $ru)
    $el.Date.Text = $d.Substring(0,1).ToUpper($ru) + $d.Substring(1)
}

# Загрузка идёт в фоне, чтобы часы не замирали.
$script:pending = $null
$script:nextRefresh = Get-Date
function Start-Weather {
    $script:nextRefresh = (Get-Date).AddMinutes(15)
    if (-not $settings.city) { $el.Desc.Text = 'Правый клик → Город'; return }
    $el.Place.Text = $settings.city
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $lat = ([double]$settings.lat).ToString($inv); $lon = ([double]$settings.lon).ToString($inv)
    $client = New-Object Net.WebClient
    $client.Encoding = [Text.Encoding]::UTF8
    $script:pending = $client.DownloadStringTaskAsync("https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon&current=temperature_2m,apparent_temperature,weather_code,is_day&timezone=auto")
}
function Complete-Weather {
    if (-not $script:pending -or -not $script:pending.IsCompleted) { return }
    $task = $script:pending; $script:pending = $null
    if ($task.IsFaulted -or $task.IsCanceled) {
        $el.Desc.Text = 'Нет связи, повторю через минуту'
        $script:nextRefresh = (Get-Date).AddMinutes(1)
        return
    }
    $c = ($task.Result | ConvertFrom-Json).current
    $code = [int]$c.weather_code
    $sun = if ($c.is_day) { 0x2600 } else { 0x263E }
    $sky = switch ($code) {
        0 { $sun, 'Ясно' }
        { $_ -in 1,2 } { $sun, 'Переменная облачность' }
        3 { 0x2601, 'Пасмурно' }
        { $_ -in 45,48 } { 0x2601, 'Туман' }
        { $_ -in 51,53,55,56,57 } { 0x2614, 'Морось' }
        { $_ -in 61,63,65,66,67,80,81,82 } { 0x2614, 'Дождь' }
        { $_ -in 71,73,75,77,85,86 } { 0x2744, 'Снег' }
        { $_ -in 95,96,99 } { 0x26A1, 'Гроза' }
        default { 0x2013, '' }
    }
    $el.Icon.Text = [string][char]$sky[0]
    $el.Temp.Text = '{0}°' -f [math]::Round($c.temperature_2m)
    $el.Desc.Text = '{0}, ощущается {1}°' -f $sky[1], [math]::Round($c.apparent_temperature)
}

# Wi-Fi и Bluetooth опрашиваются в отдельном потоке: системные запросы небыстрые.
$statusProbe = {
    $net = @{ text = 'Нет подключения'; on = $false; glyph = 0xE701 }
    try {
        $up = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' -and "$($_.PhysicalMediaType)" -ne 'BlueTooth' })
        $wifi = $up | Where-Object { "$($_.PhysicalMediaType)" -like '*802.11*' } | Select-Object -First 1
        $adapter = if ($wifi) { $wifi } else { $up | Select-Object -First 1 }
        if ($adapter) {
            $name = (Get-NetConnectionProfile -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue).Name
            if (-not $name) { $name = 'подключено' }
            $net.on = $true
            if ($wifi) { $net.text = "Wi-Fi: $name" } else { $net.text = "Кабель: $name"; $net.glyph = 0xE839 }
        }
    } catch { $net.text = 'Сеть: статус недоступен' }

    $bt = @{ text = 'Bluetooth: статус недоступен'; on = $false }
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
        function Wait-WinRt($op, $type) { $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op)); if (-not $t.Wait(8000)) { throw 'timeout' }; $t.Result }
        [void][Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime]
        [void][Windows.Devices.Enumeration.DeviceInformation,Windows.Devices.Enumeration,ContentType=WindowsRuntime]
        [void][Windows.Devices.Bluetooth.BluetoothDevice,Windows.Devices.Bluetooth,ContentType=WindowsRuntime]
        [void][Windows.Devices.Bluetooth.BluetoothLEDevice,Windows.Devices.Bluetooth,ContentType=WindowsRuntime]
        $radio = Wait-WinRt ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]) | Where-Object { "$($_.Kind)" -eq 'Bluetooth' } | Select-Object -First 1
        if (-not $radio) { $bt.text = 'Bluetooth: нет адаптера' }
        elseif ("$($radio.State)" -ne 'On') { $bt.text = 'Bluetooth: выключен' }
        else {
            $connected = [Windows.Devices.Bluetooth.BluetoothConnectionStatus]::Connected
            $names = @(foreach ($selector in [Windows.Devices.Bluetooth.BluetoothDevice]::GetDeviceSelectorFromConnectionStatus($connected), [Windows.Devices.Bluetooth.BluetoothLEDevice]::GetDeviceSelectorFromConnectionStatus($connected)) {
                Wait-WinRt ([Windows.Devices.Enumeration.DeviceInformation]::FindAllAsync($selector)) ([Windows.Devices.Enumeration.DeviceInformationCollection]) | ForEach-Object { $_.Name }
            }) | Where-Object { $_ } | Select-Object -Unique
            if ($names) { $bt.text = @($names) -join ', '; $bt.on = $true } else { $bt.text = 'Bluetooth: нет устройств' }
        }
    } catch { }
    @{ net = $net; bt = $bt }
}
$probe = [PowerShell]::Create()
[void]$probe.AddScript($statusProbe.ToString())
$script:probing = $null
$script:nextProbe = Get-Date
function Set-Row($icon, $label, $state) {
    $label.Text = $state.text
    $label.Foreground = $icon.Foreground = if ($state.on) { '#F2F6FF' } else { '#9FB0CE' }
    if ($state.on) { $icon.Foreground = '#FFC857' }
}
function Update-Status {
    if (-not $script:probing) {
        if ((Get-Date) -ge $script:nextProbe) { $script:probing = $probe.BeginInvoke() }
        return
    }
    if (-not $script:probing.IsCompleted) { return }
    try {
        $result = $probe.EndInvoke($script:probing)[0]
        $el.NetIcon.Text = [string][char]$result.net.glyph
        Set-Row $el.NetIcon $el.NetText $result.net
        Set-Row $el.BtIcon $el.BtText $result.bt
    } catch { }
    $script:probing = $null
    $script:nextProbe = (Get-Date).AddSeconds(10)
}

function Request-City {
    $dialog = [Windows.Markup.XamlReader]::Parse(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Title="Город для погоды"
        Width="320" SizeToContent="Height" WindowStartupLocation="CenterScreen" ResizeMode="NoResize" Topmost="True">
  <StackPanel Margin="16">
    <TextBlock Text="Название города"/>
    <TextBox Margin="0,8" Padding="4"/>
    <Button Content="Показать" IsDefault="True" Padding="4"/>
  </StackPanel>
</Window>
'@)
    $box = $dialog.Content.Children[1]
    $dialog.Content.Children[2].add_Click({ $dialog.DialogResult = $true })
    $dialog.add_ContentRendered({ $dialog.Activate(); $box.Focus() })
    if (-not $dialog.ShowDialog() -or -not $box.Text.Trim()) { return }
    try {
        $client = New-Object Net.WebClient
        $client.Encoding = [Text.Encoding]::UTF8
        $url = 'https://geocoding-api.open-meteo.com/v1/search?count=1&language=ru&name=' + [uri]::EscapeDataString($box.Text.Trim())
        $hit = ($client.DownloadString($url) | ConvertFrom-Json).results | Select-Object -First 1
        if (-not $hit) { [void][Windows.MessageBox]::Show('Город не найден. Проверьте название.', 'Часы и погода'); return }
        $settings.city = $hit.name; $settings.lat = $hit.latitude; $settings.lon = $hit.longitude
        Save-Settings
        $el.Icon.Text = ''; $el.Temp.Text = '—°'; $el.Desc.Text = 'Загрузка…'
        Start-Weather
    } catch {
        [void][Windows.MessageBox]::Show('Нет связи с сервисом погоды. Попробуйте ещё раз.', 'Часы и погода')
    }
}

$startupLink = Join-Path ([Environment]::GetFolderPath('Startup')) 'Часы и погода.lnk'
function Set-Autostart([bool]$on) {
    if (-not $on) { Remove-Item -LiteralPath $startupLink -ErrorAction SilentlyContinue; return }
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($startupLink)
    $link.TargetPath = "$env:SystemRoot\System32\conhost.exe"
    $link.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
    $link.Save()
}

$menu = New-Object Windows.Controls.ContextMenu
function Add-Item($text, $action) {
    $item = New-Object Windows.Controls.MenuItem
    $item.Header = $text
    $item.add_Click($action)
    [void]$menu.Items.Add($item)
    $item
}
[void](Add-Item 'Город…' { Request-City })
$lockItem = Add-Item 'Закрепить положение' { $settings.locked = $lockItem.IsChecked; Save-Settings }
$lockItem.IsCheckable = $true; $lockItem.IsChecked = [bool]$settings.locked
$autoItem = Add-Item 'Запускать вместе с Windows' { Set-Autostart $autoItem.IsChecked }
$autoItem.IsCheckable = $true; $autoItem.IsChecked = Test-Path -LiteralPath $startupLink
[void](Add-Item 'Выход' { $window.Close() })
$el.Card.ContextMenu = $menu

$el.Card.add_MouseLeftButtonDown({
    if ($settings.locked) { return }
    $window.DragMove()
    $settings.left = $window.Left; $settings.top = $window.Top
    Save-Settings
})

$area = [Windows.SystemParameters]::WorkArea
$window.Left = $area.Right - 360; $window.Top = $area.Top + 20
# Сохранённое место берём, только если оно всё ещё на экране.
if ($null -ne $settings.left -and
    $settings.left -ge [Windows.SystemParameters]::VirtualScreenLeft -and
    $settings.left -lt ([Windows.SystemParameters]::VirtualScreenLeft + [Windows.SystemParameters]::VirtualScreenWidth - 100) -and
    $settings.top -ge [Windows.SystemParameters]::VirtualScreenTop -and
    $settings.top -lt ([Windows.SystemParameters]::VirtualScreenTop + [Windows.SystemParameters]::VirtualScreenHeight - 100)) {
    $window.Left = $settings.left; $window.Top = $settings.top
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(500)
$timer.add_Tick({
    Update-Clock
    Complete-Weather
    Update-Status
    if (-not $script:pending -and (Get-Date) -ge $script:nextRefresh) { Start-Weather }
})

$window.add_SourceInitialized({ [DesktopPin]::Pin((New-Object Windows.Interop.WindowInteropHelper($window)).Handle) })
$window.add_ContentRendered({
    if ($Snapshot) {
        if ($script:pending) { [void]$script:pending.Wait(15000); Complete-Weather }
        Update-Status
        if ($script:probing) { [void]$script:probing.AsyncWaitHandle.WaitOne(20000); Update-Status }
        $window.UpdateLayout()
        $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap([int]$window.ActualWidth, [int]$window.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($el.Card)
        $png = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
        $stream = [IO.File]::Create($Snapshot); $png.Save($stream); $stream.Close()
        $window.Close()
    } elseif (-not $settings.city) { Request-City }
})

Update-Clock
Start-Weather
$timer.Start()
[void]$window.ShowDialog()
$timer.Stop()
$probe.Dispose()
