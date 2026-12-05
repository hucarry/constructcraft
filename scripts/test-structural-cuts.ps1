$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location -LiteralPath $repoRoot
try {
    $cases = @(
        'structural_cuts_preview_apply_reverse_and_undo',
        'joined_geometry_counts_shared_volume_once',
        'beam_cuts_wall_above_hosted_opening',
        'merging_opening_host_preserves_directed_cuts_and_undo',
        'nearly_flush_beam_cut_leaves_no_full_height_wall_skin',
        'joined_geometry_follows_the_cutting_order'
    )
    foreach ($case in $cases) {
        cargo nextest run --locked -p cc_engine -p cc_geom --no-tests fail -E "test(=$case) | test(/::$case$/)"
        if ($LASTEXITCODE -ne 0) { throw "Structural cuts regression failed or is missing: $case" }
    }
    cargo run --locked -p cc_cli -- plugins test custom_dev/plugins/structural_cuts
    if ($LASTEXITCODE -ne 0) { throw 'Structural cuts plugin/engine compatibility checks failed.' }
} finally {
    Pop-Location
}
