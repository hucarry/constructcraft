param(
    [string]$OutputDirectory,
    [string]$TargetDirectory,
    [switch]$SkipTests
)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    if (-not $OutputDirectory) {
        $commit = (git rev-parse --short HEAD).Trim()
        $OutputDirectory = Join-Path $repoRoot ("dist\html-panels-" + $commit + "-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    $packagePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
    if (Test-Path -LiteralPath $packagePath) { throw "Choose a new output directory: $packagePath" }
    $env:CARGO_PROFILE_RELEASE_LTO = 'false'
    $env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '16'
    if (-not $SkipTests) {
        & (Join-Path $PSScriptRoot 'test-plugin-ui.ps1')
    }
    $buildArgs = @('build', '--release', '--locked', '-p', 'cc_app', '-p', 'cc_cli')
    if ($TargetDirectory) {
        $buildRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($TargetDirectory)
        $buildArgs += @('--target-dir', $buildRoot)
    } else {
        $metadata = cargo metadata --no-deps --format-version 1 | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0) { throw 'Could not locate the Cargo target directory.' }
        $buildRoot = $metadata.target_directory
    }
    & cargo @buildArgs
    if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }
    $appExecutable = Join-Path $buildRoot 'release/constructcraft.exe'
    $cliExecutable = Join-Path $buildRoot 'release/ccad.exe'
    if (-not $SkipTests) {
        & $cliExecutable plugins test examples/plugins/ribbon_tools
        if ($LASTEXITCODE -ne 0) { throw 'Ribbon example model commands failed.' }
    }
    New-Item -ItemType Directory -Path $packagePath | Out-Null
    Copy-Item -LiteralPath @($appExecutable, $cliExecutable, 'LICENSE') -Destination $packagePath
    Copy-Item -LiteralPath 'examples/casa_simples.ccad' -Destination $packagePath
    $pluginPath = Join-Path $packagePath 'plugins'
    New-Item -ItemType Directory -Path $pluginPath | Out-Null
    Copy-Item -LiteralPath 'examples/plugins/service_points_html' -Destination $pluginPath -Recurse
    Copy-Item -LiteralPath 'examples/plugins/ribbon_tools' -Destination $pluginPath -Recurse
    foreach ($name in @('structural_cuts', 'skp_tag_mapper')) {
        Copy-Item -LiteralPath (Join-Path 'custom_dev/plugins' $name) -Destination $pluginPath -Recurse
        if (-not $SkipTests) {
            & (Join-Path $packagePath 'ccad.exe') plugins test (Join-Path $pluginPath $name)
            if ($LASTEXITCODE -ne 0) { throw "Packaged plugin tests failed for $name." }
        }
    }
    Copy-Item -LiteralPath 'docs/html-panels.zh-CN.md' -Destination (Join-Path $packagePath '使用说明.md')
    Copy-Item -LiteralPath 'docs/ribbon-plugins.zh-CN.md' -Destination (Join-Path $packagePath 'Ribbon插件开发.md')
    Copy-Item -LiteralPath 'docs/development-guide.zh-CN.md' -Destination (Join-Path $packagePath '二次开发详细手册.md')
    & (Join-Path $PSScriptRoot 'package-su-link.ps1') -Destination (Join-Path $packagePath 'ConstructCraft-Link.rbz')
    Copy-Item -LiteralPath 'docs/su-link.zh-CN.md','docs/radial-menu.zh-CN.md' -Destination $packagePath
    git rev-parse HEAD | Set-Content -LiteralPath (Join-Path $packagePath 'SOURCE_COMMIT.txt') -Encoding utf8
    $changes = @(git status --porcelain --untracked-files=all)
    [ordered]@{
        commit = (git rev-parse HEAD).Trim()
        dirty = $changes.Count -gt 0
        changes = $changes
        ribbonApi = 1
        htmlPanelApi = 1
        builtAt = (Get-Date).ToString('o')
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $packagePath 'BUILD_INFO.json') -Encoding utf8
    Write-Output "Package ready at $packagePath"
} finally {
    Pop-Location
}
