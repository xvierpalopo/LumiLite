<#
.SYNOPSIS
  Installs LumiLite-Setup.exe on this PC and drives the real app: pill, every tab, dropdowns, campus sign-in window, quit, uninstall.

.EXAMPLE
  pwsh windows\scripts\smoke-test.ps1 -Setup windows\dist\LumiLite-Setup.exe -Campus UGM

.NOTES
  Meant for CI or a test PC: it replaces %LOCALAPPDATA%\LumiLite\settings.json and uninstalls the app at the end.
  Needs an interactive desktop. It never signs in; it only checks that the campus sign-in window opens and cleans up.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Setup,
    [ValidateSet('UI', 'UGM', 'ITB')][string]$Campus = 'UI',
    [string]$OutDir = 'smoke-output'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Drawing, System.Windows.Forms
Add-Type -Namespace Lumi -Name Mouse -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
[DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT r);
[DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out RECT r);
'@
[void][Lumi.Mouse]::SetProcessDPIAware()

$UIA = [System.Windows.Automation.AutomationElement]
$Tree = [System.Windows.Automation.TreeScope]
$Type = [System.Windows.Automation.ControlType]
$dataDir = Join-Path $env:LOCALAPPDATA 'LumiLite'
$appDir = Join-Path $env:LOCALAPPDATA 'Programs\LumiLite'
$exe = Join-Path $appDir 'LumiLite.exe'
$crashLog = Join-Path $dataDir 'crash.log'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$script:shot = 0

function Step([string]$text) { Write-Host "==> $text" }
function Assert([bool]$ok, [string]$what) { if (-not $ok) { throw "FAILED: $what" }; Write-Host "    ok: $what" }
function Wait-Until([scriptblock]$test, [int]$seconds, [string]$what) {
    $until = (Get-Date).AddSeconds($seconds)
    do {
        $value = & $test
        if ($value) { return $value }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $until)
    throw "FAILED: timed out after $seconds s waiting for $what"
}
function Save-Screen([string]$name) {
    $script:shot++
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = [System.Drawing.Bitmap]::new($b.Width, $b.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
        $bmp.Save((Join-Path (Resolve-Path $OutDir) ('{0:00}-{1}.png' -f $script:shot, $name)))
    } finally { $g.Dispose(); $bmp.Dispose() }
}
function Get-AppWindow([string]$titlePattern) {
    $cond = [System.Windows.Automation.PropertyCondition]::new($UIA::ProcessIdProperty, $script:app.Id)
    foreach ($w in $UIA::RootElement.FindAll($Tree::Children, $cond)) {
        if ($w.Current.Name -match $titlePattern) { return $w }
    }
    return $null
}
function Find-Element($root, $controlType, [string]$name) {
    $cond = [System.Windows.Automation.AndCondition]::new(
        [System.Windows.Automation.PropertyCondition]::new($UIA::ControlTypeProperty, $controlType),
        [System.Windows.Automation.PropertyCondition]::new($UIA::NameProperty, $name))
    return $root.FindFirst($Tree::Descendants, $cond)
}
function Find-Text($root, [string]$pattern) {
    $cond = [System.Windows.Automation.PropertyCondition]::new($UIA::ControlTypeProperty, $Type::Text)
    foreach ($t in $root.FindAll($Tree::Descendants, $cond)) { if ($t.Current.Name -match $pattern) { return $t.Current.Name } }
    return $null
}
function Move-Mouse($rect) { [void][Lumi.Mouse]::SetCursorPos([int]($rect.X + $rect.Width / 2), [int]($rect.Y + $rect.Height / 2)) }
function Click-Rect($rect) {
    Move-Mouse $rect
    Start-Sleep -Milliseconds 120
    [Lumi.Mouse]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [Lumi.Mouse]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
}
function Invoke-Button($button) { $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke() }
function Get-Pill { Get-AppWindow '^Lumi Lite$' }
function Test-Expanded { $p = Get-Pill; return ($null -ne $p) -and ($p.Current.BoundingRectangle.Height -gt 200) }
function Open-Card {
    if (Test-Expanded) { return }
    Click-Rect (Get-Pill).Current.BoundingRectangle
    [void](Wait-Until { Test-Expanded } 10 'the card to open after a click')
}
function Select-Tab([string]$name) {
    Open-Card
    $tab = Wait-Until { Find-Element (Get-Pill) $Type::TabItem $name } 10 "tab '$name'"
    $tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
    Start-Sleep -Milliseconds 700
}
function Get-FrameSize {
    $hwnd = [IntPtr](Get-Pill).Current.NativeWindowHandle
    $w = [Lumi.Mouse+RECT]::new(); $c = [Lumi.Mouse+RECT]::new()
    [void][Lumi.Mouse]::GetWindowRect($hwnd, [ref]$w); [void][Lumi.Mouse]::GetClientRect($hwnd, [ref]$c)
    return ($w.Right - $w.Left - $c.Right) + ($w.Bottom - $w.Top - $c.Bottom)
}
function Get-SyncFolders { @(Get-ChildItem $env:TEMP -Directory -Filter 'LumiLite-sync-*' -ErrorAction SilentlyContinue) }

