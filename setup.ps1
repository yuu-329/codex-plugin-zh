[CmdletBinding()]
param([ValidateSet('Install','Uninstall')][string]$Action = 'Install', [string]$DownloadDirectory)
$ErrorActionPreference = 'Stop'
$root = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs\CodexPluginZh'
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$taskName = 'Codex Plugin Zh - ' + $sid
$marker = '.codex-plugin-zh'
$signature = 'codex-plugin-zh/v1'
$nonce = [Guid]::NewGuid().ToString('N')
$files = 'Start.exe','TrayWatcher.exe','PluginChinese.ps1','translate.py'

function Remove-ChildDirectory($path, $parent, $expectedName) {
    if (!(Test-Path -LiteralPath $path)) { return }
    $dir = Get-Item -LiteralPath $path -Force
    if (!$dir.PSIsContainer -or $dir.Parent.FullName -ne [IO.Path]::GetFullPath($parent).TrimEnd('\') -or
        $dir.Name -ne $expectedName -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected removal path.'
    }
    if (Get-ChildItem -LiteralPath $dir.FullName -Recurse -Force -Attributes ReparsePoint | Select-Object -First 1) {
        throw 'The install directory contains a filesystem link.'
    }
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}

function Installed-Versions {
    if (!(Test-Path -LiteralPath $root -PathType Container)) { return }
    Get-ChildItem -LiteralPath $root -Directory | Where-Object {
        $tag = Join-Path $_.FullName $marker
        $_.Name -match '^v1-[0-9a-f]{20}$' -and
            !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            [IO.File]::Exists($tag) -and [IO.File]::ReadAllText($tag) -eq $signature
    }
}

function Stop-Copy($dir) {
    foreach ($name in 'TrayWatcher','Start') {
        $exe = Join-Path $dir ($name+'.exe')
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object Path -eq $exe)) {
            if (!$proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(3500) }
        }
    }
    $scriptArgument = '-File "' + (Join-Path $dir 'PluginChinese.ps1') + '"'
    $panels = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object {
        $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId -and
        $_.CommandLine -and $_.CommandLine.IndexOf($scriptArgument,[StringComparison]::OrdinalIgnoreCase) -ge 0
    }
    $worker = Join-Path $dir 'runtime\python\python.exe'
    $children = @($panels | ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue }) +
        @(Get-Process -Name python -ErrorAction SilentlyContinue | Where-Object Path -eq $worker)
    foreach ($child in $children) {
        if (!$child.HasExited -and !$child.WaitForExit(4000)) { $child.Kill(); [void]$child.WaitForExit(3500) }
    }
}

function Register-Watcher($directory) {
    $definition = $scheduler.NewTask(0)
    $definition.RegistrationInfo.Description = 'Start the local plugin translator when the Codex desktop app activates.'
    $definition.Principal.UserId = $sid
    $definition.Principal.LogonType = 3
    $definition.Principal.RunLevel = 0
    $definition.Settings.MultipleInstances = 0
    $definition.Settings.DisallowStartIfOnBatteries = $false
    $definition.Settings.StopIfGoingOnBatteries = $false
    $definition.Settings.ExecutionTimeLimit = 'PT0S'
    $trigger = $definition.Triggers.Create(0)
    $trigger.Subscription = @'
<QueryList>
 <Query Id="0" Path="Microsoft-Windows-TWinUI/Operational"><Select Path="Microsoft-Windows-TWinUI/Operational">*[System[EventID=1621]] and *[EventData[Data[@Name='ApplicationId']='OpenAI.Codex_2p2nqsd0c76g0!App' and Data[@Name='Result']='0']]</Select></Query>
 <Query Id="1" Path="Microsoft-Windows-AppModel-Runtime/Admin"><Select Path="Microsoft-Windows-AppModel-Runtime/Admin">*[System[EventID=201]] and *[EventData[Data[@Name='ApplicationName']='OpenAI.Codex_2p2nqsd0c76g0!App' and Data[@Name='ImageName']='ChatGPT.exe']]</Select></Query>
</QueryList>
'@
    $command = $definition.Actions.Create(0)
    $command.Path = Join-Path $directory 'TrayWatcher.exe'
    $command.Arguments = '--activation'
    $command.WorkingDirectory = $directory
    [void]$folder.RegisterTaskDefinition($taskName, $definition, 6, $sid, $null, 3)
}

