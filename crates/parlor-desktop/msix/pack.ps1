# Lays out and packs Parlor's Microsoft Store package for one architecture.
#   msix/pack.ps1 -Arch x64 -BinDir ../../target/release -CoresDir ../../build/cores/windows -OutDir msix-out [-Version 0.1.0] [-Expect "mgba,fceumm,..."]
# Writes <OutDir>/layout-<arch>/ (installable for testing with Add-AppxPackage -Register) and <OutDir>/Parlor-<version>-<arch>.msix.
# The package is unsigned: the Store signs what it publishes. PARLOR_MSIX_NAME, PARLOR_MSIX_PUBLISHER and PARLOR_MSIX_PUBLISHER_DISPLAY
# carry the Partner Center identity. Only cores listed in scripts/shippable-cores.txt may be packaged, nothing else may sit in the
# cores folder (a stray DLL fails the pack), and with -Expect every listed id must be present (the build's full core set).
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Arch,
    [Parameter(Mandatory)][string]$BinDir,
    [Parameter(Mandatory)][string]$CoresDir,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Version,
    [string]$Expect
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

if (-not $Version) {
    $Version = (Select-String -Path "$here/../../../Cargo.toml" -Pattern '^version\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "the Store needs X.Y.Z, not '$Version'" }

function Setting($name, $default) {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { return $value } else { return $default }
}
$values = @{
    IdentityName         = Setting 'PARLOR_MSIX_NAME' 'BlaineMiller.Parlor.Dev'
    Publisher            = Setting 'PARLOR_MSIX_PUBLISHER' 'CN=Parlor Development'
    PublisherDisplayName = Setting 'PARLOR_MSIX_PUBLISHER_DISPLAY' 'Blaine Miller'
    # The Store keeps the fourth number for itself: it must be 0.
    Version              = "$Version.0"
    Arch                 = $Arch
}

$shippable = Get-Content "$here/../../../scripts/shippable-cores.txt" | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { $_.Trim() }

$layout = Join-Path $OutDir "layout-$Arch"
if (Test-Path $layout) { Remove-Item -Recurse -Force $layout }
New-Item -ItemType Directory -Force $layout, (Join-Path $layout 'cores') | Out-Null
Copy-Item (Join-Path $BinDir 'parlor.exe') $layout
foreach ($file in Get-ChildItem $CoresDir -File) {
    if ($file.Name -notlike '*_libretro.dll') { throw "'$($file.Name)' is not a core: the cores folder holds only <id>_libretro.dll files" }
    $id = $file.BaseName -replace '_libretro$', ''
    if ($shippable -notcontains $id) { throw "core '$id' is not in scripts/shippable-cores.txt; it must not be packaged" }
    Copy-Item $file.FullName (Join-Path $layout 'cores')
}
if ($Expect) {
    $missing = @($Expect -split '[,\s]+' | Where-Object { $_ } | Where-Object { -not (Test-Path (Join-Path $layout "cores/$($_)_libretro.dll")) })
    if ($missing.Count) { throw "cores missing from the $Arch package: $($missing -join ', ')" }
}
$count = (Get-ChildItem (Join-Path $layout 'cores') -Filter '*_libretro.dll').Count
Write-Host "$Arch package carries $count cores"
if (-not (Test-Path (Join-Path $layout 'cores/bumperbash_libretro.dll'))) { throw 'the default core (bumperbash) is missing from the package' }
Copy-Item -Recurse "$here/Assets" $layout
Copy-Item "$here/../../../LICENSE", "$here/../../../THIRD_PARTY_NOTICES.md" $layout

$manifest = Get-Content -Raw -Encoding utf8 "$here/AppxManifest.xml"
foreach ($key in $values.Keys) {
    $manifest = $manifest.Replace("{$key}", [Security.SecurityElement]::Escape($values[$key]))
}
Set-Content -Path (Join-Path $layout 'AppxManifest.xml') -Value $manifest -Encoding utf8

$kits = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
$makeappx = Get-ChildItem "$kits\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $makeappx) { throw "makeappx.exe not found under $kits (install the Windows SDK)" }
$package = Join-Path $OutDir "Parlor-$Version-$Arch.msix"
& $makeappx.FullName pack /o /d $layout /p $package
if ($LASTEXITCODE -ne 0) { throw "makeappx failed ($LASTEXITCODE)" }
Write-Host "packed $package as $($values.IdentityName) $($values.Version)"
