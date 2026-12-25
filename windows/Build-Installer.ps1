[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Compiler,
    [Parameter(Mandatory)][string]$SensorArchive,
    [string]$OutputDirectory
)

$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $PSScriptRoot 'installer'
$compilerPath = (Resolve-Path -LiteralPath $Compiler).ProviderPath
$archivePath = (Resolve-Path -LiteralPath $SensorArchive).ProviderPath
$expected = '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001'
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archivePath).Hash -ne $expected) {
    throw 'Expected the official LibreHardwareMonitor 0.9.6 Windows archive.'
}

$stage = Join-Path $repository ('.build\windows-installer-' + [guid]::NewGuid().ToString('N'))
$output = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) } else { Join-Path $repository 'dist' }
$sensor = Join-Path $stage 'sensor'
$program = Join-Path $stage 'windows'
$assets = Join-Path $stage 'Assets'
New-Item -ItemType Directory -Path $stage, $output, $sensor, $program, $assets -Force | Out-Null

& tar.exe -xf $archivePath -C $sensor
if ($LASTEXITCODE -ne 0) { throw 'LibreHardwareMonitor archive extraction failed.' }
Copy-Item -LiteralPath (Join-Path $installer 'LibreHardwareMonitor.config') -Destination $sensor
Copy-Item -LiteralPath (Join-Path $installer 'NOTICE.txt') -Destination $stage
Get-ChildItem -LiteralPath $PSScriptRoot -File | Where-Object Extension -In @('.ps1', '.cs') |
    Where-Object Name -ne 'Build-Installer.ps1' | Copy-Item -Destination $program
Copy-Item -LiteralPath (Join-Path $installer 'SensorTask.ps1') -Destination $program
$brand = Join-Path $repository 'Assets\NoriIcon.png'
Copy-Item -LiteralPath $brand -Destination $assets

Add-Type -AssemblyName System.Drawing
$iconPath = Join-Path $stage 'Nori.ico'
$sizes = @(16, 24, 32, 48, 64, 128, 256)
$image = [Drawing.Image]::FromFile($brand)
$frames = try {
    foreach ($size in $sizes) {
        $bitmap = [Drawing.Bitmap]::new($image, $size, $size)
        $data = [IO.MemoryStream]::new()
        try {
            $bitmap.Save($data, [Drawing.Imaging.ImageFormat]::Png)
            ,$data.ToArray()
        } finally {
            $data.Dispose()
            $bitmap.Dispose()
        }
    }
} finally { $image.Dispose() }

$writer = [IO.BinaryWriter]::new([IO.File]::Create($iconPath))
try {
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$sizes.Count)
    $position = 6 + 16 * $sizes.Count
    for ($index = 0; $index -lt $sizes.Count; $index++) {
        $dimension = [byte]($sizes[$index] % 256)
        $writer.Write($dimension)
        $writer.Write($dimension)
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$frames[$index].Length)
        $writer.Write([uint32]$position)
        $position += $frames[$index].Length
    }
    foreach ($frame in $frames) { $writer.Write([byte[]]$frame) }
} finally { $writer.Dispose() }
Copy-Item -LiteralPath $iconPath -Destination $assets

$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:winexe /platform:x64 "/win32icon:$iconPath" "/out:$stage\Nori.exe" (Join-Path $installer 'Launcher.cs')
if ($LASTEXITCODE -ne 0) { throw 'Nori launcher compilation failed.' }
& $compilerPath "/O$output" "/DStagingDir=$stage" (Join-Path $installer 'Nori.iss')
if ($LASTEXITCODE -ne 0) { throw 'Nori setup compilation failed.' }
Get-Item -LiteralPath (Join-Path $output 'Nori-0.10.0-windows-x64-setup.exe')
