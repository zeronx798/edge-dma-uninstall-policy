$files = @(
    ".\Enable-Edge-Uninstall-DMA.ps1",
    ".\README.md",
    ".\SECURITY.md"
)

$lines = foreach ($file in $files) {
    $hash = Get-FileHash -Algorithm SHA256 -LiteralPath $file
    "$($hash.Hash.ToLowerInvariant())  $file"
}

$lines | Set-Content -Encoding ascii -Path ".\checksums.txt"
