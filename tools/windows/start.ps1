# Starts the app, takes a picture of the screen some seconds after the start, closes it like a click on its X and prints its log.
#   start.ps1 -Exe "C:\…\Table Imp.exe" -Picture C:\…\first.png [-Seconds 4] [-Screen 1920x1080] [-Scale 150]
# A failure: it ended by itself, does not close, or wrote errors to its log.
param([string]$Exe, [string]$Picture, [int]$Seconds = 4, [string]$Screen = '', [int]$Scale = 0)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Scr {
	[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DM {
		[MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name; public short spec, drv, size, extra; public int fields, x, y, orient, fixedOut;
		public short color, duplex, yres, tt, collate; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string form; public short log; public int bits, w, h, flags, hz;
		public int a, b, c, d, e, f, g, i; }
	[StructLayout(LayoutKind.Sequential)] public struct R { public int l, t, r, b; }
	[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int EnumDisplaySettingsW(string n, int m, ref DM d);
	[DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsW(ref DM d, int f);
	[DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w, out R r);
	[DllImport("user32.dll")] static extern bool IsZoomed(IntPtr w);
	[DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr w, int i);
	public static bool Framed(IntPtr w) { return (GetWindowLongW(w, -16) & 0xC00000) == 0xC00000; }
	public static string Set(int w, int h) { var d = new DM(); d.size = (short)Marshal.SizeOf(typeof(DM)); EnumDisplaySettingsW(null, -1, ref d); d.w = w; d.h = h; d.fields = 0x180000; return ChangeDisplaySettingsW(ref d, 0) + " " + w + "x" + h; }
	public static string Window(IntPtr w) { R r; GetWindowRect(w, out r); return "at " + r.l + "," + r.t + " to " + r.r + "," + r.b + (IsZoomed(w) ? " maximized" : ""); }
}
'@
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Dpi {
	[DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint f, out uint p, out uint m);
	[DllImport("user32.dll")] static extern int QueryDisplayConfig(uint f, ref uint p, byte[] paths, ref uint m, byte[] modes, IntPtr t);
	[DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(byte[] d);
	[DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(byte[] d);
	static byte[] Head(int type, int size, byte[] paths) { var d = new byte[size]; BitConverter.GetBytes(type).CopyTo(d, 0); BitConverter.GetBytes(size).CopyTo(d, 4); Array.Copy(paths, 0, d, 8, 12); return d; }
	public static string Set(int percent) {
		int[] steps = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };
		uint np, nm; int r = GetDisplayConfigBufferSizes(2, out np, out nm); var paths = new byte[np * 72]; var modes = new byte[nm * 64];
		r = QueryDisplayConfig(2, ref np, paths, ref nm, modes, IntPtr.Zero); if (r != 0) return "query " + r;
		var g = Head(-3, 32, paths); r = DisplayConfigGetDeviceInfo(g); int min = BitConverter.ToInt32(g, 20), cur = BitConverter.ToInt32(g, 24), max = BitConverter.ToInt32(g, 28);
		var s = Head(-4, 24, paths); BitConverter.GetBytes(Array.IndexOf(steps, percent) + min).CopyTo(s, 20); int r2 = DisplayConfigSetDeviceInfo(s);
		return percent + " % -> " + r + "/" + r2 + " (min " + min + " now " + cur + " max " + max + ")"; }
}
'@
if ($Screen) { Write-Host "screen: $([Scr]::Set([int]$Screen.Split('x')[0], [int]$Screen.Split('x')[1]))"; Start-Sleep 1 }
if ($Scale) { Write-Host "scale: $([Dpi]::Set($Scale))"; Start-Sleep 1 }
$log = Join-Path $env:APPDATA 'TableImp\logs\godot.log'
if (Test-Path $log) { Remove-Item $log }
$p = Start-Process -FilePath $Exe -PassThru
Start-Sleep -Milliseconds 2500
function Shot($to) {
	$b = [Windows.Forms.SystemInformation]::VirtualScreen
	$img = New-Object Drawing.Bitmap $b.Width, $b.Height
	$g = [Drawing.Graphics]::FromImage($img)
	$g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
	$img.Save($to, [Drawing.Imaging.ImageFormat]::Png)
}
# What a program that does not end is doing: its own time, the programs it started, where its threads are
function Why($p) {
	$p.Refresh(); $c = $p.TotalProcessorTime.TotalSeconds; Start-Sleep 2; $p.Refresh()
	Write-Host "  works $([math]::Round($p.TotalProcessorTime.TotalSeconds - $c, 1)) s of 2 s, answers: $($p.Responding)"
	Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | ForEach-Object { Write-Host "  started: $($_.Name) $($_.CommandLine)" }
	$cdb = "${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\$(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' })\cdb.exe"
	if (Test-Path $cdb) { & $cdb -pv -p $p.Id -c '~*kn 24; qd' 2>&1 | Where-Object { $_ -notmatch 'NatVis|ModLoad' } | Write-Host }
	if ($p.WaitForExit(60000)) { Write-Host "  closed after all, after $([math]::Round(($p.ExitTime - $p.StartTime).TotalSeconds, 1)) s in total" }
}
Shot ($Picture -replace '\.png$', '-start.png')
# the start is over when the window has its frame
$t = [Diagnostics.Stopwatch]::StartNew()
while ($t.Elapsed.TotalSeconds -lt 40 -and -not $p.HasExited) {
	$p.Refresh()
	if ([Scr]::Framed($p.MainWindowHandle)) { break }
	Start-Sleep -Milliseconds 100
}
Write-Host "start screen after $([math]::Round(((Get-Date) - $p.StartTime).TotalSeconds, 1)) s"
Start-Sleep -Seconds $Seconds
Shot $Picture
$failed = $false
if ($p.HasExited) { Write-Host "FAIL: the app ended by itself, code $($p.ExitCode)"; $failed = $true }
else {
	$p.Refresh()
	Write-Host "window: '$($p.MainWindowTitle)' $([Scr]::Window($p.MainWindowHandle)) memory: $([int]($p.WorkingSet64 / 1MB)) MB"
	[void]$p.CloseMainWindow()
	if (-not $p.WaitForExit(20000)) { Write-Host 'FAIL: the app does not close'; Why $p; $p.Kill(); $failed = $true }
	else { Write-Host "closed, code $($p.ExitCode)" }
}
if (Test-Path $log) {
	$text = Get-Content $log -Encoding UTF8
	Write-Host '--- log'; $text | Write-Host; Write-Host '---'
	# the computers of GitHub have no sound card
	$bad = $text | Where-Object { $_ -match '^(SCRIPT )?ERROR' -and $_ -notmatch 'WASAPI|hr != \(\(HRESULT\)' }
	$bad += $text | Where-Object { $_ -match 'could not be saved|Store: ' }
	if ($bad) { Write-Host 'FAIL: errors in the log'; $failed = $true }
} else { Write-Host 'no log' }
if ($failed) { exit 1 }
exit 0
