param(
    [string]$FlutterSdk,
    [string]$LlvmMingw,
    [switch]$Zip
)

$ErrorActionPreference = 'Stop'
$project = (Get-Item -LiteralPath $PSScriptRoot).Parent.FullName
$desktop = Join-Path $project 'apps\desktop'
$toolsDir = Join-Path $project '.tools'
& (Join-Path $PSScriptRoot 'prepare-media.ps1') -Fetch
$media = Join-Path $toolsDir 'ffmpeg-9.1-essentials_build'
if ($FlutterSdk) {
    $flutter = Join-Path $FlutterSdk 'bin\flutter.bat'
} else {
    $flutter = Join-Path $toolsDir 'flutter\bin\flutter.bat'
    if (-not (Test-Path -LiteralPath $flutter -PathType Leaf)) {
        $flutter = (Get-Command flutter.bat -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    }
}
if (-not $LlvmMingw) {
    $chain = Get-ChildItem -Directory -LiteralPath $toolsDir -Filter 'llvm-mingw*' -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\x86_64-w64-mingw32-clang++.exe') } |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($chain) {
        $LlvmMingw = $chain.FullName
    } else {
        $package = 'llvm-mingw-20261117-ucrt-x86_64'
        $archive = Join-Path $toolsDir "$package.zip"
        $expected = '4d002e330a0f703625aa5ccbc37e96f8f824413e163bfc7336774aabd2c3a412'
        if (-not (Test-Path -LiteralPath $archive) -or (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expected) {
            & curl.exe -fsSL --retry 3 "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/$package.zip" -o $archive
            if ($LASTEXITCODE -ne 0) { throw 'LLVM-MinGW download failed.' }
        }
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $expected) { throw 'LLVM-MinGW SHA-256 mismatch.' }
        & tar.exe -xf $archive -C $toolsDir
        if ($LASTEXITCODE -ne 0) { throw 'Could not extract LLVM-MinGW.' }
        $LlvmMingw = Join-Path $toolsDir $package
    }
}
$compiler = Join-Path $LlvmMingw 'bin\x86_64-w64-mingw32-clang++.exe'
$windres = Join-Path $LlvmMingw 'bin\x86_64-w64-mingw32-windres.exe'
$env:PUB_CACHE = Join-Path $project '.dart_tool\pub-cache'
$scoopGit = Join-Path $env:USERPROFILE 'scoop\apps\git\current\cmd'
if (-not (Get-Command git -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $scoopGit)) {
    $env:Path = "$scoopGit;$env:Path"
}

