param(
    [string]$FlutterSdk,
    [switch]$NoPub
)

$ErrorActionPreference = 'Stop'
$project = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
$toolsDir = Join-Path $project '.tools'
if ($FlutterSdk) {
    $flutter = Join-Path $FlutterSdk 'bin\flutter.bat'
    $dart = Join-Path $FlutterSdk 'bin\dart.bat'
} else {
    $flutter = Join-Path $toolsDir 'flutter\bin\flutter.bat'
    $dart = Join-Path $toolsDir 'flutter\bin\dart.bat'
    if (-not (Test-Path -LiteralPath $flutter -PathType Leaf)) {
        $flutter = (Get-Command flutter.bat -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
    if (-not (Test-Path -LiteralPath $dart -PathType Leaf)) {
        $dart = (Get-Command dart.bat,dart -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
}

$env:PUB_CACHE = Join-Path $project '.dart_tool\pub-cache'
$desktop = Join-Path $project 'apps\desktop'

if (-not $NoPub) {
    Push-Location -LiteralPath $desktop
    try {
        & $flutter --no-version-check pub get --enforce-lockfile
        if ($LASTEXITCODE -ne 0) { throw 'Workspace dependency resolution failed.' }
    } finally {
        Pop-Location
    }
}

& (Join-Path $PSScriptRoot 'prepare-media.ps1') -Fetch

Push-Location -LiteralPath $project
try {
    & $dart analyze packages/core packages/exporter apps/cli
    if ($LASTEXITCODE -ne 0) { throw 'Dart static analysis failed.' }
} finally {
    Pop-Location
}

foreach ($pkg in 'packages\core','packages\exporter','apps\cli') {
    Push-Location -LiteralPath (Join-Path $project $pkg)
    try {
        & $dart test --reporter expanded
        if ($LASTEXITCODE -ne 0) { throw "Dart tests failed in $pkg." }
    } finally {
        Pop-Location
    }
}

Push-Location -LiteralPath $desktop
try {
    & $flutter --no-version-check analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Flutter static analysis failed.' }
    & $flutter --no-version-check test --no-pub --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw 'Flutter tests failed.' }
} finally {
    Pop-Location
}
