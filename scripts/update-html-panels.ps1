param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^v[0-9]+\.[0-9]+\.[0-9]+$')]
    [string]$Version,
    [switch]$Build
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    $current = (git branch --show-current).Trim()
    if ($LASTEXITCODE -ne 0 -or $current -ne 'custom/html-panels') {
        throw 'Run this from the custom/html-panels branch.'
    }
    $changes = @(git status --porcelain)
    if ($changes.Count -ne 0) { throw 'Commit the current changes before upgrading.' }
    git fetch upstream --tags
    if ($LASTEXITCODE -ne 0) { throw 'Fetching upstream failed.' }
    git rev-parse --verify "refs/tags/$Version^{commit}" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Release tag not found: $Version" }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = "backup/html-panels-$stamp"
    $upgrade = "upgrade/html-panels-$Version-$stamp"
    git branch $backup
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the backup branch.' }
    git switch -c $upgrade
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the upgrade branch.' }
    git merge --no-edit --no-ff $Version
    if ($LASTEXITCODE -ne 0) {
        $conflicts = @(git diff --name-only --diff-filter=U)
        if ($conflicts.Count -eq 1 -and $conflicts[0] -eq 'Cargo.lock') {
            git checkout --ours -- Cargo.lock
            if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the dependency lock file.' }
            cargo update --workspace
            if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution needs attention on the upgrade branch.' }
            git add Cargo.lock
            git commit -s --no-edit
            if ($LASTEXITCODE -ne 0) { throw 'Could not finish the dependency merge.' }
        } else {
            throw "Resolve the merge conflicts on $upgrade, then build and test. The working version is kept on custom/html-panels and $backup."
        }
    }
    if ($Build) {
        & (Join-Path $PSScriptRoot 'build-html-panels.ps1')
        if ($LASTEXITCODE -ne 0) { throw 'Upgrade build failed.' }
    } else {
        & (Join-Path $PSScriptRoot 'test-plugin-ui.ps1')
    }
    Write-Output "Upgrade prepared on $upgrade. After validation, switch to custom/html-panels and merge --ff-only $upgrade."
} finally {
    Pop-Location
}
