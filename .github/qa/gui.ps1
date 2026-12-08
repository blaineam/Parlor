# Real-window scenarios against the shipped portable build with software OpenGL (Mesa) beside the exe in a COPY (the shipped zip is untouched).
param([string]$GlDir, [string]$Repo, [string]$Arch, [string]$PlainDir)
. "$PSScriptRoot/common.ps1"
# 0. No GPU driver (a runner has only Windows' OpenGL 1.1): what does a person see?
$plain = Join-Path $PlainDir 'parlor.exe'
$pp = Start-Process $plain -ArgumentList "--data `"$env:RUNNER_TEMP
ogl`" --seed" -PassThru -WorkingDirectory $PlainDir -RedirectStandardError (Join-Path $script:Out '00-nogl.err.txt') -RedirectStandardOutput (Join-Path $script:Out '00-nogl.out.txt')
Start-Sleep 8; Shot "00-nogl"
if ($pp.HasExited) { Log ("no-GPU launch: exited with code {0} after under 8 s" -f $pp.ExitCode) } else { Log "no-GPU launch: still running, window: $([W]::FindFor([uint32]$pp.Id) -ne [IntPtr]::Zero)"; Stop-Process -Id $pp.Id -Force }
Log "no-GPU stderr: $((Get-Content (Join-Path $script:Out '00-nogl.err.txt') -TotalCount 6) -join ' | ')"
$exe = Join-Path $GlDir 'parlor.exe'
$env:LIBGL_ALWAYS_SOFTWARE = '1'; $env:GALLIUM_DRIVER = 'llvmpipe'; $env:MESA_GL_VERSION_OVERRIDE = '3.3'; $env:MESA_GLSL_VERSION_OVERRIDE = '330'
$roms = Join-Path $Repo 'Showcase/roms'
$D = Join-Path $env:RUNNER_TEMP 'gui-data'; Remove-Item -Recurse -Force $D -ErrorAction SilentlyContinue
Clear-Oobe; Shot "00-desktop"
Log "display: $([System.Windows.Forms.SystemInformation]::PrimaryMonitorSize)"

# 1. Library, seeded with the starter pack.
$p = Start-App $exe "--data `"$D`" --seed" "01-library" 9000
Focus $p | Out-Null; Shot "01-library"; Stop-App $p "01-library"
Log ("library tree: " + ((Get-ChildItem $D -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count) + " files")

# 2. Play the original game in the real window: start, save state, load state, rewind, full screen, screenshot key, pause menu.
$p = Start-App $exe "--data `"$D`" --play bumperbash" "02-play" 5000
$h = Focus $p
if ($h -ne [IntPtr]::Zero) {
  Log "window rect before: $(Rect $h)"
  Shot "02a-title"
  Key 0x0D 200; Key 0x0D 200; Start-Sleep 2; Shot "02b-after-start"
  $before = (Get-ChildItem $D -Recurse -File | Measure-Object).Count
  Key 0x74; Start-Sleep 1; Shot "02c-f5-save"                       # F5
  $after = (Get-ChildItem $D -Recurse -File | Measure-Object).Count
  Log "files in data folder: $before before F5, $after after F5"
  Get-ChildItem $D -Recurse -File | Where-Object { $_.Name -match 'state|\.sav|\.srm|slot|png' } | ForEach-Object { Log "  data: $($_.FullName.Substring($D.Length)) $($_.Length)" }
  Start-Sleep 2; Key 0x76; Start-Sleep 1; Shot "02d-f7-load"        # F7
  Key 0x75; Start-Sleep 1; Shot "02e-f6-slot"                       # F6
  Start-Sleep 3
  [W]::keybd_event(0x08, 0x0E, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 1500; Shot "02f-backspace-held-rewind"; [W]::keybd_event(0x08, 0x0E, 2, [UIntPtr]::Zero); Start-Sleep 1
  Key 0x1B; Start-Sleep 1; Key 0x1B; Start-Sleep 1   # leave any menu
  Shot "02f2-before-B"; Key 0x42 100; Start-Sleep 2; Shot "02f3-after-B-jump-back-10s"
  Key 0x7A 100; Start-Sleep 2; $h = [W]::FindFor([uint32]$p.Id); Log "window rect after F11: $(Rect $h)"; Shot "02g-fullscreen"
  Key 0x7A 100; Start-Sleep 2; $h = [W]::FindFor([uint32]$p.Id); Log "window rect after F11 again: $(Rect $h)"
  Key 0x7B; Start-Sleep 1; Shot "02h-f12-screenshot"                # F12
  Key 0x1B; Start-Sleep 1; Shot "02i-esc-menu"                      # Esc
  Key 0x1B; Start-Sleep 1
  Get-ChildItem $D -Recurse -File | Where-Object { $_.FullName -notmatch 'starter|cover' } | ForEach-Object { Log "  after: $($_.FullName.Substring($D.Length)) $($_.Length)" }
}
Log "02-play alive at end: $(-not $p.HasExited)"; Stop-App $p "02-play"

# 3. One real game per system, played in the real window through the shipped core (path of the zip's cores beside the exe).
$cases = @(
  @('nes',     'fceumm',              'nes/robotfindskitten.nes'),
  @('snes',    'bsnes',               'snes/gothicvania.sfc'),
  @('gba',     'mgba',                'gba/grimlight.gba'),
  @('genesis', 'clownmdemu',          'genesis/FIREBRAWL.bin'),
  @('psx',     'pcsx_rearmed',        'psx/tidebeat.iso'),
  @('n64',     'mupen64plus_next',    'n64/moonlap.z64'),
  @('psp',     'ppsspp',              'psp/dimmer.PBP')
)
foreach ($c in $cases) {
  $core = Join-Path $GlDir "cores/$($c[1])_libretro.dll"
  if (-not (Test-Path $core)) { Log "$($c[0]): core $($c[1]) is not in this package (not shipped on $Arch)"; continue }
  $rom = Join-Path $roms $c[2]
  $p = Start-App $exe "--core `"$core`" --rom `"$rom`" --data `"$D`"" "03-$($c[0])" 7000
  Focus $p | Out-Null; Key 0x0D 200; Start-Sleep 2; Shot "03-$($c[0])"; Log "03-$($c[0]) alive: $(-not $p.HasExited)"; Stop-App $p "03-$($c[0])"
}

# 3b. The same games rendered by the program itself (--shot writes what the window shows), independent of the desktop session.
foreach ($c in $cases) {
  $core = Join-Path $GlDir "cores/$($c[1])_libretro.dll"; if (-not (Test-Path $core)) { continue }
  $rom = Join-Path $roms $c[2]; $png = Join-Path $script:Out "03s-$($c[0]).png"
  $p = Start-Process $exe -ArgumentList "--core `"$core`" --rom `"$rom`" --data `"$D`" --shot `"$png`" --shot-after 180" -PassThru -WorkingDirectory $GlDir -RedirectStandardError (Join-Path $script:Out "03s-$($c[0]).err.txt")
  if (-not $p.WaitForExit(60000)) { Stop-Process -Id $p.Id -Force; Log "03s-$($c[0]): had to be killed after 60 s" } else { Log "03s-$($c[0]): exit $($p.ExitCode), picture file: $(Test-Path $png)" }
}