Push-Location -LiteralPath $desktop
try {
    & $flutter --no-version-check pub get --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed.' }
    $assembleArgs = @('--no-version-check','assemble','--output=build','-dTargetPlatform=windows-x64',
        '-dBuildMode=release','-dTargetFile=lib/main.dart','-dTrackWidgetCreation=false',
        '-dTreeShakeIcons=true','-dDartObfuscation=false','release_bundle_windows-x64_assets')
    & $flutter @assembleArgs
    if ($LASTEXITCODE -ne 0) { throw 'Flutter release compilation failed.' }

    $windows = Join-Path $desktop 'windows'
    $runner = Join-Path $windows 'runner'
    $engine = Join-Path $windows 'flutter\ephemeral'
    $wrapper = Join-Path $engine 'cpp_client_wrapper'
    $stage = Join-Path $project '.dart_tool\windows-runner'
    $buildRoot = Join-Path $project 'build'
    $versionLine = Select-String -LiteralPath (Join-Path $desktop 'pubspec.yaml') -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+(\d+))?'
    $version = $versionLine.Matches[0].Groups[1].Value
    $parts = [Version]$version
    $buildNumber = [int]$versionLine.Matches[0].Groups[2].Value
    $outDir = Join-Path $buildRoot "desktop-$version"
    $data = Join-Path $outDir 'data'
    [void](New-Item -ItemType Directory -Force -Path $stage,$data)

    # Compile Flutter's generated desktop runner with application-local tools.
    $resource = Join-Path $stage 'flutter-runner.rc'
    [IO.File]::WriteAllLines($resource, @(
        "#define FLUTTER_VERSION_MAJOR $($parts.Major)", "#define FLUTTER_VERSION_MINOR $($parts.Minor)",
        "#define FLUTTER_VERSION_PATCH $($parts.Build)", "#define FLUTTER_VERSION_BUILD $buildNumber",
        ('#define FLUTTER_VERSION "' + $version + '"'), '#include "Runner.rc"', '1 24 "runner.exe.manifest"'
    ))
    $object = Join-Path $stage 'flutter-runner.o'
    & $windres -I $runner -i $resource -O coff -o $object
    if ($LASTEXITCODE -ne 0) { throw 'Flutter runner resources failed to compile.' }
    $sources = @('main.cpp','flutter_window.cpp','win32_window.cpp','utils.cpp') |
        ForEach-Object { Join-Path $runner $_ }
    $sources += @('core_implementations.cc','standard_codec.cc','flutter_engine.cc','flutter_view_controller.cc') |
        ForEach-Object { Join-Path $wrapper $_ }
    $sources += Join-Path $windows 'flutter\generated_plugin_registrant.cc'
    $exe = Join-Path $stage 'TGPicToQQ-GUI.exe'
    $flags = @('-std=c++17','-O2','-DNDEBUG','-DUNICODE','-D_UNICODE','-DNOMINMAX','-mwindows','-municode','-static')
    # The SDK wrapper uses std::back_inserter; libc++ declares it in <iterator>.
    $flags += @('-include','iterator','-I',$windows,'-I',$engine,'-I',(Join-Path $wrapper 'include'))
    & $compiler @flags @sources $object (Join-Path $engine 'flutter_windows.dll.lib') -lole32 -lshell32 -ldwmapi -ladvapi32 -luser32 -o $exe
    if ($LASTEXITCODE -ne 0) { throw 'Flutter runner linking failed.' }

    Copy-Item -LiteralPath (Join-Path $desktop 'build\flutter_assets') -Destination $data -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $desktop 'build\windows\app.so'),(Join-Path $engine 'icudtl.dat') -Destination $data -Force
    Copy-Item -LiteralPath (Join-Path $engine 'flutter_windows.dll') -Destination $outDir -Force
    Copy-Item -LiteralPath $exe -Destination $outDir -Force
    $mediaOut = New-Item -ItemType Directory -Force -Path (Join-Path $outDir 'media')
    Copy-Item -LiteralPath (Join-Path $media 'bin\ffmpeg.exe'),(Join-Path $media 'LICENSE'),(Join-Path $media 'README.txt') -Destination $mediaOut.FullName -Force
    Write-Output (Join-Path $outDir 'TGPicToQQ-GUI.exe')
    if ($Zip) {
        # Package only the release inputs, including on machines with other files in build/.
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $entries = [ordered]@{
            'TGPicToQQ-GUI.exe' = $exe
            'flutter_windows.dll' = (Join-Path $engine 'flutter_windows.dll')
            'data/app.so' = (Join-Path $desktop 'build\windows\app.so')
            'data/icudtl.dat' = (Join-Path $engine 'icudtl.dat')
            'media/ffmpeg.exe' = (Join-Path $media 'bin\ffmpeg.exe')
            'media/LICENSE' = (Join-Path $media 'LICENSE')
            'media/README.txt' = (Join-Path $media 'README.txt')
        }
        $assets = (Get-Item -LiteralPath (Join-Path $desktop 'build\flutter_assets')).FullName
        foreach ($file in Get-ChildItem -LiteralPath $assets -Recurse -File) {
            $relative = $file.FullName.Substring($assets.Length + 1).Replace('\','/')
            $entries["data/flutter_assets/$relative"] = $file.FullName
        }
        $archiveName = 'TGPicToQQ-Windows-x64.zip'
        $temporary = Join-Path $stage $archiveName
        $stream = [IO.File]::Create($temporary)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
            try {
                foreach ($name in $entries.Keys) {
                    [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $entries[$name], $name)
                }
            } finally { $archive.Dispose() }
        } finally { $stream.Dispose() }
        Copy-Item -LiteralPath $temporary -Destination $buildRoot -Force
        Write-Output (Join-Path $buildRoot $archiveName)
    }
} finally {
    Pop-Location
}
