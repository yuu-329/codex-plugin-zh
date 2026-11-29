param([switch]$Inspect, [int]$MonitorPid)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,PresentationFramework,WindowsBase,System.Windows.Forms
[void][Reflection.Assembly]::LoadFrom((Join-Path $PSScriptRoot 'Start.exe'))
$walker = [Windows.Automation.TreeWalker]::RawViewWalker
$textType = New-Object Windows.Automation.PropertyCondition (
    [Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Text)
$buttonType = New-Object Windows.Automation.PropertyCondition (
    [Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
$detailTypes = New-Object Windows.Automation.OrCondition ($textType, $buttonType)
$detailCache = New-Object Windows.Automation.CacheRequest
foreach ($property in 'NameProperty','ControlTypeProperty','BoundingRectangleProperty','ClassNameProperty') {
    $detailCache.Add([Windows.Automation.AutomationElement]::$property)
}

function Get-ActiveCodex {
    $handle = [PluginWindow]::GetForegroundWindow()
    if ($handle -eq [IntPtr]::Zero) { return }
    [uint32]$windowPid = 0
    [void][PluginWindow]::GetWindowThreadProcessId($handle, [ref]$windowPid)
    if ($windowPid -eq $PID) {
        if ($script:lastHandle -and [PluginWindow]::IsWindow($script:lastHandle) -and ![PluginWindow]::IsIconic($script:lastHandle)) {
            return $script:lastCodex
        }
        return
    }
    $owner = Get-Process -Id $windowPid -ErrorAction SilentlyContinue
    if ($owner.ProcessName -notin 'ChatGPT', 'Codex') { return }
    $window = [Windows.Automation.AutomationElement]::FromHandle($handle)
    if ($window.Current.ClassName -eq 'Chrome_WidgetWin_1') {
        $script:lastHandle = $handle
        $script:lastCodex = $window
        $window
    }
}
function Clear-Prefix($value, $title) {
    if ($title) {
        $prefix = '^' + [regex]::Escape($title) + '\s+'
        $value = $value -ireplace $prefix, '' -ireplace $prefix, ''
    }
    if ($value -match '^[^•]{1,100} • (.+)$') { $value = $Matches[1] }
    $value.Trim()
}
function Get-InstalledDescriptions {
    $cache = Join-Path $env:USERPROFILE '.codex\plugins\cache\openai-curated-remote'
    $descriptions = @{}
    if (!(Test-Path -LiteralPath $cache -PathType Container)) { return $descriptions }
    foreach ($plugin in Get-ChildItem -LiteralPath $cache -Directory) {
        foreach ($version in Get-ChildItem -LiteralPath $plugin.FullName -Directory | Sort-Object LastWriteTime -Descending) {
            $file = Join-Path $version.FullName 'plugin.json'
            if (!(Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            try {
                $manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath $file | ConvertFrom-Json
                $entry = $manifest.extensions.'com.openai'.interface
                if (!$entry) { $entry = $manifest.interface }
                if ($entry.displayName) { $descriptions[$entry.displayName] = $entry }
                break
            } catch { continue }
        }
    }
    $descriptions
}

function Test-DescriptionParent($element) {
    $parent = $walker.GetParent($element)
    for ($i = 0; $parent -and $i -lt 4; $i++) {
        if ($parent.Current.ClassName -match '(?:^|\s)font-content(?:\s|$)') { return $true }
        $parent = $walker.GetParent($parent)
    }
    $false
}
function Get-Details($window, $view) {
    $title = $view.Title
    $boundary = $view.Anchor.Current.BoundingRectangle.Left
    $section = ''
    $informationLabel = ''
    $detailCache.Push()
    try { $items = $window.FindAll('Descendants', $detailTypes) } finally { $detailCache.Pop() }
    $rows = @(foreach ($element in $items) {
        $item = $element.Cached
        $name = $item.Name
        if (!$name -or $item.BoundingRectangle.Left -lt ($boundary - 18)) { continue }
        if ($name -match '^由 .+ 发布 • (.+)$') {
            [pscustomobject]@{ label = '简介'; source = $Matches[1] }
        } elseif ($item.ClassName -like 'prompt-*') {
            [pscustomobject]@{ label = '示例'; source = (Clear-Prefix $name $title) }
        } elseif ($item.ControlType -eq [Windows.Automation.ControlType]::Text) {
            if ($name -match '^(应用|技能|信息)(?:\s+\d+)?$') { $section = $Matches[1] }
            if ($informationLabel) {
                if ($name -match '^[A-Za-z]') { [pscustomobject]@{ label = $informationLabel; source = $name } }
                $informationLabel = ''
            } elseif ($section -eq '信息' -and $name -in '功能','类别') {
                $informationLabel = $name
            } elseif (!$section -and $name -ne $title -and $name -match '[A-Za-z]' -and (Test-DescriptionParent $element)) {
                [pscustomobject]@{ label = '介绍'; source = $name }
            }
        } elseif ($section -in '应用','技能' -and $item.ClassName -like 'flex flex-col gap-2.5 rounded-*') {
            $appTitle = $element.FindFirst('Descendants', $textType)
            $prefix = if ($appTitle) { $appTitle.Current.Name } else { $title }
            [pscustomobject]@{ label = $section; source = (Clear-Prefix $name $prefix) }
        }
    })
    if (!$rows.Count -and $null -eq $script:installedDescriptions) {
        $script:installedDescriptions = Get-InstalledDescriptions
    }
    if (!$rows.Count -and $installedDescriptions.ContainsKey($title)) {
        $entry = $installedDescriptions[$title]
        $rows = @(
            if ($entry.shortDescription) { [pscustomobject]@{ label = '简介'; source = $entry.shortDescription } }
            if ($entry.longDescription) { [pscustomobject]@{ label = '介绍'; source = $entry.longDescription } }
            foreach ($prompt in $entry.defaultPrompt) {
                [pscustomobject]@{ label = '示例'; source = $prompt }
            }
            if ($entry.capabilities) { [pscustomobject]@{ label = '功能'; source = ($entry.capabilities -join ', ') } }
            if ($entry.category) { [pscustomobject]@{ label = '类别'; source = $entry.category } }
        )
    }
    if ($rows.Count) {
        $orderedRows = @(foreach ($label in '简介','介绍','示例','应用','技能','功能','类别') {
            $rows | Where-Object label -eq $label
        })
        [pscustomobject]@{ title = $title; rows = $orderedRows }
    }
}
function Get-PluginPage($window, $view) {
    if (!$view) { return }
    if (!$view.IsCatalog) { Get-Details $window $view; return }
    $rows = @(foreach ($row in $view.ReadCatalog()) {
        [pscustomobject]@{ label = $row.Title; source = $row.Description }
    })
    if ($rows.Count) { [pscustomobject]@{ title = $view.Title; rows = $rows } }
}
if ($Inspect) {
    $active = Get-ActiveCodex
    if ($active) { Get-PluginPage $active ([PluginView]::Find($active)) | ConvertTo-Json -Depth 5 }
    return
}

$monitorProcess = $null
$suspend = $null
if ($MonitorPid) {
    try {
        $monitorProcess = [Diagnostics.Process]::GetProcessById($MonitorPid)
        $suspend = [Threading.EventWaitHandle]::OpenExisting('Local\CodexPluginChineseSuspend')
    } catch { return }
}
$mutex = New-Object Threading.Mutex($false, 'Local\CodexDesktopPluginChinesePreview')
try { $ownsPanel = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsPanel = $true }
if (!$ownsPanel) { $mutex.Dispose(); return }
$script:results = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
$script:resultOrder = [Collections.Generic.Queue[string]]::new()
$script:lastPluginView = [Diagnostics.Stopwatch]::StartNew()
$script:lastTranslation = [Diagnostics.Stopwatch]::new()
$script:lastScan = [Diagnostics.Stopwatch]::new()
$script:closingForIdle = $false
$lineBreak = [Environment]::NewLine

function Stop-Translator {
    $script:pending = $null
    if (!$script:worker) { return }
    try {
        if ($script:writer) {
            try { $script:writer.Dispose() } catch [IO.IOException] { }
        }
        if (!$script:worker.WaitForExit(200)) {
            try { $script:worker.Kill() } catch [InvalidOperationException] { }
            [void]$script:worker.WaitForExit(900)
        }
    } finally {
        $script:worker.Dispose()
        $script:worker = $null
        $script:writer = $null
    }
}
function Start-Translator {
    Stop-Translator
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = Join-Path $PSScriptRoot 'runtime\python\python.exe'
    $start.Arguments = '-I -B "' + (Join-Path $PSScriptRoot 'translate.py') + '"'
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $script:worker = [Diagnostics.Process]::Start($start)
    $script:writer = New-Object IO.StreamWriter($script:worker.StandardInput.BaseStream, (New-Object Text.UTF8Encoding($false)))
    $script:writer.AutoFlush = $true
}

[xml]$markup = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Title="Codex 插件中文"
    Width="365" Height="444" WindowStyle="ToolWindow" ResizeMode="CanResizeWithGrip"
    ShowInTaskbar="False" ShowActivated="False" Topmost="True" Background="#FFFFFF">
  <DockPanel Margin="14">
    <TextBlock Name="PluginTitle" DockPanel.Dock="Top" Margin="3,1,3,10"
        FontSize="17" FontWeight="SemiBold" Foreground="#202124"/>
    <TextBox Name="Translation" FontFamily="Microsoft YaHei UI" FontSize="14"
        Foreground="#25262B" Background="White" BorderThickness="0" Padding="3"
        VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" IsReadOnly="True"
        IsUndoEnabled="False" SpellCheck.IsEnabled="False"/>
  </DockPanel>
</Window>
"@
$panel = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $markup))
$header = $panel.FindName('PluginTitle')
$content = $panel.FindName('Translation')
$panel.Add_SourceInitialized({
    $script:panelHandle = (New-Object Windows.Interop.WindowInteropHelper($panel)).Handle
})
$panel.Add_Closed({
    $script:userDismissed = !$script:closingForIdle
    $panel.Dispatcher.BeginInvokeShutdown('Normal')
})

function Show-PluginPanel($active) {
    $handle = [IntPtr]$active.Current.NativeWindowHandle
    $rect = $active.Current.BoundingRectangle
    if ($panel.IsVisible -and $script:anchorHandle -eq $handle -and $script:anchorRect -eq $rect) { return }
    $script:anchorHandle = $handle
    $script:anchorRect = $rect
    $area = [Windows.Forms.Screen]::FromHandle($handle).WorkingArea
    $scale = [PluginWindow]::GetDpiForWindow($handle) / 96.0
    if ($scale -le 0) { $scale = 1.0 }
    $width = [int]($panel.Width * $scale)
    $height = [int]($panel.Height * $scale)
    $x = [int]($rect.Right + 8)
    if ($x + $width -gt $area.Right) { $x = [int]($rect.Right - $width - 20) }
    $x = [Math]::Max($area.Left, [Math]::Min($x, $area.Right - $width))
    $y = [Math]::Max($area.Top, [Math]::Min([int]($rect.Top + 130 * $scale), $area.Bottom - $height))
    if (!$panel.IsVisible) { $panel.Show() }
    [void][PluginWindow]::SetWindowPos($script:panelHandle, [IntPtr]::Zero, $x, $y, 0, 0, 0x15)
}

function Set-PageFailure($key, $message) {
    $script:failureKey = $key
    $script:failureMessage = $message
    $script:retryAt = [DateTime]::UtcNow.AddSeconds(10)
}

function Receive-Translation {
    $request = $script:pending
    if (!$request) { return }
    if (!$request.Task.IsCompleted -and $request.Clock.Elapsed.TotalSeconds -lt 30) { return }
    $script:pending = $null
    try {
        if (!$request.Task.IsCompleted) { throw '本次翻译超时。' }
        $raw = $request.Task.GetAwaiter().GetResult()
        if (!$raw) { throw '本地翻译进程已停止。' }
        $result = $raw | ConvertFrom-Json
        if ($result.error) { throw $result.error }
        if (@($result.rows).Count -ne $request.Count) { throw '返回的译文条数不完整。' }
        $partial = $false
        $lines = foreach ($row in $result.rows) {
            if ($row.error) {
                $partial = $true
                $row.label + '　' + $row.zh + '（暂未译出）'
            } else {
                $row.label + '　' + $row.zh
            }
        }
        $message = $lines -join ($lineBreak + $lineBreak)
        if ($partial) { Set-PageFailure $request.Key $message; return }
        if ($script:results.Count -ge 100) {
            [void]$script:results.Remove($script:resultOrder.Dequeue())
        }
        $script:results[$request.Key] = $message
        $script:resultOrder.Enqueue($request.Key)
        if ($script:failureKey -ceq $request.Key) { $script:failureKey = $null }
    } catch {
        Set-PageFailure $request.Key ('本地翻译稍后会重试。' + $lineBreak + $_.Exception.Message)
        Stop-Translator
    } finally {
        $script:lastTranslation.Restart()
    }
}

function Update-Translation($page) {
    $json = ConvertTo-Json -InputObject @($page.rows) -Depth 4 -Compress
    $key = $page.title + $lineBreak + $json
    $header.Text = $page.title
    if ($script:visibleKey -cne $key) {
        $script:visibleKey = $key
        $content.ScrollToHome()
    }
    if ($script:results.ContainsKey($key)) {
        $message = $script:results[$key]
    } elseif ($script:failureKey -ceq $key -and [DateTime]::UtcNow -lt $script:retryAt) {
        $message = $script:failureMessage
    } else {
        $message = '正在翻译…'
        if ($script:failureKey -ceq $key) { $message = $script:failureMessage }
        if (!$script:pending) {
            try {
                if (!$script:worker -or $script:worker.HasExited) { Start-Translator }
                $script:writer.WriteLine($json)
                $script:pending = [pscustomobject]@{
                    Key = $key
                    Count = @($page.rows).Count
                    Task = $script:worker.StandardOutput.ReadLineAsync()
                    Clock = [Diagnostics.Stopwatch]::StartNew()
                }
            } catch {
                Stop-Translator
                $message = '本地翻译稍后会重试。' + $lineBreak + $_.Exception.Message
                Set-PageFailure $key $message
            }
        }
    }
    if ($content.Text -cne $message) { $content.Text = $message }
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(750)
$timer.Add_Tick({
    try {
        if ($monitorProcess -and ($monitorProcess.HasExited -or $suspend.WaitOne(0))) {
            $script:closingForIdle = $true
            $panel.Close()
            return
        }

        $active = $null
        $view = $null
        try {
            $active = Get-ActiveCodex
            if ($active) { $view = [PluginView]::Find($active) }
        } catch [Windows.Automation.ElementNotAvailableException] {
            $script:lastCodex = $null
        } catch [Runtime.InteropServices.COMException] {
            $script:lastCodex = $null
        }
        if (!$view) {
            if ($panel.IsVisible) { $panel.Hide() }
            $script:visibleKey = $null
            $script:snapshot = $null
            if ($script:lastPluginView.Elapsed.TotalSeconds -ge 8) {
                $script:closingForIdle = $true
                $panel.Close()
            }
            return
        }

        $script:lastPluginView.Restart()
        Receive-Translation
        if ($script:worker -and !$script:pending -and $script:lastTranslation.Elapsed.TotalSeconds -ge 10) {
            Stop-Translator
        }
        $stamp = [string]$active.Current.NativeWindowHandle + $lineBreak + $view.SnapshotKey()
        if (!$script:snapshot -or $stamp -cne $script:stamp -or $script:lastScan.ElapsedMilliseconds -ge 2200) {
            $script:snapshot = Get-PluginPage $active $view
            $script:stamp = $stamp
            $script:lastScan.Restart()
        }
        $page = $script:snapshot
        if (!$page) {
            if ($panel.IsVisible) { $panel.Hide() }
            $script:visibleKey = $null
            return
        }
        Update-Translation $page
        Show-PluginPanel $active
    } catch [Windows.Automation.ElementNotAvailableException] {
        $script:snapshot = $null
        if ($panel.IsVisible) { $panel.Hide() }
    } catch [Runtime.InteropServices.COMException] {
        $script:snapshot = $null
        if ($panel.IsVisible) { $panel.Hide() }
    } catch {
        # A UI failure must not discard an outstanding read from the worker pipe.
        $script:visibleKey = $null
        $content.Text = '插件翻译遇到问题。' + $lineBreak + $_.Exception.Message
    }
})

try {
    $timer.Start()
    [Windows.Threading.Dispatcher]::Run()
} finally {
    $timer.Stop()
    Stop-Translator
    if ($suspend) { $suspend.Dispose() }
    if ($monitorProcess) { $monitorProcess.Dispose() }
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
if ($script:userDismissed) { exit 23 }

