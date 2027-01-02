class_name Platform
extends RefCounted
## What differs between macOS, Windows and Linux, in one place.
##   Platform.shown            the system the interface speaks for: keys and words ("Windows" | "macOS" | "Linux" …)
##   Platform.fit(text)        "⇧⌘D", "⌥-click", "in Finder" as they are called there. Every text of a catalog comes fitted already
##                             (I18n.catalog); only texts put together in the code without tr() need it (menus, tooltips: KeyMap)
##   Platform.home(), env_dir(name)   folders of the user, always with "/"
##   Platform.powershell(script, lines)   BLOCKING: what Windows offers to scripts only (login encryption, clipboard, COM ports)
## All texts in the code are written for the Mac: ⌘ ⌥ ⇧ ⌃ ⌫ and "Finder".

## DMC_OS=Windows shows the texts of Windows on a Mac (pictures, tests). Programs of the system always follow OS.get_name().
static var shown := OS.get_environment("DMC_OS") if not OS.get_environment("DMC_OS").is_empty() else OS.get_name()

## symbol -> name in the code (translated: "Ctrl##key")
const WINGET_FFMPEG := "winget install Gyan.FFmpeg"
const MODS := [["⌃", "Ctrl##key"], ["⌘", "Ctrl##key"], ["⌥", "Alt##key"], ["⇧", "Shift##key"]]
const KEYS := {"⌫": "Backspace##key", "⌦": "Del##key", "↩": "Enter##key", "⇥": "Tab##key"}

static var _run: RegEx


static func windows() -> bool:
	return shown == "Windows"


## Keys have the symbols of a Mac.
static func mac_keys() -> bool:
	return shown == "macOS"

# ================================================================ texts

## "Ctrl##key" in the language of `catalog` (null = the one the app speaks now).
static func key_name(n: String, catalog: Variant = null) -> String:
	return I18n.t(n) if catalog == null else str((catalog as Dictionary).get(n, n.get_slice("##", 0)))


## The key that deletes what is chosen: ⌫ on a Mac, Del elsewhere.
static func delete_key() -> String:
	return "⌫" if mac_keys() else key_name("Del##key")


static func needs_fit(s: String) -> bool:
	return s.contains("⌘") or s.contains("⇧") or s.contains("⌥") or s.contains("Finder") or s.contains("⌫") or s.contains("brew install") \
		or s.contains("⌃") or s.contains("↩") or s.contains("⌦") or s.contains("⇥")


## catalog: the translations the text comes from ({} = English), null = the language the app speaks now. Works on any thread.
static func fit(s: String, catalog: Variant = null) -> String:
	if mac_keys() or not needs_fit(s):
		return s
	var english: bool = I18n.language == I18n.DEFAULT if catalog == null else (catalog as Dictionary).is_empty()
	if _run == null:
		_run = RegEx.create_from_string("[⌘⌥⇧⌃]+")
	var out := ""
	var at := 0
	for m in _run.search_all(s):
		out += s.substr(at, m.get_start() - at)
		at = m.get_end()
		var names := PackedStringArray()
		for k: Array in MODS:
			var n := key_name(str(k[1]), catalog)
			if m.get_string().contains(str(k[0])) and not names.has(n):
				names.append(n)
		out += "+".join(names)
		if s.substr(at, 6).to_lower() in [" click", " klick"]:
			out += "+"                             # "⇧ click" -> "Shift+click"
			at += 1
		elif _key_follows(s, at):
			out += "+"
	out += s.substr(at)
	if out.contains("⌫"):
		# what Backspace does on a Mac (delete the chosen things) is the Del key here; while drawing it takes back a point
		for w: String in ["delete", "remove", "löschen", "entfernen"]:
			out = out.replace("⌫: " + w, key_name("Del##key", catalog) + ": " + w)
	for k: String in KEYS:
		out = out.replace(k, key_name(str(KEYS[k]), catalog))
	if windows():
		if out.contains("Finder"):
			out = out.replace("the Finder", "File Explorer").replace("Finder", "File Explorer") if english else out.replace("Finder", "Explorer")
		out = out.replace("brew install ffmpeg", WINGET_FFMPEG)
	return out


