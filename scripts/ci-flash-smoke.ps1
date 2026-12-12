# SPDX-License-Identifier: AGPL-3.0-or-later
# Flash on the desktop, end to end, on a Windows runner (docs/FLASH.md section 13). CI only (never the Mac).
#   scripts/ci-flash-smoke.ps1 -Parlor target\release\parlor.exe -RuffleDir build\ruffle -Out shots
# Checks the pinned player's hash, imports the original Burrow Pop movie, presses Play, waits for the player's window and a screenshot of
# the screen, taps Esc in it and expects the player to go and Parlor to stay. A runner has no GPU: the player draws through whatever
# the machine offers (DirectX software rendering), and the workflow tolerates a failure here the way it does for the Parlor window.
param([Parameter(Mandatory)][string]$Parlor, [Parameter(Mandatory)][string]$RuffleDir, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
New-Item -ItemType Directory -Force $Out | Out-Null
$Parlor = (Resolve-Path $Parlor).Path
$env:PARLOR_RUFFLE = (Resolve-Path $RuffleDir).Path
$work = Join-Path $env:RUNNER_TEMP "flash-smoke-$PID"
New-Item -ItemType Directory -Force $work | Out-Null
$failed = $false
function Pass($m) { Write-Host "PASS: $m" }
function Fail($m) { Write-Host "FAIL: $m"; $script:failed = $true }

# parlor.exe is a Windows-subsystem program: `&` does not wait for it, so start it and read its exit code.
$check = Start-Process -FilePath $Parlor -ArgumentList '--flash-check' -Wait -PassThru
if ($check.ExitCode -eq 0) { Pass 'the player on disk is the pinned one' } else { Fail "flash-check exit code $($check.ExitCode)"; exit 1 }

Push-Location (Join-Path $here '..\Homebrew\flash')
$env:OUT = Join-Path $work 'burrowpop'
python burrowpop.py
Pop-Location
$swf = Join-Path $work 'burrowpop.swf'
$data = Join-Path $work 'data'
$p = Start-Process -FilePath $Parlor -ArgumentList @('--data', $data, $swf, '--shot', (Join-Path $Out 'flash-import.png'), '--shot-after', '90') -PassThru
if (-not $p.WaitForExit(90000)) { $p.Kill(); Fail 'import run did not finish' }
if ((Get-Content -Raw (Join-Path $data 'library.json')) -match '"systemID"\s*:\s*"flash"') { Pass 'the movie was imported as a Flash game' } else { Fail 'import'; exit 1 }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Shot($path) {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}

$env:PARLOR_FLASH_DEBUG = '1'
$parlor = Start-Process -FilePath $Parlor -ArgumentList @('--data', $data, '--play', 'burrowpop') -PassThru
$ruffle = $null
for ($i = 0; $i -lt 60 -and -not $ruffle; $i++) {
    Start-Sleep -Milliseconds 500
    $ruffle = Get-Process -Name ruffle -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
}
if (-not $ruffle) { Fail "the player's window never opened"; Shot (Join-Path $Out 'flash-no-window.png'); try { $parlor.Kill() } catch {}; exit 1 }
Pass "the player's window opened (title '$($ruffle.MainWindowTitle)')"
Start-Sleep -Seconds 6
Shot (Join-Path $Out 'flash-screen.png')

# Esc in the player's window: bring that window to the front by its process, then press and release Esc as a person would (down for
# 150 ms) with a real key event, which the OS shows to every program's input state.
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -Namespace Win -Name K -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, System.UIntPtr extra); [DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);'
$ruffle.Refresh()
[Microsoft.VisualBasic.Interaction]::AppActivate($ruffle.Id)
Start-Sleep -Milliseconds 1500
$fg = [uint32]0
[void][Win.K]::GetWindowThreadProcessId([Win.K]::GetForegroundWindow(), [ref]$fg)
Write-Host "foreground process $fg, player $($ruffle.Id)"
[Win.K]::keybd_event(0x1B, 0, 0, [UIntPtr]::Zero)
Start-Sleep -Milliseconds 150
[Win.K]::keybd_event(0x1B, 0, 2, [UIntPtr]::Zero)
$gone = $false
for ($i = 0; $i -lt 24; $i++) { Start-Sleep -Milliseconds 250; if (-not (Get-Process -Name ruffle -ErrorAction SilentlyContinue)) { $gone = $true; break } }
if ($gone) { Pass "Esc in the player's window ended it" } else { Fail 'the player is still running after Esc' }
if (-not $parlor.HasExited) { Pass 'Parlor is still running, on its library'; Shot (Join-Path $Out 'flash-back-in-library.png'); $parlor.Kill() } else { Fail 'Parlor exited with the player' }
Get-Process -Name ruffle -ErrorAction SilentlyContinue | Stop-Process -Force
if ($failed) { exit 1 }
