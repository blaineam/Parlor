# MSIX: unsigned install attempt (must fail); a throwaway self-signed certificate with the package's own publisher; install; launch from
# the app entry and from the neonparlor:// scheme; the same package again with Mesa (software OpenGL) added so the window can draw on a
# runner without a GPU; uninstall. Nothing here touches the shipped file (a copy is signed).
param([string]$Msix, [string]$Arch, [string]$MesaDir)
. "$PSScriptRoot/common.ps1"
$ErrorActionPreference = 'Continue'
$work = Join-Path $env:RUNNER_TEMP 'msixqa'; Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue; New-Item -ItemType Directory $work | Out-Null
$copy = Join-Path $work (Split-Path $Msix -Leaf); Copy-Item $Msix $copy
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($copy)
$xml = [xml](New-Object IO.StreamReader($zip.GetEntry('AppxManifest.xml').Open())).ReadToEnd(); $zip.Dispose()
$pub = $xml.Package.Identity.Publisher; $name = $xml.Package.Identity.Name
Log "manifest: Name=$name Publisher=$pub Version=$($xml.Package.Identity.Version) Arch=$($xml.Package.Identity.ProcessorArchitecture) deps=$((@($xml.Package.Dependencies.PackageDependency) | ForEach-Object { $_.Name }) -join ',')"
Log "signature of the shipped msix: $((Get-AuthenticodeSignature $copy).Status)"

Log "== 1. unsigned install"
try { Add-AppxPackage -Path $copy -ErrorAction Stop; Log "UNSIGNED INSTALL SUCCEEDED (unexpected)"; Get-AppxPackage $name | Remove-AppxPackage } catch { Log "unsigned install refused as expected: $($_.Exception.Message.Split("`n")[0])" }

Log "== 2. self-signed test certificate with the package publisher, trusted on this runner only"
$cert = New-SelfSignedCertificate -Type Custom -Subject $pub -KeyUsage DigitalSignature -FriendlyName 'Parlor QA' -CertStoreLocation Cert:\CurrentUser\My -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
$cer = Join-Path $work 'qa.cer'; Export-Certificate -Cert $cert -FilePath $cer | Out-Null
Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
$kit = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '\\(x64|arm64)\\' } | Sort-Object FullName -Descending | Select-Object -First 1
$signtool = $kit.FullName; $makeappx = Join-Path $kit.DirectoryName 'makeappx.exe'
Log "signtool: $signtool"
function Sign($f) { & $signtool sign /fd SHA256 /sha1 $cert.Thumbprint $f 2>&1 | ForEach-Object { if ($_ -match 'Success|rror|ail') { Log "signtool: $_" } } }
Sign $copy

# Poll for the program for $secs seconds; log its first sighting, command line, path, and whether it stays up.
function Watch-Parlor($label, $secs) {
  $first = $null; $end = (Get-Date).AddSeconds($secs); $seen = 0
  while ((Get-Date) -lt $end) {
    $q = Get-CimInstance Win32_Process -Filter "name='parlor.exe'" -ErrorAction SilentlyContinue
    if ($q) { $seen++; if (-not $first) { $first = Get-Date; foreach ($x in $q) { Log "$label : parlor.exe pid $($x.ProcessId) path $($x.ExecutablePath) cmd $($x.CommandLine)" } } }
    Start-Sleep -Milliseconds 400
  }
  $still = [bool](Get-Process parlor -ErrorAction SilentlyContinue)
  Log "$label : seen in $seen samples, still running at the end: $still"
  return $still
}
function Crashes($since) {
  Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $since } -ErrorAction SilentlyContinue | Where-Object { $_.Message -match 'parlor' } | Select-Object -First 4 | ForEach-Object { Log "event log: $($_.ProviderName) $($_.Id): $(($_.Message -split "`n")[0..2] -join ' | ')" }
}
Add-Type @"
using System; using System.Runtime.InteropServices;
[ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IApplicationActivationManager { int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string appUserModelId, [MarshalAs(UnmanagedType.LPWStr)] string arguments, int options, out uint processId); }
[ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")] public class ApplicationActivationManager { }
public static class Act { public static string Go(string id) { try { var m = (IApplicationActivationManager)new ApplicationActivationManager(); uint p; int r = m.ActivateApplication(id, null, 0, out p); return "pid " + p + " hr " + r; } catch (Exception e) { return "FAILED " + e.Message; } } }
"@
function Activate($aumid) { Log "ActivateApplication $aumid -> $([Act]::Go($aumid))" }

function Exercise($tag) {
  $pkg = Get-AppxPackage $name
  if (-not $pkg) { Log "$tag : package not installed"; return }
  Log "$tag package: $($pkg.PackageFullName) at $($pkg.InstallLocation) arch=$($pkg.Architecture) signatureKind=$($pkg.SignatureKind)"
  Log "$tag installed cores: $((Get-ChildItem (Join-Path $pkg.InstallLocation 'cores') -Filter *.dll -ErrorAction SilentlyContinue).Count); starter files: $((Get-ChildItem (Join-Path $pkg.InstallLocation 'starter') -ErrorAction SilentlyContinue).Count)"
  $aumid = "$($pkg.PackageFamilyName)!Parlor"
  $t0 = Get-Date
  Get-Process parlor -ErrorAction SilentlyContinue | Stop-Process -Force
  Activate $aumid | Out-Null
  $up = Watch-Parlor "$tag app entry" 20
  if ($up) { $h = [W]::FindFor([uint32](Get-Process parlor | Select-Object -First 1).Id); Log "$tag window found: $($h -ne [IntPtr]::Zero)"; Shot "$tag-1-app-entry" }
  Crashes $t0
  Get-Process parlor -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
  $t1 = Get-Date
  try { Start-Process "neonparlor://room?c=ABCD" } catch { Log "$tag scheme launch FAILED: $_" }
  $up = Watch-Parlor "$tag scheme" 20
  if ($up) { Focus (Get-Process parlor | Select-Object -First 1) | Out-Null; Shot "$tag-2-scheme" }
  Crashes $t1
  Get-Process parlor -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
  $pdata = Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)"
  Get-ChildItem $pdata -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch 'Helium|Settings' } | Select-Object -First 12 | ForEach-Object { Log "$tag pkgdata: $($_.FullName.Substring($pdata.Length)) $($_.Length)" }
}

