# Zk3619/cargo installer (Windows PowerShell 5.1+ / PowerShell 7+)
#
#   powershell -File scripts\install.ps1                 # install latest release
#   powershell -File scripts\install.ps1 -Uninstall      # restore the rustup proxy
#   powershell -File scripts\install.ps1 -Local C:\path\cargo.exe
#   powershell -File scripts\install.ps1 -Version 0.102.0-1
#   powershell -File scripts\install.ps1 -Dir C:\Users\me\.cargo\bin -NoGuard
#
# Installs to %CARGO_HOME%\bin\cargo.exe (default %USERPROFILE%\.cargo\bin\cargo.exe).
# The cargo it replaces (usually the rustup proxy) is kept as cargo.rustup.exe.
# This file is ASCII only so it parses on every PowerShell version without a BOM.
[CmdletBinding()]
param(
    [string]$Version = $(if ($env:CARGO_FORK_VERSION) { $env:CARGO_FORK_VERSION } else { 'latest' }),
    [string]$Dir = $(if ($env:CARGO_FORK_INSTALL_DIR) { $env:CARGO_FORK_INSTALL_DIR } else { if ($env:CARGO_HOME) { Join-Path $env:CARGO_HOME 'bin' } else { Join-Path $HOME '.cargo\bin' } }),
    [string]$Local,
    [switch]$NoGuard,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$repo = if ($env:CARGO_FORK_REPO) { $env:CARGO_FORK_REPO } else { 'https://github.com/Zk3619/cargo' }
$target = Join-Path $Dir 'cargo.exe'
$backup = Join-Path $Dir 'cargo.rustup.exe'
# What the install changed in rustup's own settings, so -Uninstall can undo it:
# the auto-self-update value it replaced, and whether it added Cranelift.
$keep = Join-Path $Dir '.cargo-fork'
$rustupHome = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $HOME '.rustup' }
$rustupSettings = Join-Path $rustupHome 'settings.toml'

function Test-ForkCargo([string]$Path) {
    [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($Path)).Contains('Zk3619/cargo')
}

function Restore-Rustup {
    $rustup = Join-Path $Dir 'rustup.exe'
    if (-not (Test-Path -LiteralPath $rustup) -or -not (Test-ForkCargo $rustup)) { return }
    $real = @($backup, $target) | Where-Object { (Test-Path -LiteralPath $_) -and -not (Test-ForkCargo $_) } | Select-Object -First 1
    if ($real) {
        Copy-Item -LiteralPath $real -Destination "$rustup.staged"
        Move-Item -LiteralPath "$rustup.staged" -Destination $rustup -Force
        Write-Host "Restored $rustup (from $real)"
    } else {
        Write-Warning "$rustup is a copy of this fork and no original is left; reinstall rustup from https://rustup.rs."
    }
}

# Records what the install is about to change in rustup's settings, once.
function Save-RustupState {
    New-Item -ItemType Directory -Path $keep -Force | Out-Null
    if (-not (Test-Path -LiteralPath (Join-Path $keep 'auto-self-update')) -and (Test-Path -LiteralPath $rustupSettings)) {
        $previous = 'enable'
        $line = Select-String -LiteralPath $rustupSettings -Pattern '^\s*auto_self_update\s*=\s*"([^"]+)"' | Select-Object -First 1
        if ($line) { $previous = $line.Matches[0].Groups[1].Value }
        Set-Content -LiteralPath (Join-Path $keep 'auto-self-update') -Value $previous
    }
}
# Puts rustup back to its official setup: the auto-self-update value the
# install replaced, and Cranelift only if the install added it.
function Restore-RustupState {
    if (-not (Test-Path -LiteralPath $keep)) { return }
    $rustupCommand = Get-Command rustup -ErrorAction SilentlyContinue
    if ($rustupCommand -and -not (Test-ForkCargo $rustupCommand.Source)) {
        $ErrorActionPreference = 'Continue'
        if (Test-Path -LiteralPath (Join-Path $keep 'cranelift-added')) {
            rustup component remove rustc-codegen-cranelift-preview --toolchain nightly *> $null
        }
        $previous = Get-Content -LiteralPath (Join-Path $keep 'auto-self-update') -ErrorAction SilentlyContinue
        if ($previous) { rustup set auto-self-update $previous.Trim() *> $null }
    }
    Remove-Item -LiteralPath $keep -Recurse -Force -ErrorAction SilentlyContinue
}

if ($Uninstall) {
    if (-not (Test-Path -LiteralPath $backup)) { Write-Error "Nothing to restore: $backup does not exist." }
    if (Test-ForkCargo $backup) { Write-Error "$backup is Zk3619/cargo, not the original; reinstall rustup from https://rustup.rs." }
    Restore-Rustup
    Restore-RustupState
    Remove-Item -LiteralPath (Join-Path (Split-Path $Dir) '.fork-update.log') -Force -ErrorAction SilentlyContinue
    Move-Item -LiteralPath $backup -Destination $target -Force
    Write-Host "Restored $target"
    return
}

