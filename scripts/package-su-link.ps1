param([Parameter(Mandatory = $true)][string]$Destination)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$source = Join-Path (Split-Path -Parent $PSScriptRoot) 'custom_dev/sketchup/xhl-constructcraft-link'
$entry = 'zucca_constructcraft_link'
$archive = [IO.Compression.ZipFile]::Open($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination), 'Create')
try {
    $files = @(Get-Item -LiteralPath (Join-Path $source "$entry.rb")) + @(Get-ChildItem -LiteralPath (Join-Path $source $entry) -File -Recurse)
    foreach ($file in $files) {
        $name = $file.FullName.Substring($source.Length + 1).Replace('\', '/')
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $name) | Out-Null
    }
} finally {
    $archive.Dispose()
}