$gate = New-Object Threading.Mutex($false, ('Local\CodexPluginZhSetup-'+$sid))
try { $locked = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
if (!$locked) { $gate.Dispose(); throw 'Another installation or removal is already running.' }
try {
    $scheduler = New-Object -ComObject Schedule.Service
    $scheduler.Connect()
    $folder = $scheduler.GetFolder('\')
    $old = @($folder.GetTasks(1) | Where-Object Name -eq $taskName) | Select-Object -First 1
    $versions = @(Installed-Versions)
    if ($old) {
        $known = @($versions | ForEach-Object { Join-Path $_.FullName 'TrayWatcher.exe' })
        if ($old.Definition.Actions.Count -ne 1 -or $old.Definition.Actions.Item(1).Path -notin $known) {
            throw 'A different task already uses this name.'
        }
    }
    if ($Action -eq 'Uninstall') {
        if ($old) { $folder.DeleteTask($taskName,0) }
        foreach ($version in $versions) {
            Stop-Copy $version.FullName
            Remove-ChildDirectory $version.FullName $root $version.Name
        }
        if ([IO.File]::Exists((Join-Path $root $marker)) -and [IO.File]::ReadAllText((Join-Path $root $marker)) -eq $signature) {
            foreach ($name in 'Uninstall.cmd','setup.ps1',$marker) { [IO.File]::Delete((Join-Path $root $name)) }
            if (!(Get-ChildItem -LiteralPath $root -Force | Select-Object -First 1)) { [IO.Directory]::Delete($root) }
        }
        Write-Host 'Codex plugin translator removed.'
        return
    }
    if (![Environment]::Is64BitOperatingSystem) { throw 'Windows x64 is required.' }
    if (Test-Path -LiteralPath $root) {
        $tag = Join-Path $root $marker
        if ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected linked install root.' }
        if (![IO.File]::Exists($tag) -or [IO.File]::ReadAllText($tag) -ne $signature) { throw 'The install directory belongs to another application.' }
    } else {
        [void][IO.Directory]::CreateDirectory($root)
        [IO.File]::WriteAllText((Join-Path $root $marker), $signature)
    }
    $hashes = @((Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'dependencies.json')).Hash)
    $hashes += $files | ForEach-Object { (Get-FileHash -LiteralPath (Join-Path (Join-Path $PSScriptRoot 'app') $_)).Hash }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $id = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes(($hashes -join '|')))).Replace('-','').Substring(0,20).ToLowerInvariant() }
    finally { $sha.Dispose() }
    $versionName = 'v1-'+$id
    $destination = Join-Path $root $versionName
    if ($destination -notin @($versions | ForEach-Object FullName)) {
        $scratch = Join-Path $root ('stage-'+$nonce)
        $temporaryDownloads = !$DownloadDirectory
        if ($temporaryDownloads) { $DownloadDirectory = Join-Path ([IO.Path]::GetTempPath()) ('codex-plugin-zh-'+$nonce) }
        try {
            & (Join-Path $PSScriptRoot 'prepare.ps1') -Destination $scratch -DownloadDirectory $DownloadDirectory
            [IO.Directory]::Move($scratch, $destination)
        } finally {
            Remove-ChildDirectory $scratch $root ('stage-'+$nonce)
            if ($temporaryDownloads) { Remove-ChildDirectory $DownloadDirectory ([IO.Path]::GetTempPath()) ('codex-plugin-zh-'+$nonce) }
        }
    }
    foreach ($name in 'setup.ps1','Uninstall.cmd') {
        [IO.File]::WriteAllBytes((Join-Path $root $name), [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $name)))
    }
    Register-Watcher $destination
    foreach ($version in $versions | Where-Object FullName -ne $destination) {
        Stop-Copy $version.FullName
        Remove-ChildDirectory $version.FullName $root $version.Name
    }
    Start-Process -FilePath (Join-Path $destination 'TrayWatcher.exe') -WindowStyle Hidden
    Write-Host 'Installed. Open the Codex plugin directory or a plugin details page.'
} finally {
    $gate.ReleaseMutex()
    $gate.Dispose()
}
