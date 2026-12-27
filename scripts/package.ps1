# Package Zk3619/cargo locally (Windows PowerShell 5.1+ / 7+)
#
#   powershell -File scripts\package.ps1
#   powershell -File scripts\package.ps1 -Version 0.102.0-1
#   powershell -File scripts\package.ps1 -Target x86_64-pc-windows-msvc
#
# Output: dist\cargo-<version>-<target>.zip and dist\SHA256SUMS (ASCII only).
[CmdletBinding()]
param(
    [string]$Version = $(if ($env:CARGO_FORK_VERSION) { $env:CARGO_FORK_VERSION } else { '' }),
    [string]$Target = $(if ($env:CARGO_FORK_TARGET) { $env:CARGO_FORK_TARGET } else { '' }),
    [string]$Out = $(if ($env:CARGO_FORK_DIST) { $env:CARGO_FORK_DIST } else { 'dist' })
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
Set-Location $here

$cargo = if ($env:CARGO) { $env:CARGO } else { 'cargo' }
if (-not $Version) {
    $line = Select-String -Path (Join-Path $here 'Cargo.toml') -Pattern '^version = "' | Select-Object -First 1
    if (-not $line) { throw 'Cannot read version from Cargo.toml' }
    $Version = $line.Line -replace '^version = "', '' -replace '"$', ''
}
$Version = $Version -replace '^v', ''
if (-not $Target) {
    $Target = (rustc -vV | Select-String '^host: ').ToString().Split(' ')[1]
}
if ($Target -match 'windows') {
    $exe = '.exe'
} else {
    $exe = ''
}

$outDir = Join-Path $here $Out
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$stage = Join-Path ([IO.Path]::GetTempPath()) ('cargo-package-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    Write-Host "Building cargo $Version ($Target)..."
    & $cargo build --locked --release --bin cargo --target $Target
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed ($LASTEXITCODE)" }
    $targetDir = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $here 'target' }
    $built = Join-Path $targetDir ($Target + "\release\cargo" + $exe)
    Copy-Item -LiteralPath $built -Destination (Join-Path $stage ("cargo" + $exe))

    $name = "cargo-$Version-$Target"
    $asset = "$name.zip"
    $archive = Join-Path $outDir $asset
    Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $archive)
    $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLower()
    # Same line format the installers parse: "<64 hex>  <asset>"
    $sums = Join-Path $outDir 'SHA256SUMS'
    $lines = @()
    if (Test-Path -LiteralPath $sums) {
        $lines = @(Get-Content -LiteralPath $sums | Where-Object { $_ -notmatch ("\s\*?" + [regex]::Escape($asset) + '$') })
    }
    $lines += "$hash  $asset"
    Set-Content -LiteralPath $sums -Value $lines -Encoding ASCII
    $size = (Get-Item -LiteralPath $archive).Length
    Write-Host ("Wrote {0}\{1} ({2:N1} MB)" -f $Out, $asset, ($size / 1MB))
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