# The sign-in page is not exposed to UI Automation, so read it through WebView2's DevTools port.
# WebView2 opens the port only because this test sets the variable; the app itself never does.
$debugPort = 9222
$env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = "--remote-debugging-port=$debugPort"
function Get-LoginPage([int]$port) {
    try {
        $pages = Invoke-RestMethod "http://127.0.0.1:$port/json/list" -TimeoutSec 3
        $page = $pages | Where-Object { $_.type -eq 'page' } | Select-Object -First 1
        if (-not $page) { return $null }
        $ws = [System.Net.WebSockets.ClientWebSocket]::new()
        $cts = [System.Threading.CancellationTokenSource]::new(5000)
        try {
            [void]$ws.ConnectAsync([uri]$page.webSocketDebuggerUrl, $cts.Token).GetAwaiter().GetResult()
            $js = "[location.host, !!document.querySelector('input[type=password],input[type=email],input[name=username],input[name=loginfmt]')].join('|')"
            $msg = @{ id = 1; method = 'Runtime.evaluate'; params = @{ expression = $js } } | ConvertTo-Json -Compress
            [void]$ws.SendAsync([ArraySegment[byte]]::new([System.Text.Encoding]::UTF8.GetBytes($msg)), 'Text', $true, $cts.Token).GetAwaiter().GetResult()
            $buffer = [byte[]]::new(16384)
            $n = $ws.ReceiveAsync([ArraySegment[byte]]::new($buffer), $cts.Token).GetAwaiter().GetResult().Count
            $reply = [System.Text.Encoding]::UTF8.GetString($buffer, 0, $n) | ConvertFrom-Json
            $pageHost, $hasField = $reply.result.result.value -split '\|'
            return [pscustomobject]@{ Host = $pageHost; HasField = $hasField -eq 'true' }
        } finally { $ws.Dispose(); $cts.Dispose() }
    } catch { return $null } # Port not open yet, or the page is between two redirects.
}

