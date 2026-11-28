param([string]$FlutterSdk)

$ErrorActionPreference = 'Stop'
$project = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
$toolsDir = Join-Path $project '.tools'
if ($FlutterSdk) {
    $dart = Join-Path $FlutterSdk 'bin\dart.bat'
} else {
    $dart = Join-Path $toolsDir 'flutter\bin\dart.bat'
    if (-not (Test-Path -LiteralPath $dart -PathType Leaf)) {
        $dart = (Get-Command dart.bat,dart -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
}

$env:PUB_CACHE = Join-Path $project '.dart_tool\pub-cache'
$buildRoot = Join-Path $project 'build'
[void](New-Item -ItemType Directory -Force -Path $buildRoot)
$outExe = Join-Path $buildRoot 'TGPicToQQ.exe'
$entry = Join-Path $project 'apps\cli\bin\tgpictoqq.dart'

& $dart compile exe $entry -o $outExe
if ($LASTEXITCODE -ne 0) { throw 'CLI compilation failed.' }
Write-Output $outExe
