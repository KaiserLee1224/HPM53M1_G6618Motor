param(
    [switch]$SkipBuild,
    [uint32]$FirmwareVersion,
    [string]$OutputDirectory,
    [string]$FirmwareDirectory
)
$ErrorActionPreference = 'Stop'
$gui = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$repo = (Resolve-Path (Join-Path $gui '..')).Path
$app = Join-Path $gui 'app'
$release = Join-Path $app 'build\windows\x64\runner\Release'
$dist = if ($OutputDirectory) { $OutputDirectory } else { Join-Path $gui 'dist' }
$export = if ($FirmwareDirectory) {
    (Resolve-Path -LiteralPath $FirmwareDirectory).Path
} else {
    Join-Path $repo 'build\output'
}
$ota = Join-Path $export 'g6618_firmware.ota'
$checkArgs = @($export)
if ($PSBoundParameters.ContainsKey('FirmwareVersion')) { $checkArgs += @('--version', $FirmwareVersion) }
$result = & python -B (Join-Path $repo 'scripts\verify_host_firmware.py') @checkArgs
if ($LASTEXITCODE -ne 0) { throw 'Firmware verification failed; regenerate artifacts and OTA together.' }
$verified = $result | ConvertFrom-Json

if (-not $SkipBuild) {
    Push-Location $app
    try {
        & flutter build windows --release
        if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
    } finally {
        Pop-Location
    }
}

if (-not (Test-Path (Join-Path $release 'g6618_gui.exe'))) {
    throw "Release build not found: $release"
}
foreach ($required in 'gui_frb.dll','flutter_windows.dll','data\app.so') {
    if (-not (Test-Path -LiteralPath (Join-Path $release $required) -PathType Leaf)) {
        throw "Incomplete release: $required"
    }
}

$pubspec = Get-Content (Join-Path $app 'pubspec.yaml') -Raw
$version = '1.0.0'
if ($pubspec -match '(?m)^version:\s*([^+\s]+)') { $version = $Matches[1] }
$packageName = "Alice_Dynamic_v${version}_fw$($verified.version)"
$zip = Join-Path $dist "$packageName.zip"
$out = Join-Path $dist $packageName
if ((Test-Path $out) -or (Test-Path $zip)) {
    throw "Package exists. Use -OutputDirectory to select a fresh destination: $out"
}
New-Item -ItemType Directory -Path $out | Out-Null

# Flutter Windows release bundle: exe, DLLs and data/.
Copy-Item (Join-Path $release '*') $out -Recurse -Force

# Bundle the MSVC runtime DLLs required by the Flutter/CMake executable.
$runtimeNames = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
foreach ($name in $runtimeNames) {
    $source = Join-Path $env:SystemRoot "System32\$name"
    if (Test-Path $source) {
        Copy-Item $source (Join-Path $out $name) -Force
    } else {
        Write-Warning "MSVC runtime not found: $source"
    }
}

# Ship the editable unified configuration and the matching OTA image.
$configOut = Join-Path $out 'config'
New-Item -ItemType Directory -Path $configOut | Out-Null
Copy-Item (Join-Path $repo 'config\G6618_cfg.yaml') $configOut -Force
$firmwareOut = Join-Path $out 'firmware'
New-Item -ItemType Directory -Path $firmwareOut | Out-Null
Copy-Item -LiteralPath $ota -Destination $firmwareOut
$bundled = Join-Path $firmwareOut 'g6618_firmware.ota'
if ((Get-FileHash -LiteralPath $bundled -Algorithm SHA256).Hash -ne $verified.sha256) {
    throw 'Firmware changed while packaging'
}

$readme = @'
Alice Dynamic Host Portable
===================

Start
-----
Extract this folder anywhere writable and run g6618_gui.exe.
No installer, no administrator rights, no registry writes.

Connection
----------
USB is the default. Device is 34B7:6618, USB Bulk interface 0.
The application firmware and DFU bootloader use MS OS 2.0 / WCID; Windows 10
1709+ and Windows 11 bind WinUSB automatically, so no Zadig installation is
normally required. If an older firmware is flashed and Device Manager shows an
unknown device, use Zadig once to bind WinUSB, then reflash this package.
TCP is the second option, default 127.0.0.1:9000.

Unified configuration
---------------------
config/G6618_cfg.yaml contains motor / hardware / software domains.
Open "Parameters" and click "Import YAML"; review the diff and confirm.

Firmware
--------
firmware/g6618_firmware.ota is the matching single OTA image.
Stop FOC before flashing.

Portable layout
---------------
Keep g6618_gui.exe, the DLLs, data/, and config/ in their relative positions.
'@
Set-Content -Path (Join-Path $out 'README.txt') -Value $readme -Encoding UTF8
Set-Content -Path (Join-Path $out 'VERSION.txt') -Value "Alice Dynamic Host Portable v$version`r`nFirmware OTA: v$($verified.version) $([IO.Path]::GetFileName($ota))`r`nSHA256: $($verified.sha256)" -Encoding UTF8

Compress-Archive -Path (Join-Path $out '*') -DestinationPath $zip -CompressionLevel Optimal
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash
Set-Content -Path (Join-Path $dist "$packageName.zip.sha256") -Value "$hash  $packageName.zip" -Encoding ASCII
Write-Host "Portable package: $zip"
Write-Host "SHA256: $hash"
