param([switch]$Fetch)
$ErrorActionPreference = 'Stop'
$project = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
$toolsDir = Join-Path $project '.tools'
$release = 'ffmpeg-9.1-essentials_build'
$archive = Join-Path $toolsDir "$release.7z"
$runtime = Join-Path $toolsDir $release
$exe = Join-Path $runtime 'bin\ffmpeg.exe'
if ((Test-Path -LiteralPath $exe) -and (Test-Path -LiteralPath (Join-Path $runtime 'LICENSE'))) { return }
[void](New-Item -ItemType Directory -Force -Path $toolsDir)
if (-not (Test-Path -LiteralPath $archive)) {
    if (-not $Fetch) { throw 'Run tool\prepare-media.ps1 -Fetch once to cache the media runtime.' }
    & curl.exe -fsSL --retry 2 "https://www.gyan.dev/ffmpeg/builds/packages/$release.7z" -o $archive
    if ($LASTEXITCODE -ne 0) { throw 'Media runtime download failed.' }
}
$expected = '835b9a733445ba7a56a37a26cf7bde84e2f3ce7da2a8ec984276bb2abb1b922c'
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expected) { throw 'FFmpeg archive SHA-256 mismatch.' }
& tar.exe -xf $archive -C $toolsDir "$release/bin/ffmpeg.exe" "$release/LICENSE" "$release/README.txt"
if ($LASTEXITCODE -ne 0) { throw 'Could not extract the FFmpeg runtime.' }
