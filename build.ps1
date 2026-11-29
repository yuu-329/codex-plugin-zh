[CmdletBinding()]
param([string]$CC = 'gcc.exe')
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'src'
$app = Join-Path $PSScriptRoot 'app'
$fx = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$refs = 'UIAutomationClient.dll', 'UIAutomationTypes.dll', 'WindowsBase.dll' |
    ForEach-Object { '/reference:' + (Join-Path $fx ('WPF\' + $_)) }
$sources = 'Start.cs', 'PluginView.cs', 'DesktopLifetime.cs' | ForEach-Object { Join-Path $src $_ }
& (Join-Path $fx 'csc.exe') /nologo /target:winexe /platform:x64 /optimize+ /debug- /codepage:65001 /reference:System.Windows.Forms.dll /reference:System.Drawing.dll @refs ('/out:' + (Join-Path $app 'Start.exe')) @sources
if ($LASTEXITCODE) { throw 'C# build failed.' }
& $CC -std=c11 -mwindows -municode -Os -s -Wall -Wextra -Werror -o (Join-Path $app 'TrayWatcher.exe') (Join-Path $src 'TrayWatcher.c') -luser32
if ($LASTEXITCODE) { throw 'MinGW-w64 build failed.' }
