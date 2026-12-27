# Publish Zk3619/cargo: tag, push the tag, let GitHub Actions build every
# platform and create the Release (Windows PowerShell 5.1+ / 7+).
#
#   powershell -File scripts\release.ps1                 # version from Cargo.toml
#   powershell -File scripts\release.ps1 -Version 0.102.0-1
#   powershell -File scripts\release.ps1 -DryRun
#   powershell -File scripts\release.ps1 -Local          # upload local dist\ to a Release
#
# Requires gh (GitHub CLI) logged in via `gh auth login` or GITHUB_TOKEN, and a
# remote pointing at Zk3619/cargo. ASCII only.
[CmdletBinding()]
param(
    [string]$Version = '',
    [switch]$DryRun,
    [switch]$Local,
    [string]$Repo = $(if ($env:CARGO_FORK_REPO) { $env:CARGO_FORK_REPO } else { 'https://github.com/Zk3619/cargo' })
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
Set-Location $here

$repoSlug = $Repo -replace '^https://github\.com/', ''
$cargoLine = Select-String -Path (Join-Path $here 'Cargo.toml') -Pattern '^version = "' | Select-Object -First 1
$cargoVersion = $cargoLine.Line -replace '^version = "', '' -replace '"$', ''
if (-not $Version) { $Version = $cargoVersion }
$Version = $Version -replace '^v', ''
if (-not ($Version -eq $cargoVersion -or $Version.StartsWith("$cargoVersion-"))) {
    throw "Version $Version does not match Cargo.toml's $cargoVersion (only $cargoVersion or $cargoVersion-N)."
}
$tag = "v$Version"

function Invoke-Step([scriptblock]$Block) {
    if ($DryRun) { Write-Host "[dry-run] $($Block.ToString().Trim())"; return }
    & $Block
    if ($LASTEXITCODE -ne 0) { throw "command failed ($LASTEXITCODE)" }
}

if ($Local) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'gh (GitHub CLI) is required.' }
    $dist = Join-Path $here 'dist'
    $files = @()
    if (Test-Path -LiteralPath $dist) {
        $files = @(Get-ChildItem -LiteralPath $dist -File | Where-Object { $_.Name -match '\.(zip|tar\.gz)$' } | ForEach-Object { $_.FullName })
    }
    if ($files.Count -eq 0) { throw 'No archives in dist\; run scripts\package first.' }
    & gh release view $tag --repo $repoSlug *> $null
    if ($LASTEXITCODE -eq 0) {
        Invoke-Step { & gh release upload $tag @files --repo $repoSlug --clobber }
    } else {
        Invoke-Step { & gh release create $tag @files --repo $repoSlug --title "cargo $Version" --generate-notes }
    }
    return
}

$remote = 'origin'
& git remote get-url $remote *> $null
if ($LASTEXITCODE -ne 0) { $remote = 'upstream' }

Invoke-Step { & git tag -a $tag -m "cargo $Version" }
Invoke-Step { & git push $remote $tag }
Write-Host "Pushed $tag; the Release workflow on GitHub will build 5 platforms and create the Release:"
Write-Host "  $Repo/actions"
Write-Host "Watch progress: gh run watch --repo $repoSlug"
