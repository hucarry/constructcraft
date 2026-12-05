param([switch]$Native)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    $env:CARGO_PROFILE_RELEASE_LTO = 'false'
    $env:CARGO_PROFILE_RELEASE_CODEGEN_UNITS = '16'
    cargo nextest run --release --locked -p cc_app --bin constructcraft -E 'test(radial_menu) | test(ribbon) | test(plugin_buttons) | test(the_plugins_tab_shows) | test(html_panels) | test(plugin_dev)'
    if ($LASTEXITCODE -ne 0) { throw 'Ribbon/HTML plugin compatibility checks failed.' }
    cargo nextest run --locked -p cc_core -p cc_engine --no-tests fail -E 'test(pipe_catalog::) | test(profile_catalog::) | test(material_library::) | test(material_libraries::) | test(the_catalog_lists_built_in_series) | binary(cn_catalog_assets)'
    if ($LASTEXITCODE -ne 0) { throw 'Built-in catalog or China resource pack checks failed.' }
    & (Join-Path $PSScriptRoot 'test-structural-cuts.ps1')
    cargo run --locked -p cc_cli -- plugins test custom_dev/plugins/skp_tag_mapper
    if ($LASTEXITCODE -ne 0) { throw 'SketchUp tag mapper plugin/engine compatibility checks failed.' }
    if ($Native) {
        cargo nextest run --release --locked -p cc_app --bin constructcraft --run-ignored only -E 'test(html_panels_native_webview_smoke)'
        if ($LASTEXITCODE -ne 0) { throw 'Native WebView2 integration failed.' }
    }
} finally {
    Pop-Location
}
