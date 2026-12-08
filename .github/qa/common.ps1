# Shared helpers for the Windows QA run (OS-level screenshots and synthetic keys against the real window).
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public class W {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  public static void Force(IntPtr h) {
    uint pid; uint fg = GetWindowThreadProcessId(GetForegroundWindow(), out pid); uint me = GetCurrentThreadId();
    AttachThreadInput(me, fg, true); SetForegroundWindow(h); AttachThreadInput(me, fg, false);
  }
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  public static IntPtr FindFor(uint pid) {
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, p) => { uint x; GetWindowThreadProcessId(h, out x); if (x == pid && IsWindowVisible(h)) { var sb = new StringBuilder(256); GetWindowText(h, sb, 256); if (sb.Length > 0) { found = h; return false; } } return true; }, IntPtr.Zero);
    return found;
  }
}
"@
$script:Out = if ($env:QA_OUT) { $env:QA_OUT } else { Join-Path (Get-Location) 'qa-out' }
New-Item -ItemType Directory -Force $script:Out | Out-Null

function Log($m) { $l = "[{0}] {1}" -f (Get-Date -Format HH:mm:ss), $m; Write-Host $l; Add-Content -Path (Join-Path $script:Out 'log.txt') -Value $l }

function Shot($name) {
  try {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
    $p = Join-Path $script:Out "$name.png"
    $bmp.Save($p, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
    Log "screenshot $name ($($b.Width)x$($b.Height))"
  } catch { Log "screenshot $name FAILED: $_" }
}

function Focus($proc) {
  $h = [W]::FindFor([uint32]$proc.Id)
  if ($h -eq [IntPtr]::Zero) { return [IntPtr]::Zero }
  [W]::ShowWindow($h, 9) | Out-Null
  [W]::Force($h)
  $r = New-Object W+RECT; [W]::GetWindowRect($h, [ref]$r) | Out-Null
  [W]::SetCursorPos([Math]::Max(5, $r.L + 200), [Math]::Max(5, $r.T + 12)) | Out-Null   # a click on the title bar closes a stray Start menu and takes focus
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 300
  [W]::SetForegroundWindow($h) | Out-Null
  [W]::SetWindowPos($h, [IntPtr](-1), 0, 0, 0, 0, 0x0043) | Out-Null   # topmost, no move, no size: keeps first-run overlays (OOBE) from covering it
  Start-Sleep -Milliseconds 300
  return $h
}
function Rect($h) { $r = New-Object W+RECT; [W]::GetWindowRect($h, [ref]$r) | Out-Null; return "{0},{1} {2}x{3}" -f $r.L, $r.T, ($r.R - $r.L), ($r.B - $r.T) }

# Press (and hold for $ms) a virtual key as real keyboard input.
function Key($vk, $ms = 80) {
  $sc = [byte][W]::MapVirtualKey([uint32]$vk, 0)
  $ext = if ($vk -in 0x25,0x26,0x27,0x28) { 1 } else { 0 }
  [W]::keybd_event([byte]$vk, $sc, $ext, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds $ms
  [W]::keybd_event([byte]$vk, $sc, ($ext -bor 2), [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 120
}

# Start the program, wait for its window, return the process. Standard error goes to <name>.err.txt.
function Start-App($exe, $argList, $name, $waitMs = 6000) {
  $err = Join-Path $script:Out "$name.err.txt"; $o = Join-Path $script:Out "$name.out.txt"
  $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru -RedirectStandardError $err -RedirectStandardOutput $o -WorkingDirectory (Split-Path $exe)
  $deadline = (Get-Date).AddMilliseconds(30000); $h = [IntPtr]::Zero
  while ((Get-Date) -lt $deadline -and -not $p.HasExited) { $h = [W]::FindFor([uint32]$p.Id); if ($h -ne [IntPtr]::Zero) { break }; Start-Sleep -Milliseconds 300 }
  Start-Sleep -Milliseconds $waitMs
  $state = if ($p.HasExited) { "EXITED code $($p.ExitCode)" } elseif ($h -ne [IntPtr]::Zero) { "window up" } else { "running, NO WINDOW" }
  Log "$name : $state ($exe $argList)"
  return $p
}
function Stop-App($p, $name) {
  if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } 
  Start-Sleep -Milliseconds 400
  $e = Join-Path $script:Out "$name.err.txt"
  if (Test-Path $e) { $t = (Get-Content $e -TotalCount 12) -join ' | '; if ($t) { Log "$name stderr: $t" } }
}

# The Windows on Arm image shows the first-run privacy page over everything; end it so the window is visible to the capture.
function Clear-Oobe {
  foreach ($n in 'CloudExperienceHost','CloudExperienceHostBroker','WWAHost','oobe','msoobe') { Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object { Log "ending first-run process $($_.Name)"; Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } }
  Start-Sleep 2
}