# 4. Language switch (startup flag; the in-app picker is the system language).
foreach ($l in 'de','ja','ko','zh-Hans','fr','es','it','pt-BR') {
  $p = Start-App $exe "--data `"$D`" --seed --lang $l" "04-lang-$l" 5000
  Focus $p | Out-Null; Shot "04-lang-$l"; Stop-App $p "04-lang-$l"
}

# 5. Import: a zip, a cue/bin pair, a cue whose bin is missing, an unknown file; a fresh library with no starter pack.
$I = Join-Path $env:RUNNER_TEMP 'imp'; Remove-Item -Recurse -Force $I -ErrorAction SilentlyContinue; New-Item -ItemType Directory $I | Out-Null
Copy-Item (Join-Path $roms 'nes/robotfindskitten.nes') $I/rfk.nes
Compress-Archive -Path "$I/rfk.nes" -DestinationPath "$I/zipped-game.zip"; Remove-Item "$I/rfk.nes"
Copy-Item (Join-Path $roms 'psx/tidebeat.iso') "$I/disc.bin"
Set-Content "$I/disc.cue" "FILE `"disc.bin`" BINARY`r`n  TRACK 01 MODE1/2048`r`n    INDEX 01 00:00:00`r`n"
Set-Content "$I/broken.cue" "FILE `"nothere.bin`" BINARY`r`n  TRACK 01 MODE1/2048`r`n    INDEX 01 00:00:00`r`n"
Set-Content "$I/notes.txt" "not a game"
$D2 = Join-Path $env:RUNNER_TEMP 'gui-data2'; Remove-Item -Recurse -Force $D2 -ErrorAction SilentlyContinue
$files = (Get-ChildItem $I -File | ForEach-Object { "`"$($_.FullName)`"" }) -join ' '
$p = Start-App $exe "--data `"$D2`" $files" "05-import" 12000
Focus $p | Out-Null; Shot "05-import"; Stop-App $p "05-import"
Get-ChildItem $D2 -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { Log "  imported: $($_.FullName.Substring($D2.Length)) $($_.Length)" }

# 5b. A clean cue/bin pair on its own.
$I2 = Join-Path $env:RUNNER_TEMP 'imp2'; Remove-Item -Recurse -Force $I2 -ErrorAction SilentlyContinue; New-Item -ItemType Directory $I2 | Out-Null
Copy-Item (Join-Path $roms 'psx/tidebeat.iso') "$I2/Tide Beat.bin"
$lone = "$I2\Tide Beat.cue"
Set-Content "$I2/Tide Beat.cue" "FILE `"Tide Beat.bin`" BINARY`r`n  TRACK 01 MODE1/2048`r`n    INDEX 01 00:00:00`r`n"
$D3 = Join-Path $env:RUNNER_TEMP 'gui-data3'; Remove-Item -Recurse -Force $D3 -ErrorAction SilentlyContinue
$p = Start-App $exe "--data `"$D3`" `"$I2\Tide Beat.cue`" `"$I2\Tide Beat.bin`"" "05b-import-cue" 10000
Focus $p | Out-Null; Shot "05b-import-cue"; Stop-App $p "05b-import-cue"
Get-ChildItem $D3 -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { Log "  cue imported: $($_.FullName.Substring($D3.Length)) $($_.Length)" }

# 6. neonparlor:// link handed to the program as its argument (portable zip: the scheme is only registered by the MSIX).
$p = Start-App $exe "--data `"$D`" --seed `"neonparlor://room?c=ABCD`"" "06-link-room" 6000
Focus $p | Out-Null; Shot "06-link-room"; Stop-App $p "06-link-room"
foreach ($o in 'join','room','account','menu') {
  $a = if ($o -eq 'menu') { "--play bumperbash --open menu" } else { "--seed --open $o" }
  $p = Start-App $exe "--data `"$D`" $a" "07-open-$o" 5000
  Focus $p | Out-Null; Shot "07-open-$o"; Stop-App $p "07-open-$o"
}
Log "gui.ps1 done"
