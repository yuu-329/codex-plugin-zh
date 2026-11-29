[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Destination,
    [Parameter(Mandatory)][string]$DownloadDirectory
)
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath $Destination) { throw 'The staging directory must be new.' }
[void][IO.Directory]::CreateDirectory($Destination)
[void][IO.Directory]::CreateDirectory($DownloadDirectory)
Add-Type -AssemblyName System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$dependencies = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'dependencies.json') | ConvertFrom-Json
foreach ($dep in $dependencies) {
    $file = Join-Path $DownloadDirectory $dep.file
    if (!(Test-Path -LiteralPath $file) -or (Get-FileHash -LiteralPath $file).Hash -ne $dep.sha256) {
        Write-Host ('Downloading ' + $dep.file)
        $part = $file + '.' + [Guid]::NewGuid().ToString('N') + '.part'
        $client = New-Object Net.WebClient
        try {
            $client.DownloadFile($dep.url, $part)
            if ((Get-FileHash -LiteralPath $part).Hash -ne $dep.sha256) { throw ('SHA-256 mismatch for ' + $dep.file) }
            [IO.File]::Copy($part, $file, $true)
        } finally {
            $client.Dispose()
            if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
        }
    }
    $target = Join-Path (Join-Path $Destination 'runtime') $dep.directory
    [void][IO.Directory]::CreateDirectory($target)
    [IO.Compression.ZipFile]::ExtractToDirectory($file, $target)
}
foreach ($name in 'Start.exe', 'TrayWatcher.exe', 'PluginChinese.ps1', 'translate.py') {
    $source = Join-Path (Join-Path $PSScriptRoot 'app') $name
    [IO.File]::WriteAllBytes((Join-Path $Destination $name), [IO.File]::ReadAllBytes($source))
}
$python = Join-Path $Destination 'runtime\python\python.exe'
$probe = "import runpy,sys; m=runpy.run_path(sys.argv[1]); m['load_model']()"
& $python -I -B -c $probe (Join-Path $Destination 'translate.py')
if ($LASTEXITCODE -ne 0) { throw 'The downloaded translation runtime could not load the model.' }
[IO.File]::WriteAllText((Join-Path $Destination '.codex-plugin-zh'), 'codex-plugin-zh/v1')