Log "== 3. install the signed copy"
try { Add-AppxPackage -Path $copy -ErrorAction Stop; Log "installed" } catch { Log "INSTALL FAILED: $($_.Exception.Message)" }
Exercise "msix-plain"
Get-AppxPackage $name | Remove-AppxPackage; Log "== uninstalled: still present $([bool](Get-AppxPackage $name))"

if ($MesaDir) {
  Log "== 4. same package plus Mesa beside parlor.exe (test-only repack), so a GPU-less runner can draw the window"
  $u = Join-Path $work 'unpacked'; & $makeappx unpack /p $Msix /d $u /o 2>&1 | Select-Object -Last 2 | ForEach-Object { Log "makeappx: $_" }
  Copy-Item (Join-Path $MesaDir '*.dll') $u
  Remove-Item (Join-Path $u 'AppxBlockMap.xml'), (Join-Path $u '[Content_Types].xml'), (Join-Path $u 'AppxSignature.p7x') -ErrorAction SilentlyContinue
  $m2 = Join-Path $work 'mesa.msix'; & $makeappx pack /d $u /p $m2 /nv /o 2>&1 | Select-Object -Last 2 | ForEach-Object { Log "makeappx: $_" }
  Sign $m2
  try { Add-AppxPackage -Path $m2 -ErrorAction Stop; Log "installed (with Mesa)" } catch { Log "INSTALL FAILED: $($_.Exception.Message)" }
  $env:LIBGL_ALWAYS_SOFTWARE = '1'; $env:GALLIUM_DRIVER = 'llvmpipe'; $env:MESA_GL_VERSION_OVERRIDE = '3.3'; $env:MESA_GLSL_VERSION_OVERRIDE = '330'
  Exercise "msix-mesa"
  Get-AppxPackage $name | Remove-AppxPackage; Log "== uninstalled: still present $([bool](Get-AppxPackage $name))"
}
Remove-Item "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)" -ErrorAction SilentlyContinue
Log "msix.ps1 done"
