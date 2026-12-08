# Does the shipped program need the Visual C++ runtime (vcruntime140.dll) that a clean Windows does not have? Hide this runner's copy and run it.
param([string]$Exe, [string]$Core, [string]$Rom)
. "$PSScriptRoot/common.ps1"
$sys = Join-Path $env:SystemRoot 'System32'
$hits = Get-ChildItem $sys -Filter 'vcruntime140*.dll' -ErrorAction SilentlyContinue
$hits | ForEach-Object { Log "runner has $($_.FullName)" }
$bak = @()
foreach ($f in $hits) {
  & takeown /f $f.FullName 2>&1 | Out-Null; & icacls $f.FullName /grant "$($env:USERNAME):F" 2>&1 | Out-Null
  $n = "$($f.FullName).qa-hidden"; try { Rename-Item $f.FullName $n -ErrorAction Stop; $bak += @{ From = $n; To = $f.FullName } } catch { Log "could not hide $($f.Name): $($_.Exception.Message)" }
}
$d = Join-Path $env:RUNNER_TEMP 'vcrt'; New-Item -ItemType Directory -Force $d | Out-Null; Copy-Item $Exe $d
$env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
$p = Start-Process (Join-Path $d 'parlor.exe') -ArgumentList "--smoke --core `"$Core`" --rom `"$Rom`"" -PassThru -Wait -WorkingDirectory $d -RedirectStandardError (Join-Path $script:Out 'vcrt.err.txt') -RedirectStandardOutput (Join-Path $script:Out 'vcrt.out.txt') -ErrorAction SilentlyContinue
Log "with the VC++ runtime hidden: exit code $($p.ExitCode) (0xC0000135 = $(0xC0000135 -as [int]) means a DLL was not found)"
Log ("exit hex: {0:X8}" -f [uint32]$p.ExitCode)
foreach ($b in $bak) { Move-Item -Force $b.From $b.To }
Log "restored $($bak.Count) file(s)"