## Does the key itself stand right behind the modifiers ("⌘Z", "⌥click", "(⌘,)") or not ("hold ⇧ to …", "⇧-click", "⇧: …")?
static func _key_follows(s: String, at: int) -> bool:
	if at >= s.length():
		return false
	var c := s[at]
	if c == ",":
		return at + 1 == s.length() or s[at + 1] == ")"
	return not c in [" ", "-", "+", ":", ".", ")", ";", "/", "·", "“", "”", "\"", "\n", "\t", "!", "?", "…", "–"]

# ================================================================ folders and paths

static func home() -> String:
	var h := OS.get_environment("USERPROFILE" if OS.get_name() == "Windows" else "HOME")
	return h.replace("\\", "/").trim_suffix("/")


## A folder out of an environment variable, "" = there is none.
static func env_dir(name: String) -> String:
	return OS.get_environment(name).replace("\\", "/").trim_suffix("/")


## An address that means a file on this computer: "/…", "C:/…", "file://…".
static func is_local(url: String) -> bool:
	return url.begins_with("/") or url.begins_with("file://") or is_drive(url)


static func is_drive(p: String) -> bool:
	return p.length() > 2 and p[1] == ":" and (p[2] == "/" or p[2] == "\\") and p.to_upper().unicode_at(0) >= 65 and p.to_upper().unicode_at(0) <= 90


## The path in a "file://" address ("file:///C:/x" on Windows) or the path itself.
static func local_path(url: String) -> String:
	if not url.begins_with("file://"):
		return url
	var p := url.trim_prefix("file://")
	return p.substr(1) if p.begins_with("/") and is_drive(p.substr(1)) else p

## Paths the system hands over (dropped or copied files), with "/".
static func paths(files: PackedStringArray) -> PackedStringArray:
	if OS.get_name() != "Windows":
		return files
	var out := PackedStringArray()
	for f in files:
		out.append(f.replace("\\", "/"))
	return out


## Names Windows keeps for devices ("CON", "nul.txt"): no file or folder may be called so.
static func is_reserved(file_name: String) -> bool:
	var n := file_name.get_slice(".", 0).strip_edges().to_upper()
	return n in ["CON", "PRN", "AUX", "NUL"] or n.length() == 4 and (n.begins_with("COM") or n.begins_with("LPT")) and n[3] >= "1" and n[3] <= "9"


## A name every system takes – the workspace may lie in a cloud folder that a Windows computer reads too: no control
## characters, no name of a device ("CON" becomes "CON_"), no dot or space at the end. ending = false keeps those: with an
## extension behind them they do no harm ("Was nun?...md").
static func tidy_name(file_name: String, ending: bool = true) -> String:
	var s := ""
	for i in file_name.length():
		var c := file_name.unicode_at(i)
		s += "" if c < 32 or c == 127 else file_name[i]
	s = s.strip_edges()
	while ending and (s.ends_with(".") or s.ends_with(" ")):
		s = s.left(-1)
	if is_reserved(s):
		var first := s.get_slice(".", 0)
		s = first + "_" + s.substr(first.length())
	return s

# ================================================================ programs of Windows

static func powershell_path() -> String:
	return env_dir("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")