$script:app = $null
try {
    Step 'Silent install'
    $p = Start-Process -FilePath (Resolve-Path $Setup) -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/TASKS=startup', "/LOG=$(Join-Path (Resolve-Path $OutDir) 'setup.log')" -Wait -PassThru
    Assert ($p.ExitCode -eq 0) "setup exit code 0 (got $($p.ExitCode))"
    Assert (Test-Path $exe) "installed $exe"
    $run = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run').LumiLite
    Assert ($run -eq "`"$exe`" --autostart") "login entry points at the installed app"

    New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
    Remove-Item $crashLog -ErrorAction SilentlyContinue
    $campusIndex = @{ UI = 0; UGM = 1; ITB = 2 }[$Campus]
    Set-Content (Join-Path $dataDir 'settings.json') "{`"Campus`":$campusIndex,`"ProactiveWeatherAlerts`":false}" -Encoding utf8

    Step 'Launch'
    [void][Lumi.Mouse]::SetCursorPos(5, 600)
    $script:app = Start-Process -FilePath $exe -PassThru
    [void](Wait-Until { if ($script:app.HasExited) { throw "FAILED: app exited at startup with code $($script:app.ExitCode)" }; Get-Pill } 40 'the pill window')
    Start-Sleep -Seconds 3
    Save-Screen 'pill'
    Assert (-not $script:app.HasExited) 'app is still running after startup'
    Assert (-not (Test-Expanded)) 'starts as a collapsed pill'

    Assert ((Get-FrameSize) -eq 0) 'no window frame around the pill'

    Step 'Second launch does not add a second pill'
    $second = Start-Process -FilePath $exe -PassThru
    Assert ($second.WaitForExit(15000)) 'second instance exits by itself'
    Assert (-not $script:app.HasExited) 'first instance keeps running'

    Step 'Open every tab'
    foreach ($tab in 'Today', 'Academic', 'Media', 'Weather', 'Focus', 'Social', 'Settings') {
        Select-Tab $tab
        Save-Screen "tab-$($tab.ToLower())"
        Assert (-not $script:app.HasExited) "tab '$tab' opens"
    }

    Step 'Weather alert banner'
    Select-Tab 'Weather'
    Invoke-Button (Wait-Until { Find-Element (Get-Pill) $Type::Button 'Rainy' } 10 'the Rainy preview button')
    [void](Wait-Until { Find-Text (Get-Pill) '^Hujan Terpantau' } 10 'the rain alert')
    Save-Screen 'weather-alert'
    Invoke-Button (Find-Element (Get-Pill) $Type::Button 'OK')
    Select-Tab 'Settings'

    Step 'Dropdown stays open under the pointer and its choice is saved'
    $combo = Wait-Until { Find-Element (Get-Pill) $Type::ComboBox 'Theme' } 10 'the Theme dropdown'
    $combo.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
    $item = Wait-Until { Find-Element (Get-Pill) $Type::ListItem 'Light' } 10 "the 'Light' choice"
    Move-Mouse $item.Current.BoundingRectangle
    Start-Sleep -Milliseconds 1500
    Assert (Test-Expanded) 'card stays open while the pointer is on the dropdown'
    Save-Screen 'dropdown'
    Click-Rect $item.Current.BoundingRectangle
    [void](Wait-Until { (Get-Content (Join-Path $dataDir 'settings.json') -Raw) -match '"Theme":1\b' } 10 'Theme=Light in settings.json')
    Save-Screen 'light-theme'

    Step 'Focus timer runs'
    Select-Tab 'Focus'
    Invoke-Button (Find-Element (Get-Pill) $Type::Button 'Start')
    [void](Wait-Until { Find-Text (Get-Pill) '^24:\d\d$' } 10 'the countdown to move')

    Step "$Campus sign-in window"
    Select-Tab 'Academic'
    Invoke-Button (Wait-Until { Find-Element (Get-Pill) $Type::Button 'Sync Now' } 10 'the Sync Now button')
    $sync = Wait-Until { Get-AppWindow '^Login via' } 40 'the campus sign-in window'
    Write-Host "    window: $($sync.Current.Name)"
    [void](Wait-Until { @(Get-SyncFolders).Count -gt 0 } 20 'the temporary browser profile')
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $box = $sync.Current.BoundingRectangle
    Assert ($box.Bottom -le $area.Bottom + 8 -and $box.Right -le $area.Right + 8) 'sign-in window fits the screen'
    try {
        # SLCM alone loads a 7.5 MB script before it redirects to SSO UI, so give slow pages time.
        $expected = @{ UI = '^(login|sso)\.ui\.ac\.id$'; UGM = '^sso\.ugm\.ac\.id$'; ITB = '^login\.microsoftonline\.com$' }[$Campus]
        $login = Wait-Until { $l = Get-LoginPage $debugPort; if ($l -and $l.HasField -and $l.Host -match $expected) { $l } } 100 "the $Campus login form"
        Write-Host "    ok: login form shown by $($login.Host)"
    } finally {
        Start-Sleep -Seconds 1
        Save-Screen "sync-$($Campus.ToLower())"
        Write-Host "    status: $(Find-Text $sync '(Opening|complete any|did not load|finish UGM|Blocked)')"
    }
    $blocked = Find-Text $sync '^Blocked a page'
    Assert ($null -eq $blocked) "no sign-in page is blocked by the allowlist $blocked"
    Invoke-Button (Find-Element $sync $Type::Button 'Cancel')
    [void](Wait-Until { $null -eq (Get-AppWindow '^Login via') } 20 'the sign-in window to close')
    [void](Wait-Until { @(Get-SyncFolders).Count -eq 0 } 30 'the temporary browser profile to be erased')
    Select-Tab 'Academic'
    [void](Wait-Until { Find-Text (Get-Pill) '^Sync cancelled' } 10 'the result next to Sync Now')
    Save-Screen 'sync-cancelled'

    Step 'Quit'
    Select-Tab 'Settings'
    Invoke-Button (Wait-Until { Find-Element (Get-Pill) $Type::Button 'Quit Lumi Lite' } 10 'the Quit button')
    Assert ($script:app.WaitForExit(15000)) 'app quits'

    $log = if (Test-Path $crashLog) { Get-Content $crashLog -Raw } else { '' }
    if ($log) { Write-Host "::warning::crash.log is not empty"; Write-Host $log }
    Assert ($log -notmatch 'UnhandledException|WinUI startup|Loading App\.xaml|Creating the main window') 'no unhandled errors in crash.log'

    Step 'Uninstall'
    Start-Process -FilePath (Join-Path $appDir 'unins000.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -Wait
    [void](Wait-Until { -not (Test-Path $exe) } 30 'the app files to be removed')
    $props = Get-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    Assert ($props.GetValueNames() -notcontains 'LumiLite') 'login entry removed'
    Write-Host "SMOKE TEST PASSED ($Campus)"
} catch {
    try { Save-Screen 'failure' } catch { Write-Host "No screenshot: $_" }
    if (Test-Path $crashLog) { Write-Host '---- crash.log ----'; Get-Content $crashLog -Raw | Write-Host }
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 2; StartTime = (Get-Date).AddMinutes(-10) } -MaxEvents 5 -ErrorAction SilentlyContinue |
        ForEach-Object { Write-Host "---- event: $($_.ProviderName)`n$($_.Message)" }
    throw
} finally {
    if (Test-Path $crashLog) { Copy-Item $crashLog $OutDir }
    if ($script:app -and -not $script:app.HasExited) { $script:app.Kill() }
}
