# MSIX: unsigned install attempt (must fail), then a throwaway self-signed cert with the package's own publisher, trust, install, URL scheme, uninstall.
param([string]$Msix, [string]$Arch)
. "$PSScriptRoot/common.ps1"
$ErrorActionPreference = 'Continue'
$work = Join-Path $env:RUNNER_TEMP 'msixqa'; Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue; New-Item -ItemType Directory $work | Out-Null
$copy = Join-Path $work (Split-Path $Msix -Leaf); Copy-Item $Msix $copy
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($copy)
$xml = [xml](New-Object IO.StreamReader($zip.GetEntry('AppxManifest.xml').Open())).ReadToEnd(); $zip.Dispose()
$pub = $xml.Package.Identity.Publisher; $name = $xml.Package.Identity.Name
Log "manifest: Name=$name Publisher=$pub Version=$($xml.Package.Identity.Version) Arch=$($xml.Package.Identity.ProcessorArchitecture)"
Log "signature of the shipped msix: $((Get-AuthenticodeSignature $copy).Status)"

Log "== 1. unsigned install"
try { Add-AppxPackage -Path $copy -ErrorAction Stop; Log "UNSIGNED INSTALL SUCCEEDED (unexpected)"; Get-AppxPackage $name | Remove-AppxPackage } catch { Log "unsigned install refused as expected: $($_.Exception.Message.Split("`n")[0])" }

Log "== 2. self-signed test certificate with the package publisher"
$cert = New-SelfSignedCertificate -Type Custom -Subject $pub -KeyUsage DigitalSignature -FriendlyName 'Parlor QA' -CertStoreLocation Cert:\CurrentUser\My -TextExtension @('2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}')
$cer = Join-Path $work 'qa.cer'; Export-Certificate -Cert $cert -FilePath $cer | Out-Null
Import-Certificate -FilePath $cer -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
$st = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin' -Recurse -Filter signtool.exe -ErrorAction SilentlyContinue | Where-Object { $_.FullName -match '\\(x64|arm64)\\' } | Sort-Object FullName -Descending | Select-Object -First 1
Log "signtool: $($st.FullName)"
& $st.FullName sign /fd SHA256 /sha1 $cert.Thumbprint $copy 2>&1 | ForEach-Object { Log "signtool: $_" }

Log "== 3. install"
try { Add-AppxPackage -Path $copy -ErrorAction Stop; Log "installed" } catch { Log "INSTALL FAILED: $($_.Exception.Message)" }
$pkg = Get-AppxPackage $name
if ($pkg) {
  Log "package: $($pkg.PackageFullName) at $($pkg.InstallLocation) arch=$($pkg.Architecture) signature=$($pkg.SignatureKind)"
  $cores = Get-ChildItem (Join-Path $pkg.InstallLocation 'cores') -Filter *.dll -ErrorAction SilentlyContinue
  Log "installed cores: $($cores.Count); starter files: $((Get-ChildItem (Join-Path $pkg.InstallLocation 'starter') -ErrorAction SilentlyContinue).Count)"
  $pfn = $pkg.PackageFamilyName
  Log "== 4. launch from the Start menu entry (AppsFolder)"
  Start-Process explorer.exe "shell:AppsFolder\$pfn!Parlor"; Start-Sleep 10
  $procs = Get-CimInstance Win32_Process -Filter "name='parlor.exe'"
  foreach ($q in $procs) { Log "process: pid $($q.ProcessId) path $($q.ExecutablePath) cmd $($q.CommandLine)" }
  Shot "msix-1-launched"
  $procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 2
  Log "== 5. neonparlor:// scheme"
  try { Start-Process "neonparlor://room?c=ABCD"; Start-Sleep 10 } catch { Log "scheme launch FAILED: $_" }
  $procs = Get-CimInstance Win32_Process -Filter "name='parlor.exe'"
  if (-not $procs) { Log "scheme: no parlor.exe started" }
  foreach ($q in $procs) { Log "scheme process: pid $($q.ProcessId) cmd $($q.CommandLine)" }
  Shot "msix-2-scheme"
  $procs | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep 2
  $pdata = Join-Path $env:LOCALAPPDATA "Packages\$pfn"
  Log "package data folder exists: $(Test-Path $pdata)"; Get-ChildItem $pdata -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 15 | ForEach-Object { Log "  pkgdata: $($_.FullName.Substring($pdata.Length)) $($_.Length)" }
  $reg = Get-ChildItem 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\Repository\Packages' -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like "$name*" }
  Log "repository entry present: $([bool]$reg)"
  Log "== 6. uninstall"
  Remove-AppxPackage $pkg.PackageFullName; Log "uninstalled; still present: $([bool](Get-AppxPackage $name))"
}
Remove-Item "Cert:\LocalMachine\TrustedPeople\$($cert.Thumbprint)" -ErrorAction SilentlyContinue
Log "msix.ps1 done"