## The arguments that run a script. It is written out in them – virus scanners distrust encoded ones – and must hold no double
## quotes: Godot does not escape them.
static func powershell_args(script: String) -> PackedStringArray:
	assert(not script.contains("\""), "PowerShell scripts use single quotes only")
	return PackedStringArray(["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script])


## A text as it may stand in a PowerShell script.
static func ps_text(s: String) -> String:
	return "'%s'" % s.replace("'", "''")


## What every script starts with. No search through the modules (the first one takes half a minute where many are installed): a
## script uses the classes of .NET – [X]::new(), Load-Part instead of New-Object and Add-Type. Next = the next of the `lines`.
const PS_HEAD := """$PSModuleAutoLoadingPreference = 'None'
function Load-Part($name) { [void][Reflection.Assembly]::LoadWithPartialName($name) }
function Next {
	$all = ''
	while ($true) {
		$part = [Console]::In.ReadLine()
		if ($null -eq $part -or $part -eq '.') { return $null }
		[Console]::Out.WriteLine('>')
		$all += $part.Substring(1)
		if ($part[0] -eq '=') { return $all }
	}
}
"""
## A pipe of Windows holds 4096 bytes and Godot drops what does not fit: a long line goes in parts, each one when the script has
## taken the one before.
const PS_PART := 2000


## BLOCKING (about a quarter of a second). `lines` (plain ASCII, no line breaks) go to the script through its input, see Next:
## nothing secret stands in the list of running programs. -> {ok, lines (what it wrote)}. Off Windows: {ok: false}.
static func powershell(script: String, lines: PackedStringArray = PackedStringArray(), timeout_ms: int = 30000) -> Dictionary:
	var bad := {"ok": false, "lines": PackedStringArray()}
	if OS.get_name() != "Windows":
		return bad
	var p := OS.execute_with_pipe(powershell_path(), powershell_args(PS_HEAD + script), false)
	if p.is_empty():
		return bad
	var io: FileAccess = p["stdio"]
	var pid := int(p["pid"])
	var parts := ps_parts(lines)
	var sent := 0
	var taken := 0
	var got := PackedByteArray()
	var text := PackedStringArray()
	var end := Time.get_ticks_msec() + timeout_ms
	while true:
		if sent < parts.size() and sent == taken:
			io.store_string(parts[sent] + "\n")
			io.flush()
			sent += 1
		var running := OS.is_process_running(pid)       # asked first: what it wrote before its end is read below
		got.append_array(read_pipe(io))
		read_pipe(p["stderr"])
		var whole := got.size() if not running else got.rfind(10) + 1
		for l in got.slice(0, whole).get_string_from_utf8().split("\n", false):
			if l.strip_edges() == ">":
				taken += 1
			elif not l.strip_edges().is_empty():
				text.append(l.strip_edges())
		got = got.slice(whole)
		if not running:
			break
		if Time.get_ticks_msec() > end:
			OS.kill(pid)
			push_warning("Platform: PowerShell did not answer in time")
			return bad
		OS.delay_msec(2)
	return {"ok": OS.get_process_exit_code(pid) == 0, "lines": text}


## The lines as they go through the pipe: "=" and the last (or only) part of a line, "+" and a part before it; "." at the end.
static func ps_parts(lines: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	for l in lines:
		while l.length() > PS_PART:
			out.append("+" + l.left(PS_PART))
			l = l.substr(PS_PART)
		out.append("=" + l)
	out.append(".")
	return out


## Everything waiting in a pipe, without waiting for more.
static func read_pipe(pipe: FileAccess) -> PackedByteArray:
	var out := PackedByteArray()
	while pipe != null:
		var buf := pipe.get_buffer(4096)
		out.append_array(buf)
		if buf.size() < 4096:
			break
	return out


## BLOCKING. Is a program with this name ("Obsidian.exe") or number running? Windows only.
static func task_runs(what: Variant) -> bool:
	var out: Array = []
	var filter := "PID eq %d" % what if what is int else "IMAGENAME eq %s" % what
	if OS.execute(env_dir("SystemRoot").path_join("System32/tasklist.exe"), ["/FI", filter, "/FO", "CSV", "/NH"], out) != 0 or out.is_empty():
		return false
	var line := str(out[0]).to_lower()
	return line.contains(OS.get_executable_path().get_file().to_lower() if what is int else str(what).to_lower())