function Install-Binary([string]$Binary) {
    if (-not (Test-Path -LiteralPath $Binary -PathType Leaf)) { Write-Error "cargo not found: $Binary" }
    if (-not (Test-ForkCargo $Binary)) { Write-Warning "$Binary does not look like a Zk3619/cargo build; continuing." }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    Restore-Rustup
    # A backup must never be a build of this fork.
    if ((Test-Path -LiteralPath $backup) -and (Test-ForkCargo $backup)) { Remove-Item -LiteralPath $backup -Force }
    # cargo.exe is usually a link to rustup.exe; copying onto it writes through,
    # so keep the original as the backup first and rename the new binary into place.
    if ((Test-Path -LiteralPath $target) -and -not (Test-Path -LiteralPath $backup) -and -not (Test-ForkCargo $target)) {
        Copy-Item -LiteralPath $target -Destination $backup
    }
    $staged = Join-Path $Dir ".cargo-staged-$PID.exe"
    Copy-Item -LiteralPath $Binary -Destination $staged
    try {
        Move-Item -LiteralPath $staged -Destination $target -Force
    } finally {
        Remove-Item -LiteralPath $staged -Force -ErrorAction SilentlyContinue
    }
    Write-Host "Installed $target"
    if (Test-Path -LiteralPath $backup) { Write-Host "Previous cargo kept as $backup (restore with -Uninstall)." }
}

if ($Local) {
    Install-Binary $Local
} else {
    $architecture = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $triple = switch ($architecture) {
        'AMD64' { 'x86_64-pc-windows-msvc' }
        default { throw "Unsupported CPU architecture: $architecture (Windows releases are x86_64 only)." }
    }
    if ($Version -eq 'latest') {
        $release = Invoke-RestMethod -Uri "$repo/releases/latest"
        $Version = $release.tag_name
    }
    $Version = $Version -replace '^v', ''
    if ($Version -notmatch '^\d+\.\d+\.\d+([.-][A-Za-z0-9.-]+)?$') { throw "Version must be a release version such as 0.102.0-1 or v0.102.0-1." }
    $asset = "cargo-$Version-$triple.zip"
    $base = "$repo/releases/download/v$Version"
    $work = Join-Path ([IO.Path]::GetTempPath()) ('cargo-install-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        Write-Host "Downloading cargo $Version for $triple..."
        $archive = Join-Path $work $asset
        Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset" -OutFile $archive
        $checksums = Join-Path $work 'SHA256SUMS'
        Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS" -OutFile $checksums
        $expected = @(Get-Content $checksums | ForEach-Object {
            if ($_ -match '^([a-fA-F0-9]{64})\s+\*?(.+)$' -and $Matches[2] -ceq $asset) { $Matches[1] }
        })
        if ($expected.Count -ne 1) { throw "Missing or ambiguous checksum for $asset" }
        if ((Get-FileHash $archive -Algorithm SHA256).Hash -ine $expected[0]) { throw 'Checksum verification failed; nothing was installed.' }
        $unpacked = Join-Path $work 'unpacked'
        Expand-Archive -LiteralPath $archive -DestinationPath $unpacked
        $binary = Join-Path $unpacked 'cargo.exe'
        if (-not (Test-Path -LiteralPath $binary -PathType Leaf)) { throw 'Release archive is missing cargo.exe.' }
        & $binary --version | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'The downloaded cargo does not run on this system.' }
        Install-Binary $binary
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Windows has no launchd/systemd equivalent: no guard process. Rerun this
# script after `rustup self update`, which puts the rustup proxy back.
if (-not $NoGuard) {
    $rustupCommand = Get-Command rustup -ErrorAction SilentlyContinue
    if ($rustupCommand -and -not (Test-ForkCargo $rustupCommand.Source)) {
        $ErrorActionPreference = 'Continue'
        Save-RustupState
        rustup set auto-self-update disable *> $null
        if ($LASTEXITCODE -eq 0) { Write-Host 'Turned off rustup self-update in `rustup update` (it would put the stock cargo back); run `rustup self update` to update rustup.' }
        # Only an install that adds the component removes it again.
        if ((rustup toolchain list | Select-String '^nightly') -and
            -not (rustup component list --toolchain nightly | Select-String '^rustc-codegen-cranelift-preview.*\(installed\)')) {
            Write-Host 'Adding the Cranelift backend to the nightly toolchain...'
            rustup component add rustc-codegen-cranelift-preview --toolchain nightly *> $null
            if ($LASTEXITCODE -ne 0) { Write-Host 'Cranelift is not available for this nightly; nightly builds use LLVM.' }
            else { New-Item -ItemType File -Path (Join-Path $keep 'cranelift-added') -Force | Out-Null }
        }
        Write-Host 'Note: `rustup self update` reinstalls its proxies; rerun this script afterwards.'
    }
}

if (-not (($env:Path -split ';') -contains $Dir)) { Write-Host "Add $Dir to PATH." }
