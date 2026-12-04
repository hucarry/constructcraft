param(
    [string]$OutputDirectory,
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
    $packagePath = [IO.Path]::GetFullPath($OutputDirectory)
    if (Test-Path -LiteralPath $packagePath) { throw "Choose a new output directory: $packagePath" }
    $env:CARGO_PROFILE_RELEASE_LTO = 'false'
    $env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '16'
    if (-not $SkipTests) {
        cargo nextest run --release --locked -p cc_app --bin constructcraft -E 'test(html_panels) | test(plugin_dev) | test(the_plugins_tab_shows)'
        if ($LASTEXITCODE -ne 0) { throw 'Plugin UI tests failed.' }
    }
    cargo build --release --locked -p cc_app -p cc_cli
    if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }
    New-Item -ItemType Directory -Path $packagePath | Out-Null
    Copy-Item -LiteralPath @('target/release/constructcraft.exe', 'target/release/ccad.exe', 'LICENSE') -Destination $packagePath
    Copy-Item -LiteralPath 'examples/casa_simples.ccad' -Destination $packagePath
    $pluginPath = Join-Path $packagePath 'plugins'
    New-Item -ItemType Directory -Path $pluginPath | Out-Null
    Copy-Item -LiteralPath 'examples/plugins/service_points_html' -Destination $pluginPath -Recurse
    Copy-Item -LiteralPath 'docs/html-panels.zh-CN.md' -Destination (Join-Path $packagePath '使用说明.md')
    git rev-parse HEAD | Set-Content -LiteralPath (Join-Path $packagePath 'SOURCE_COMMIT.txt') -Encoding utf8
    Write-Output "Package ready at $packagePath"
} finally {
    Pop-Location
}
