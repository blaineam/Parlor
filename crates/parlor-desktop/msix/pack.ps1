# Lays out and packs Parlor's Windows MSIX for one architecture (direct download; the Microsoft Store channel is retired,
# see docs/WINDOWS-DISTRIBUTION.md).
#   msix/pack.ps1 -Arch x64 -BinDir ../../target/release -CoresDir ../../build/cores/windows -OutDir msix-out [-Version 0.1.0] [-Revision 0] [-Expect "mgba fceumm ..."]
# Writes <OutDir>/layout-<arch>/ (installable for testing with Add-AppxPackage -Register) and <OutDir>/Parlor-<version>-<arch>.msix.
# The package is unsigned unless PARLOR_SIGN_PFX (path to a .pfx) and PARLOR_SIGN_PFX_PASSWORD are set (the self-signed / own-certificate
# fallback). CI signs through SignPath instead, after packing. PARLOR_MSIX_NAME, PARLOR_MSIX_PUBLISHER and PARLOR_MSIX_PUBLISHER_DISPLAY
# carry the package identity; PARLOR_MSIX_PUBLISHER must equal the signing certificate's subject exactly or Windows refuses to install.
# Only cores listed in scripts/shippable-cores.txt may be packaged, nothing else may sit in the cores folder (a stray DLL fails the
# pack), and with -Expect every listed id must be present (the build's full core set).
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Arch,
    [Parameter(Mandatory)][string]$BinDir,
    [Parameter(Mandatory)][string]$CoresDir,
    # The pinned Ruffle player folder (scripts/fetch-ruffle-desktop.sh writes <out>/ruffle): ruffle.exe and its licence texts, shipped as ruffle/ beside parlor.exe.
    [Parameter(Mandatory)][string]$RuffleDir,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$Version,
    # The fourth version number (a release candidate's N). A final release leaves it 0.
    [ValidateRange(0, 65535)][int]$Revision = 0,
    [string]$Expect
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

if (-not $Version) {
    $Version = (Select-String -Path "$here/../../../Cargo.toml" -Pattern '^version\s*=\s*"([^"]+)"').Matches[0].Groups[1].Value
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "an MSIX version needs X.Y.Z, not '$Version'" }

function Setting($name, $default) {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { return $value } else { return $default }
}
$values = @{
    IdentityName         = Setting 'PARLOR_MSIX_NAME' 'BlaineMiller.Parlor.Dev'
    Publisher            = Setting 'PARLOR_MSIX_PUBLISHER' 'CN=Parlor Development'
    PublisherDisplayName = Setting 'PARLOR_MSIX_PUBLISHER_DISPLAY' 'Blaine Miller'
    Version              = "$Version.$Revision"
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
if (-not (Test-Path (Join-Path $RuffleDir 'ruffle.exe'))) { throw "the Flash player is missing: $RuffleDir\ruffle.exe (scripts/fetch-ruffle-desktop.sh win-$Arch)" }
if (-not (Test-Path (Join-Path $RuffleDir 'LICENSE_MIT'))) { throw "Ruffle's licence texts are missing from $RuffleDir" }
Copy-Item -Recurse $RuffleDir (Join-Path $layout 'ruffle')
Copy-Item -Recurse "$here/Assets" $layout
# The starter pack (free games and their covers) the library offers on first run: beside parlor.exe.
Copy-Item -Recurse "$here/../../../Apple/Parlor/Resources/StarterPack" (Join-Path $layout 'starter')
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

# Optional signing with a certificate file (self-signed or purchased). Without PARLOR_SIGN_PFX the package stays unsigned.
$pfx = [Environment]::GetEnvironmentVariable('PARLOR_SIGN_PFX')
if ($pfx) {
    $signtool = Get-ChildItem "$kits\10.*\x64\signtool.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
    if (-not $signtool) { throw "signtool.exe not found under $kits (install the Windows SDK)" }
    & $signtool.FullName sign /fd SHA256 /f $pfx /p ([Environment]::GetEnvironmentVariable('PARLOR_SIGN_PFX_PASSWORD')) /tr http://timestamp.digicert.com /td SHA256 $package
    if ($LASTEXITCODE -ne 0) { throw "signtool failed ($LASTEXITCODE)" }
    Write-Host "signed $package with $pfx"
}
